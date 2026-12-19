# One graph control everywhere: Graph Explorer + Attack Paths

> **Status 2026-12-14:** phases 1–3 (contract, Explorer, Workbench graph) are **implemented** —
> see "Graph explorer" in `FRONTEND.md` and `app/services/graph/` in `BACKEND.md`. The design
> shipped as a directional Explorer (exposure left, access right, lenses, grouped relations,
> identity card, inspector, URL state) rather than the neighborhood-preset described below.
> Remaining: phase 4 (materialized `CONTROLS` layer + Tier-0, after directory roles) and
> phase 5 (Path lens / Attack Paths, which should reuse `GraphExplorer` with the columns layout).

Goal: a single graph contract (backend) and a single graph component (frontend) used by
every graph in the product, so that interactive features (expand a node's relations, hide,
collapse, filter, explain an edge) are built once and work everywhere — and Attack Paths
("shortest path to Global Administrator", BloodHound-style) becomes just another *source*
of elements for the same control.

## Current state (investigated 2026-12-14)

**Frontend — one component, but closed:**
- `src/components/graph/NeighborhoodGraph.vue` (242 lines) is the only graph. Used in 4
  places: `IdentitiesView` (dialog), `IdentityDetailView` (dialog), `EntityDetailView`
  (Graph tab *and* a dialog).
- It owns its data fetching (`personaId` prop → `graphApi.personaNeighborhood`), so it can
  only ever show a persona neighborhood. The Graph tab in `EntityDetailView` is only
  offered when the entity has identities, and shows `identities[0]`'s persona, not the
  entity itself.
- Style is hardcoded: `TYPE_COLOR` / legend cover only 9 EntraID types. Azure objects,
  directory role assignments, delegated grants, tenants → grey "unknown".
- Clicking a node **navigates away** (`openEntity`) — so you can't explore inside the graph.
- Layouts: `Spread` (custom radial, `lib/neighborhood-layout.ts`) and `Tree`
  (breadthfirst), plus spacing slider.

**Backend — two incompatible ways to project nodes:**
- `app/api/v1/graph.py` `/graph/persona/{id}`: ~8 hand-written queries, persona-only.
  Own node identity scheme (`_node_id` tries `id, application_object_id, object_id, …`).
  Azure nodes (`uid`) would get **no id and be silently dropped**. Edge types are raw rel
  names.
- `app/integrations/entraid/services/entity_details.py` — the entity pages use a
  different, better scheme: `reference()` → `{kind, id, platform_id, element_id, labels,
  type_label, risk_level, …}` for *any* node, `RELATION_LABELS` (direction-aware human
  labels), `visible()` (hides stale snapshot nodes).
- `relationship_page()` (`/entity-relationships`) is already a **generic, paginated
  1-hop expansion for any node**, filterable by relation — exactly the "expand node"
  primitive a graph explorer needs, but it returns a list, not graph elements.
- `assessed_page()` already computes derived **`CONTROLS` / `CONTROLLED_BY`** relations
  on the fly (app ownership via `OWNED_BY`; Azure authorization via
  `AZURE_ACCESS → AzureExposure → GRANTS_TO`, with confidence + capabilities). This is
  the seed of the attack-path control layer.
- Workbench (`WorkbenchView.vue`, `api/v1/workbench.py`) renders Cypher results as a
  table only.

## Target design

### 1. One graph contract (backend)

A shared module (`app/services/graph_elements.py`) that projects nodes and edges for
**every** graph endpoint, built on `entity_details.reference()`:

```
node.data: { id: <elementId>, ref: {kind,id,platform_id}, type, type_label, label,
             risk_level, risk_score, props, degree?: {<relation>:{out:n,in:n}} }
edge.data: { id, source, target, type, label (RELATION_LABELS, direction-aware),
             derived: bool, technique?, confidence?, explain?, props }
response:  { nodes, edges, truncated, more?: [{node, relation, direction, remaining}] }
```

- Node id = `elementId` (unique for every label, incl. Azure / role assignments);
  `ref` is what the UI uses for navigation and deep links.
- `degree` / `more` let the UI show "+42 Members" handles for unloaded relations.
- Always applies `visible()`; excludes `RiskFinding` / snapshot bookkeeping nodes.

Endpoints (all return the contract):
- `GET /graph/neighborhood?kind&id&platform_id&preset=` — seed graph for any entity.
  `preset=persona` reproduces today's curated persona view (identities, registration,
  owners, credentials, requested/granted perms capped by risk). Other kinds default to
  1 hop.
- `GET /graph/expand?node=<elementId>&relation=&direction=&offset&limit` — one relation
  of one node; reuses the `relationship_page()` query (incl. derived `CONTROLS`).
- `GET /graph/paths?from=&to=&max_hops=&k=` — attack paths (phase 4).
- Workbench `execute` additionally returns graph elements when the result contains
  nodes / relationships / paths.

`/graph/persona/{id}` stays as an alias of `neighborhood?preset=persona` until the
frontend has moved.

### 2. One graph component (frontend)

- `components/graph/GraphCanvas.vue` — **pure**: takes elements + layout, emits
  `select`, `expand`, `context`. No fetching, no navigation.
- `lib/graph/style.ts` — one registry: type → color, icon, shape, legend label, keyed off
  the same kinds as `SPECS` (adds Azure, roles, delegations, tenants). Edge styles for
  granted / requested-dormant / derived-control / attack edges.
