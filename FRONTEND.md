# Frontend Architecture

All frontend code lives in `unhiro-frontend/`. It is a Vue 3 SPA that talks to the FastAPI backend via a Vite dev-server proxy.

## Tech stack

| Layer | Library |
|---|---|
| Framework | Vue 3 + Composition API + TypeScript |
| Build | Vite 5 |
| Routing | Vue Router 4 |
| State | Pinia |
| Server state / caching | TanStack Query v5 |
| Tables | AG Grid (via `DataGrid.vue` wrapper; client + server-paged modes) |
| Styling | Tailwind CSS v3 (dark, `surface` custom palette) |
| Icons | lucide-vue-next |
| Graph viz | Cytoscape.js v3 (`GraphExplorer.vue`: `/explore`, entity Graph tab, Workbench results) |
| HTTP client | Axios (`src/lib/api.ts`) |

## Running locally

```bash
cd unhiro-frontend
npm install
npm run dev        # starts on http://localhost:3000, proxies /api to localhost:8000
npm run build      # production build into dist/
npm run type-check # vue-tsc --noEmit
```

The backend must be running on port 8000 (`python run-backend.py` from repo root).

Deploys: the image's nginx (`nginx/default.conf.template`) serves `index.html` with `no-cache` and hashed `/assets/` as immutable, and answers 404 (not the SPA page) for a missing asset. A tab opened before a deploy that fails to load a page's chunk reloads once (`src/main.ts`, at most once a minute) and opens the page it was going to.

## Folder structure

