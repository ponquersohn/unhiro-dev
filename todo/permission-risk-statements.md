> **Status (2026-11-13): implemented.** Live-graph dry run matched the legacy policy on all
> ~357k permission edges; the switch-over evaluation changed no app/SP/identity privilege
> level. Deviation from the plan: saves trigger a normal *full* evaluation (~2 min) instead
> of a permission-scoped run — simpler and never stale.

# Plan: Permission risk statements

## Context

Today a permission's risk is a static level from hardcoded Graph lists
(`app/integrations/entraid/services/permission_risk.py`, `classify_permission`). Delegated
consent risk is separate hardcoded Python (`delegated_risk.py`). Everything outside Graph
comes out **unknown**, and nothing can be changed without a code edit.

Permission nodes are global: `EntraIDAppRole` / `EntraIDOAuthScope` are unique by
`permission_id` (`db/neo4j.py:171`). That means a node can't carry a per-platform or
per-app verdict.

**Agreed model:** a permission carries **risk statements**. A statement is a matcher plus
a condition over facts, and it yields a level, a score and a reason. Statements are
evaluated **per grant**, i.e. per edge between an app/SP and the permission, in that
edge's context. On each edge, every matching statement fires and **the highest level
wins**. The result is written **on the edge**.

- **Parents read edges only.** App privilege risk = highest edge level (the existing
  aggregation, no new app-level logic). Anything smarter is a normal `privilege`-tagged
  risk rule.
- **No overrides or exceptions.** App-level exceptions are out of scope.
- **Built-ins work like rules.** The hardcoded Graph lists and the delegated logic become
  built-in statements: code-owned, reconciled on startup, can be disabled or duplicated
  and customised from the UI.
- **Catalog value** (`p.risk_level`) becomes the **observed max**: the highest effective
  level across the edges that currently exist for that permission. A permission nobody
  holds shows no value.
- Facts are open-ended. Statements can test any attribute of the permission, grant,
  principal, app, user or platform. New facts can be added without touching existing
  statements.

## Where statements are evaluated (EntraID)

| Edge | Statement context | Rollup |
|---|---|---|
| `AppReg -[REQUESTS_PERMISSION]-> p` | `grant.kind = requested` | — |
| `SP -[GRANTED_APP_ROLE]-> AppRole` | `grant.kind = application` | — |
| `DelegatedGrant -[GRANTS_SCOPE]-> Scope` (per consent, with `FOR_USER` user and role facts) | `grant.kind = delegated` | onto `SP -[GRANTED_SCOPE]-> p` via the existing `highest_level()` (`delegated_risk.py`) |

The result written on each edge: `effective_risk_level`, `risk_score`,
`risk_statement_ids` (list), `risk_reasons` (list), `risk_evaluated_at`.
`unknown` remains a valid level, and the existing `highest_level` semantics are kept:
unknown beats anything below high. An edge that no statement matches is `unknown`
("unclassified").

## 1. Data model (Postgres)

New `app/models/db/permission_risk_statement.py` (table `permission_risk_statements`,
added to `table_names.py`; created via `Base.metadata.create_all` like the others). It
follows `RuleDefinition` (`app/models/db/rule_definition.py`) and uses the `Auditable`
mixin.

- `id`, `name` (unique slug), `display_name`, `reason` (text shown as the explanation)
- Matcher, all optional, ANDed together:
  - `platform_type`, plus an optional `platform_id`
  - `api_app_id`
  - `permission_id`
  - `permission_name_pattern` (glob, e.g. `*.ReadWrite.All`)
  - `permission_type` (Application / Delegated)
- `condition` JSONB, `risk_level` (`critical|high|medium|low|none|unknown`), `score` (int)
- `enabled`, `builtin`

## 2. Condition language and fact catalog

- New generic module `app/services/permission_risk/conditions.py` holds a pure-Python
  evaluator and a validator. No DB or graph access, so it's easy to unit-test.
  - Grammar: `{"all": [...]}`, `{"any": [...]}`, `{"not": {...}}`,
    `{"fact": "grant.consent_type", "op": "eq", "value": "AllPrincipals"}`.
  - Operators: `eq`, `ne`, `in`, `not_in`, `contains`, `intersects`, `exists`,
    `not_exists`, `gt`, `gte`, `lt`, `lte`, `glob`.
  - A missing fact evaluates to false. To get an "unknown" result, a statement says so
    explicitly (e.g. `user.roles_complete eq false → unknown`).