- `lib/graph/layouts.ts` — `spread` (current), `tree`, `path` (left→right ranks for
  attack paths), with the existing spacing control.
- `composables/useGraphExplorer.ts` — the state: element store (merge, dedupe by id),
  expand(node, relation), collapse(node), hide(node | type), pin, undo history, current
  selection.
- `components/graph/GraphExplorer.vue` — canvas + toolbar (layout, spacing, fit,
  search-in-graph, type toggles in the legend, "show derived control edges") + **side
  panel** for the selected node/edge: summary, risk, relation counts with expand
  buttons, "Open entity page" link. Clicking a node selects; it no longer navigates.

Interactions to build once:
- Click = select (side panel). Double-click = expand default relations.
- Right-click / panel: expand by relation (with counts, paged via `limit`), collapse
  children, hide node, hide all of type, "find paths to Tier 0 from here".
- Legend chips toggle types on/off. Edge click shows its explanation.

Consumers become thin wrappers:
- `NeighborhoodGraph.vue` → `GraphExplorer` seeded from `neighborhood?preset=persona`.
- `EntityDetailView` Graph tab → seeded from the entity itself (so every entity gets a
  graph, not only those with identities).
- Workbench → a Table / Graph toggle on results.
- Attack Paths → `GraphExplorer` with `path` layout seeded from `/graph/paths`.

### 3. Control layer (prerequisite for attack paths)

Generalize `assessed_page()`'s on-the-fly `CONTROLS` into a **materialized derived
layer**, written after poll + risk evaluation (Celery step, rule-per-technique in
Cypher, like risk rules):

`(a)-[:CONTROLS {technique, confidence, explain, derived_from, run_id}]->(b)`

| technique | from | to | derived from |
|---|---|---|---|
| `MemberOf` | user/group | group | `MEMBER_OF` |
| `HasRole` | user/group/SP | `EntraIDDirectoryRole` | `HAS_ROLE` (needs [directory-roles](entraid-directory-roles.md)) |
| `AddSecret` | app/SP owner | app/SP | `OWNED_BY` (already in `assessed_page`) |
| `AuthenticatesAs` | app registration | its SP | `REALIZES` |
| `AppRoleAbuse` | SP with `RoleManagement.ReadWrite.Directory` / `AppRoleAssignment.ReadWrite.All` | Global Administrator | `GRANTED_APP_ROLE` (edge `effective_risk_level`) |
| `AppAdminAbuse` | SP with `Application.ReadWrite.All`; App Admin / Cloud App Admin role | every app/SP (via a synthetic "All applications" node, not N edges) | grants / roles |
| `RoleAbuse` | Privileged Role Admin, Privileged Auth Admin | Global Administrator | `HAS_ROLE` |
| `AzureControl` | principal | Azure resource / its managed identity | `AzureExposure` (already in `assessed_page`, with confidence) |

Raw catalog edges (`GRANTED_APP_ROLE → EntraIDAppRole`) must **not** be traversed for
paths: the permission node is shared by every grantee, so it creates fake hops. The
control layer replaces them with direct, explained edges. `assessed_page()` then reads the
materialized edges instead of computing them.

Tier-0 targets: directory roles flagged `is_privileged` (GA, PRA, PAA, …), plus Azure
subscription/management-group Owner / UAA. Marked with a `:TierZero` label.

### 4. Attack Paths

- `/graph/paths`: `allShortestPaths((a)-[:CONTROLS*..8]->(t:TierZero))`, k-limited.
  Plain Cypher; no GDS/APOC needed at tenant scale.
- Modes: **From → To**, **Who can reach X** (ranked list of principals by hop count,
  then click one to draw its paths), **What can X reach**.
- UI: new Workbench tab "Attack Paths" (From identity picker, To = Tier-0 preset or any
  entity), rendered with `GraphExplorer` in `path` layout; nested group chains collapsed
  into one expandable hop.
- Extras: "Paths to Tier 0" badge on identity/entity pages linking to the pre-filled
  tab; risk rule `has_path_to_tier_zero`; dashboard tile "N principals can reach Tier 0".
- A data-gaps note on the tab: PIM-eligible roles, group owners and SP owners aren't
  collected yet, so a missing path doesn't prove there is none.

## Phases

1. **Contract + extraction, no visible change.** `graph_elements.py`; persona endpoint
   rewritten on it; `GraphCanvas` + style registry + layouts extracted; `NeighborhoodGraph`
   becomes a wrapper. Verify the persona graph looks identical.
2. **Explorer interactions.** `/graph/neighborhood` for any kind, `/graph/expand`, side
   panel, expand/collapse/hide/type toggles. The entity Graph tab is seeded from the
   entity itself.
3. **Workbench graph view** for Cypher results.
4. **Control layer** (after directory roles land): materialized `CONTROLS`, Tier-0
   labels; `assessed_page` reads it.
5. **Attack Paths tab** + badge + risk rule + dashboard tile.

Phases 1–3 are useful on their own and don't depend on directory roles.

## Open decisions

- Node identity across sessions: `elementId` is fine for one session; deep links to a
  graph state use `ref`. OK?
- One `CONTROLS` type with a `technique` property (simpler queries) vs. BloodHound-style
  typed edges (`AddSecret`, `MemberOf`, …). Plan assumes one type + property.
- Cytoscape stays (already a dependency). Add `cytoscape-dagre` for the `path` layout, or
  write a small custom rank layout like `neighborhood-layout.ts`.