```
src/
├── assets/main.css          # Tailwind + global component classes
├── lib/
│   ├── api.ts               # Axios instance + all typed API wrappers
│   └── utils.ts             # cn(), formatDate(), formatRelative(), titleCase()
├── router/index.ts          # Route definitions (all lazy-loaded)
├── stores/app.ts            # Pinia: sidebar state, backend health flag
├── components/
│   ├── layout/
│   │   ├── AppLayout.vue    # Root shell (sidebar + header + <RouterView>)
│   │   ├── AppSidebar.vue   # Collapsible nav with active-link highlighting
│   │   └── AppHeader.vue    # Page title + live backend status dot
│   ├── ui/
│   │   ├── AppButton.vue    # primary/secondary/danger/ghost, size sm/md/lg, loading state
│   │   ├── AppBadge.vue     # success/warning/danger/info/muted/default variants
│   │   ├── RiskBadge.vue    # risk-level → AppBadge variant (uses lib/risk.ts)
│   │   ├── AppCard.vue      # Surface-50 rounded card wrapper
│   │   ├── AppInput.vue     # Labeled text input with hint
│   │   ├── AppSpinner.vue   # Centered spinner
│   │   ├── AppDialog.vue    # Teleport modal with backdrop (v-model)
│   │   ├── StatCard.vue     # KPI card (icon + label + value + sub-text)
│   │   ├── ExportMenu.vue   # Export button (CSV/JSON/JSONL, optional connected items, progress + cancel)
│   │   └── DataGrid.vue     # AG Grid shell; client `rowData` or server `datasource` mode; `url-state` keeps search/filters/sort in the URL + Copy link
│   ├── overview/            # Inventory Overview kit: KpiTile, OvSection/OvCard, SplitBar (part-to-whole + legend), RankedBars, MeterList, FindingsList, SeverityStrip, MiniStat; palette.ts = validated categorical SERIES, ORDINAL, SEVERITY + number formatting
│   ├── graph/               # The one graph control (see "Graph explorer" below)
│   │   ├── GraphExplorer.vue   # Toolbar (lens, layout, spacing, find, fit) + canvas + inspector + legend; props seed | elements, compact
│   │   ├── GraphCanvas.vue     # Pure Cytoscape renderer: diffs elements into one instance, emits select / expand (dbl-click)
│   │   └── GraphInspector.vue  # Side panel: node (relations, actions), group (search, load more), edge (sentence, evidence)
│   ├── permission-risk/     # Permission risk statements UI: PermissionRiskPanel (tab on the permission detail page: list, toggle, duplicate, try-it), StatementEditor (matcher + condition + preview), ConditionNode (recursive all/any/not builder over the fact catalog)
│   └── identity/
│       └── IdentityDetailContent.vue  # Shared kind-aware Persona detail body (drawer + page)
├── lib/
│   ├── risk.ts              # riskVariant / riskPillClass / riskDotClass (shared)
│   ├── expiry.ts            # credential expiry label/colour (shared)
│   ├── export.ts            # CSV/JSON/JSONL export: toCsv, downloads, paged/enriched export helpers, row caps
│   ├── export-enrich.ts     # "Include connected items" enrichers per table (permissions+grant state, consents, owners, credentials…)
│   ├── inventory-source.ts  # Inventory source-platform (tenant) filter: `?platform=<id>` URL state + EntraID platform list/name lookup
│   ├── grid-url.ts          # Table state in the address bar (`?q=` search, `?filter=` AG Grid filter model as JSON, `?sort=col:dir`) + `useQueryParam` for page options
│   ├── graph/               # Graph explorer: types.ts (backend contract), style.ts (risk fill, kind icon, edge styles), icons.ts (lucide SVGs), layouts.ts (columns / radial / force)
│   ├── azure-portal.ts      # Azure portal deep links (app reg / enterprise app / user / group / credential blade; Persona → its Entra account)
│   └── identity.ts          # Persona row/detail view-model: types, rowFromSummary, loadDetails, kind/prop helpers (shared by IdentitiesView + IdentityDetailView)
└── views/
    ├── DashboardView.vue    # Stat cards, risk donut, identities-by-platform, node-type breakdown
    ├── PlatformsView.vue    # Platform table: last runs, schedule, credential, run / test / edit
    ├── IdentitiesView.vue   # Persona browser (AG Grid); row click → preview drawer, double-click → detail page; drawer has graph + Azure portal links
    ├── IdentityDetailView.vue  # Dedicated per-Persona page (/identities/:kind/:id); self-loading so it works in a fresh tab
    ├── ExploreView.vue      # Full-page graph explorer (/explore?kind&id&platform_id&lens&layout&s); identity picker; Focus = router push, so Back works
    ├── WorkbenchView.vue    # Cypher editor, saved queries sidebar, results table / graph toggle
    ├── inventory/           # Native per-platform object browsers (tabbed)
    │   ├── InventoryLayout.vue       # Tab bar over the six resource views + Source (tenant) selector; tabs carry `?platform=`; only connected platform types get a tab, with empty states for none connected or not collected yet (`last_success_at` from `/inventory/sources`); `/inventory` opens the first type with data
    │   ├── InventoryTable.vue        # Reusable server-paged DataGrid; row click → preview drawer (per-view #detail slot), double-click → /entities page; drawer links to Azure portal
    │   ├── detail-parts.ts           # Field / Section drawer helpers
    │   ├── AppsView.vue              # App registrations
    │   ├── ServicePrincipalsView.vue
    │   ├── UsersView.vue
    │   ├── GroupsView.vue
    │   ├── PermissionsView.vue       # AppRole + OAuthScope catalog
    │   └── CredentialsInventoryView.vue  # Expiry inventory w/ status filter
    └── settings/
        ├── SettingsLayout.vue   # Tabbed sub-layout
        ├── CredentialsView.vue  # Credential CRUD table
        ├── TasksView.vue        # Tasks | Runs | Logs; view, filters and open run are in the URL (`?view=&state=&run=`)
        └── WorkersView.vue      # Connected workers, free slots, what they run; sets parallelism
```

Identity model in the UI: a **Persona** (`kind: person | workload`) is the
cross-platform anchor browsed on `/identities`; **Inventory** browses the native
per-platform objects (apps, service principals, users, groups, permissions,
credentials). Workload detail splits permissions into **Granted** (realized on the
service principal) vs **Requested** (declared on the app registration; requested-but-
not-granted is flagged as dormant attack surface).