- **Fact catalog** (`facts.py`): a registry of `name, type, description, allowed_values`,
  one per platform type. It's used for validation on save and by the UI builder.
  - EntraID set:
    - `permission.{id,name,api_app_id,api_name,type,admin_consent_required}`
    - `grant.{kind,consent_type,resource_app_id}`
    - `principal.{type,enabled,owner_org_id,is_first_party,is_own_tenant}`
    - `app.{sign_in_audience,publisher_domain,is_multitenant}`
    - `user.{exists,user_type,role_template_ids,roles_complete,has_scoped_or_custom_role,owned_apps}`
    - `platform.{id,type,tenant_id}`
- **Engine** (`engine.py`): `statements_for(permission_facts)` does the matcher filtering,
  and `evaluate(statements, facts)` returns `(level, score, ids, reasons)` with highest
  wins.

## 3. EntraID fact provider and resolver

New `app/integrations/entraid/services/permission_statement_resolver.py`.

- Three batched Cypher fact queries, one per edge kind in the table above. Each can be
  filtered by `platform_id` and `permission_ids`.
  - The delegated query reuses the joins in `refresh_delegated_risk`
    (`delegation_sync.py:137-196`): snapshot, `FOR_USER`, `HAS_DIRECTORY_ROLE`, owned
    apps.
- `resolve(neo4j, db, platform_id=None, permission_ids=None, dry_run=False)` runs in four
  steps:
  1. Load enabled statements and pre-index them by matcher.
  2. Evaluate each edge.
  3. Write edge properties in batches of 1000, then roll delegated results up onto
     `GRANTED_SCOPE` with `highest_level`.
  4. Set `p.risk_level` / `p.risk_score` on each permission node to the observed max over
     its edges, and reset permissions with no edges to null.
- With `dry_run=True` it returns per-edge before/after levels instead of writing. This
  powers the preview.
- In `RiskEngine.execute` (`app/services/risk_engine.py:136-140`), replace the
  `refresh_permission_risk` + `refresh_delegated_risk` calls with `resolve(...)`.
  - The role-context collection in `delegation_sync.py` stays.
  - `delegated_risk()` / `classify_permission()` are retired once parity is proven.
  - `permission_risk_properties` on ingest (`neo4j_batch_service.py:309`) stops writing
    `risk_level`, since that value is now computed by the resolver.

## 4. Built-in statements (parity with today)

New `app/db/seed_permission_statements.py`, reconciled in `app/db/refresh_seeds.py`
exactly like `refresh_builtin_rules` (upsert by name, delete retired built-ins, never
touch user rows).