## API layer (`src/lib/api.ts`)

A single Axios instance at `/api/v1`. Each resource has a typed namespace:

| Export | Backend prefix |
|---|---|
| `platformsApi` | `/settings/platforms`, `/settings/platform-catalog` |
| `tasksApi` | `/settings/tasks`, `.../start`, `.../cancel` |
| `runsApi` | `/settings/executions` (runs, detail, log), `/settings/execution-logs`, `/settings/schedule-preview` |
| `workersApi` | `/settings/workers`, `.../stats`, `PUT .../concurrency` |
| `credentialsApi` | `/settings/credentials` (stored auth secrets — distinct from `entraCredentialsApi`) |
| `workbenchApi` | `/workbench/execute`, `/workbench/queries` |
| `identitiesApi` | `/identities`, `/identities/counts`, `/identities/{kind}/{id}` (kind = person/workload) |
| `dashboardApi` | `/dashboard/identities-by-platform`, `/dashboard/personas-by-type` (`nodesByType`) |
| `riskApi` / `riskRulesApi` | `/risk/summary`, `/risk/findings`, `/risk/rules`, … |
| `appsApi`, `servicePrincipalsApi`, `usersApi`, `groupsApi`, `permissionsApi`, `entraCredentialsApi` | `/entraid/*` inventory (list + detail) |
| `graphApi` | `/graph/persona/{id}` (Cytoscape neighborhood) |
| `healthApi` | `/health` |

## Design tokens

All colors are defined in `tailwind.config.js`:

- `surface` (`#0f172a`) — page background
- `surface-50` (`#1e293b`) — card / sidebar background
- `surface-100` (`#334155`) — hover states
- `brand` (`#6366f1`) — primary actions, active nav, graph nodes

## Adding a new view

1. Create `src/views/MyView.vue`
2. Add a route in `src/router/index.ts`
3. Add a sidebar nav entry in `AppSidebar.vue`

## Adding a new API resource

Add a typed namespace to `src/lib/api.ts` following the existing pattern. Use `useQuery` / `useMutation` from TanStack Query in the component.

## Tasks, runs and platform settings

- `components/tasks/`: `RunDialog` (state, error, live log, stage times), `RunLog` (follows an active run), `RunsPanel` and `LogsPanel` (search across runs), `RunStrip` (last ten runs), `ScheduleField` (cron editor with a preview from the server). Names, states and durations come from `lib/tasks.ts`.
- `components/reports/`: one `views/ReportsView.vue` for every report (`model.ts` holds the catalog, labels and orders). The access reports (Key Vault, Kubernetes, Storage) share one screen; `access` in `model.ts` holds what differs, matching the backend's `access_specs.py`. A row opens `AccessPaths` beside the table (its paths from `/reports/{slug}/paths`), and *Export CSV* / *Export paths CSV* download every matching row from the server. Its *Can* filter is inclusive (anyone who has that access on any resource); *Strongest access* is one bucket per principal, as in the chart.
- `components/tags/`: `tags.ts` (chip coloured by tag key, grid cell, taggable kinds), `EntityTags.vue` (the Tags section `InventoryTable` puts at the top of every drawer for a taggable object; add and remove with `tags.manage`) and `TagRuleDialog.vue` (builder or Cypher, preview). `InventoryTable` adds the Tags column for taggable `entity-kind`s, or with `tagged` (Azure); its filter is `TagSetFilter.vue` (any / all / none of picked tags, suggested with counts from `/tags` for that kind; model `{filterType: 'tags', type, values}`, compiled by the backend's `inventory_query.tag_set`; older text-filter links still work) with `TagSetFloatingFilter.vue` as its summary. Rules and tags in use: `views/settings/TagsView.vue`.
- `components/platforms/`: `PlatformDialog` adds and edits a platform; `SettingsFields` draws its settings from `config_schema` in the platform catalog. Do not add fields for one platform there; describe them in the backend model (see `lib/platforms.ts`).

## Entity detail pages

The shared `/entities/:entityKind/:entityId?platform_id=...` route presents inventory objects, identities, delegated consent records, directory role assignments, and tenants. Use `EntityLink` or `entityHref` from `src/lib/entities.ts` for navigation: entity details open in the current tab by default, with normal browser controls for opening a new tab. Preserve `platform_id` when available so objects collected from different platforms remain distinct. Legacy identity detail URLs redirect to this route.

Details provide an overview, searchable and paginated relationships, requested and granted permissions, delegated consent with user and role context, risk findings, and collected properties. Privilege and hygiene remain separate. Access sections display up to 200 records with explicit totals; relationships paginate independently. Missing entities and ambiguous platform matches have dedicated states.

The backend endpoints are `/api/v1/entraid/entity-details` and `/api/v1/entraid/entity-relationships`. Current consent and role snapshot pointers exclude superseded records. Workbench queries request node metadata explicitly so returned nodes can link to their details without changing other Neo4j API consumers.

## Risk rule page

`/entities/rules/:id` (UUID or rule name) has its own view, `views/RuleDetailView.vue`, with parts in `components/risk-rules/`:

- **Overview band:** matches out of the population with the trend per full evaluation, how to fix, and how the rule works. Keep it to one band; the matches are the page.
- **Matches list below it:** `RuleMatches.vue`, an `InventoryTable` with `row-entity` because rows mix object kinds. The drawer shows the evidence (`MatchEvidence.vue`). Filters are in the URL (`?type=&source=`).
- **Editing:** `RuleFormDialog.vue` and `RuleTestDialog.vue` are shared with Settings → Risk Rules. Built-in rules are fully editable and can be restored to the shipped version.

Matches change only when the rules are evaluated again; the page says so when a rule is ahead of its matches. Labels for stages, categories and parameters live in `lib/rules.ts`.

## Graph explorer

Every graph in the UI is `components/graph/GraphExplorer.vue` over `composables/useGraphExplorer.ts`;
don't add another Cytoscape instance. Backend: `/graph/seed`, `/graph/expand`, `/graph/group`
(`app/services/graph/` in the backend).

- **Directional columns:** the seed in the middle, **exposure** (who controls, inherits or acts as
  it) to the left, **access** (what it can do) to the right, one column per hop. Lenses
  (Overview / Exposure / Access) filter by side.
- **Identity card:** a Persona with its accounts and app registration is one compound node;
  seeding from an account or registration lifts it into its card.
- **Groups:** a relation with more than 7 targets comes back as one group node ("Members (412)",
  "Microsoft Graph · application permissions"); selecting it lets you search and load members 25
  at a time into the group box. Relations over 1,000 skip risk ranking and exact search totals.
- **Encoding:** fill = risk, icon = kind; red edge = derived control (ownership / Azure
  authorization), dashed amber = requested but not granted; edge labels are sentences.
- **State:** each action (expand, load group page, hide, hide kind, collapse) is a step; the
  steps are base64url-encoded into `?s=` so a view can be shared and restored.

## Active Directory inventory

`views/inventory/DirectoryView.vue` is one view for every object type; the tabs (`directorySections` in `lib/inventory-source.ts`) set `?section=`. All types share the entity kind `directory`, and the properties present depend on `object_type`. `DirectoryOverview.vue` is the first tab.

## Inventory overviews

`views/inventory/AzureOverview.vue` (Azure Overview tab) and `EntraOverview.vue` (`/inventory/entra`, the first Entra ID tab) are built from `components/overview/`. Data comes from `/azure/overview` and `/entraid/overview` (no `platform_id` = all tenants, the default), cached server-side. Azure types and regions are shown through `lib/azure-names.ts` (`resourceType()` → name / service / category, `region()`); add new ARM types there. Colours: categorical parts use `SERIES` in order (validated for the dark card surface), ordered scales use `ORDINAL`, risk uses `SEVERITY` and always appears with a label or icon.