- **Application and requested statements:** generated from the `CRITICAL`, `HIGH`,
  `APPLICATION_HIGH`, `MEDIUM`, `LOW` and `BASIC_DIRECTORY_READ` sets, scoped to
  `api_app_id = Graph`.
  - Requested grants are rated **low** (today's floor), plus any explicit requested
    statements.
- **Delegated statements:** a translation of `delegated_risk()` into mutually exclusive
  conditions. Its first-return order becomes explicit `not` clauses, because all matching
  statements fire and order no longer matters. This covers:
  - basic/low → low
  - AllPrincipals → high or medium
  - unresolved user → unknown
  - `PERMISSION_ROLES` admin role at `/` → high
  - incomplete roles or scoped/custom roles → unknown
  - `Application.ReadWrite.All` + owned apps → medium
  - otherwise → medium or base
- **Parity gate:** a test runs the old functions and the new engine over a generated
  matrix (permission × type × consent × roles states) and requires identical levels.
  A one-off script compares edge levels on the live graph before and after the switch.

## 5. Consumers switched to edges

- `app_risk.py`: read `effective_risk_level` from `GRANTED_APP_ROLE` / `GRANTED_SCOPE` /
  `REQUESTS_PERMISSION` edges instead of the `p.risk_level` / CASE mix.
  `unclassified_permission_count` = granted edges that are `unknown`.
- `seed_rules.py`: change the requested rules (`app_critical_permission`,
  `app_high_risk_permission`), `sp_*_permission` and `app_granted_*` to
  `WHERE r.effective_risk_level = ...` on the edge, and drop the CASE patch block
  (around `seed_rules.py:548`).
- `apps.py` detail (`~:300`): the permission's `effective_risk_level` comes from the
  grant or request edge, and its reasons come along with it.
- `delegation_api.py:15` and `permissions.py`: `capability_risk_level` becomes the
  observed max (`p.risk_level`). The per-grant/per-consent level comes from the edge.
- `seed_queries.py` saved searches that use `p.risk_level`: rewrite the ones that mean
  "this grant is critical" to use the edge.

## 6. API

New router `app/api/v1/permission_risk.py`:

- `GET /risk/permission-statements?permission_id=&api_app_id=&platform_type=&builtin=`
  returns the statements that apply to that permission, including broader API-wide or
  pattern statements, each flagged with how it matched.
- `POST/PUT/DELETE /risk/permission-statements[/{id}]`.
  - Validates against the fact catalog.
  - Built-ins only accept `enabled`, the same as rules (`risk.py:160` pattern).
  - On save, enqueues the existing `evaluate_risk` Celery task with a `permission_ids`
    hint. The resolver scopes to those permissions, then rules and app aggregation run
    normally.
- `POST /risk/permission-statements/duplicate/{id}` copies a built-in into an editable
  user statement.
- `GET /risk/permission-facts?platform_type=entraid` returns the catalog for the UI
  builder.
- `POST /risk/permission-statements/preview` takes a draft statement and an optional id
  to replace, runs the resolver dry run on the matching permissions, and returns:
  - counts by before→after level
  - the affected apps whose privilege level would change
- `POST /risk/permission-statements/explain` takes `permission_id` plus an app or SP id
  ("try it"). It returns the facts per edge, each statement with matched/not matched, and
  the result.
- `GET /entraid/permissions/{id}` gains a grant level distribution per platform:
  level × kind × count.

## 7. Frontend (unhiro-frontend)

- `src/lib/api.ts`: add `permissionRiskApi` (statements, facts, preview, explain) and the
  types for them.
- New components in `src/components/permission-risk/`:
  - `StatementList.vue`: applicable statements, with matched-by scope, built-in badge,
    enable toggle, duplicate.
  - `StatementEditor.vue` (`AppDialog`): matcher fields, level, score, reason.
  - `ConditionBuilder.vue`: nested all/any/not groups. The fact dropdown comes from the
    catalog, the operator list depends on the fact's type, and values come from
    `allowed_values`. It has a raw-JSON toggle.
  - `ImpactPreview.vue`: calls the preview endpoint before saving.
  - `TryIt.vue`: pick an app or SP holding the permission and run explain.
- `src/views/EntityDetailView.vue` (permissions kind): new **Risk statements** tab with
  the list, editor, preview and try-it. The overview shows the per-platform level
  distribution.
- `src/views/inventory/PermissionsView.vue`:
  - Rename the "Capability risk" column to **"Observed risk"**.
  - Add a statements-count column.
  - Add an **Unclassified** filter (held, but no statement matches), sorted by `app_count`
    as the work queue.
  - Blade: a short statement summary plus an "Edit statements" link.
- App/SP blades and the app detail: each permission row shows its effective level and,
  on hover, the matched reasons.

## 8. Docs and tracking

- Add `todo/permission-risk-statements.md` (this plan) with an entry in `TODO.md`.
- On completion, update:
  - `BACKEND.md` and the backend `CLAUDE.md` gotchas: parents read edge
    `effective_risk_level`, and the fact catalog is per integration (add facts when
    adding an integration).
  - `unhiro-backend/docs/integration-graph-contract.md`: a new integration must write
    native permission edges and register a fact provider.

## Order of work

1. Condition evaluator, fact catalog and engine, with unit tests.
2. Postgres model, built-in seed and reconcile.
3. EntraID resolver, behind the parity test plus the live-graph diff script.
4. Swap it into `RiskEngine` and switch the consumers (§5). Run a full evaluation and
   compare app levels before and after.
5. API.
6. Frontend.
7. Docs.

## Verification

- Unit tests:
  - `tests/test_permission_conditions.py` (grammar, operators, missing facts, validation).
  - `tests/test_permission_statement_parity.py` (old functions vs built-in statements;
    must match exactly).
  - Update `test_app_risk.py`, `test_delegated_risk.py`, `test_permission_risk.py` and
    `test_risk_engine.py`.
- Live diff:
  1. Snapshot every app's `risk_level` and every edge's level before the switch.
  2. Run `POST /risk/evaluate`.
  3. Expect zero app-level changes. Any edge differences should be explainable (e.g.
     requested edges now carry levels).
- End-to-end:
  1. Add a statement (`api = SharePoint, permission.type = Application → high`).
  2. The preview shows the affected apps.
  3. Save. After the run, those apps' privilege risk and the app detail reasons reflect
     it.
  4. "Try it" explains the result for one app.
  5. The Unclassified queue shrinks.
- `npm run type-check`, `npm run build`, and headless Chrome screenshots of the
  permission detail Risk statements tab and the Permissions grid.
