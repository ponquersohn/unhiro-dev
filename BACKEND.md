# Backend Architecture

All backend code lives in `unhiro-backend/`. The application is a FastAPI server paired with a Celery worker, both started together via `python run-backend.py`.

## Folder Structure

```
unhiro-backend/
└── app/
    ├── api/          # API layer (global)
    ├── core/         # Shared core utilities
    ├── db/           # Database drivers and migrations
    ├── integrations/ # Integration-specific code
    ├── models/       # Global data models
    ├── services/     # Global services
    ├── workers/      # Celery worker code
    └── tests/        # pytest tests
```

## app/api

All global API code lives here. Routes are versioned under `v1/`, `v2/`, etc. Pydantic schemas for request/response are kept under `api/schemas/`. Integration-specific routes are registered separately inside each integration folder (see below).

## app/core

Generic, shared utilities that everything else depends on: authentication, configuration, and engine-related settings. Nothing integration-specific belongs here.

## app/db

Database connectivity and migrations. PostgreSQL and Neo4j drivers live here alongside SQL migration scripts and seed data. Alembic migration config is at `migrations/`.

## app/integrations

All integration-specific code is self-contained here. Each integration gets its own subfolder and owns its models, schemas, services, and tasks. Current integrations include:

Read-only permissions each collector needs: `unhiro-backend/docs/required-permissions.md`.

- **entraid** — Microsoft Entra ID / Azure AD integration. Handles data collection, graph processing, and permission resolution. Granted application permissions come from the app role assignments themselves (managed identities included), not from what a registration requests. After a complete pull, `sweep_stale_links` removes granted and requested permissions, credentials and "defined by" links the pull no longer saw, and `sweep_unused_permissions` removes catalog permissions no tenant uses (shared catalog: anything a poll wrote in the last hour stays). After each consent import, `cleanup_unpublished` removes every grant and role snapshot except the published ones, so a failed cleanup is redone by the next import. Graph leaves service principals out of a group's member list, so their groups are read from their own side (`/servicePrincipals/{id}/memberOf`) and compared separately (`diff_principal_memberships`). A member list whose next-page link keeps expiring (`Directory_ExpiredPageToken`) is restarted with a backoff; a link that waited in the queue too long is not used at all. A group still unread after that keeps its previous members and is marked `members_current = false`; the poll finishes, `DirectoryCoverage` is `Partial` with `unread_only` when nothing else is missing, and only Azure access through those groups (or groups they are nested in) counts as incomplete. With `collect_attributes` on, `services/attributes.py` also keeps additional Entra attributes (extra standard fields, last sign-in, on-premises extension attributes, directory extensions found through `getAvailableExtensionProperties`, custom security attributes) as `extra_<name>` properties on users, groups, service principals and app registrations; `extra_keys` and `extra_names` list them, so the next pull removes values that went away and the detail blades label them with their Graph names. Fields that need a permission the app lacks are tried once (`$top=1`) and left out, so the pull does not fail; custom security attributes come back empty without `CustomSecAttributeAssignment.Read.All`, so the pull logs a hint when none were found. Users and groups only carry them when the whole directory is read.
- **azure** — Azure resources and access. `services/authorization.py` decides `coverage` and `authorization_complete` per subscription from the stored per-dataset coverage and the linked Entra platform's memberships; the Azure poll and the link run (after every poll) both use it, so an Entra poll that completes memberships takes effect without another Azure poll. `services/resource_access.py` is one engine for the Key Vault, Kubernetes and Storage Access reports: who can do what on each resource and through which paths (role assignments at any scope, grants set on the resource, directly or through groups). `services/access_specs.py` says what differs per kind: access levels, the capabilities that give them, and the resource setting a capability needs, for example account keys only where shared key access is on. Those settings (`settings_known`, `local_accounts`, `entra`, `azure_rbac`, `admin_principals`, `shared_key`, `public_blobs`) come with the resources of an Azure pull; until then an unknown setting counts as if the grant works. Resources of subscriptions that are gone or unreadable (`coverage = 'Unavailable'`) and incomplete stubs do not count. Deny assignments are not subtracted, and roles defined inside a cluster are not collected. The models are built together in Python with resource sets as bit masks, cached per graph version, and rebuilt in the background after a task finishes. The reports, their paths panel (`/reports/{slug}/paths`) and their CSV exports (`/export?what=principals|paths`) all read them.
- **cyera** — Fact source for the Data Blast Radius. Owns no graph nodes; writes properties on existing accounts.
- **active_directory** — Windows Active Directory over LDAPS: accounts, groups, computers, policies, certificate services and the permissions between them. See `unhiro-backend/docs/active-directory.md`.
- **system** — A built-in system integration used to define system-wide background tasks (e.g. health checks, internal jobs).

New integrations should follow the same structure: a definition file, plus `api/`, `models/`, `services/`, and `tasks/` subfolders as needed.

## app/models

Global data models shared across the application, organized by storage layer:

- **db/** — SQLAlchemy ORM models for PostgreSQL
- **graph/** — Node/relationship models for Neo4j
- **domain/** — Pure domain models (storage-agnostic)

Integration-specific models live inside `app/integrations/<name>/models/`, not here.

## app/services

Global services that back the global models and APIs: credential management, platform and task lifecycle, worker management, Neo4j operations, and risk/permission catalog logic.

- `permission_risk/` — **permission risk statements**: condition language (`conditions.py`), per-platform fact catalog registry (`facts.py`), statement matching + "all matching fire, highest wins" evaluation (`engine.py`). Statements live in Postgres (`permission_risk_statements`, model `PermissionRiskStatement`); built-ins come from `app/db/seed_permission_statements.py`. Each integration's resolver (EntraID: `integrations/entraid/services/permission_statement_resolver.py`) evaluates them per grant edge during every risk evaluation. API: `app/api/v1/permission_risk.py` (`/risk/permission-statements`, `/risk/permission-facts`, preview, explain). Design: `todo/permission-risk-statements.md`.

- `linking.py` — **connects platforms** after every successful poll: people (`people.py`), Active Directory domains and Azure access to Entra accounts. Runs as `LinkTask` on the System platform, sets the Azure access flags again (`azure/services/authorization.py`), then queues the risk evaluation. Polls that finish together share one run.

- `risk_snapshot.py` — **the published risk state.** A finished evaluation copies every scored object and its findings to Postgres in one transaction; `GET /risk/export` reads only that. The graph changes during pulls and evaluations, so never export risk from it.

- `blast_radius/` — **Data Blast Radius**: sources write facts on accounts, editable rules turn them into one level, and the persona gets its highest account. Independent of the risk engine. Design and how to add a source: `todo/data-blast-radius.md`.

- `live_details.py` — details of one account read from its source on request and cached for an hour (encrypted). An integration registers a `LiveSource`; `/live-details/users/{id}` lists the connected ones and `/live-details/users/{id}/{source}` reads one.

- `graph/` — **graph explorer** behind every graph in the UI (`/graph/seed`, `/graph/expand`, `/graph/group` in `app/api/v1/graph.py`). `relations.py`: one registry per relationship type (side: access = right / exposure = left, edge sentence, bucket label; `OWNED_BY` and raw Azure exposure edges are hidden in favour of the derived `CONTROLS` from `entity_details.assessed_page`). `elements.py`: Cytoscape elements built on `entity_details.reference()` (node id = `elementId`), group nodes, `from_workbench_rows` for Workbench results. `explore.py`: seed (lifts accounts/registrations into their Persona card), expand (buckets over 7 become group nodes; relations over 1,000 use the degree store and a label sample instead of row scans), group pages (search, risk-ranked unless large). Queries name relationship types and directions so dense nodes (a 352k-member group) stay fast.
- `rule_insights.py` — the **risk rule page**: `/risk/rules/{id}/insights` (reach and history), `/matches` (paged, with a one-line reason per object) and `/matches/{finding_id}` (full evidence). Users can edit every field of a built-in rule: rewritten fields are listed in `customized_fields` and skipped by the startup refresh, and `POST /risk/rules/{id}/restore` brings the seed back. Queries are checked with `EXPLAIN` on save, since one broken rule fails a whole evaluation. Every built-in rule needs a `description` and `remediation` (tested); the Azure texts are in `integrations/azure/rule_texts.py`.
- `tagging.py` — **tags** on inventory objects (`key` or `key:value`). Tag rules (`tag_rules`, model `TagRule`; built-ins in `app/db/seed_tag_rules.py`, reconciled on startup and switched off until someone turns them on) are a builder condition compiled to read-only Cypher, or Cypher, plus a template such as `dept:{department}`. `apply_all` runs them as the first step of every risk evaluation (an Azure-only evaluation does only Azure kinds), and the `apply_tags` task runs them after a rule changes; a rule that fails keeps its earlier tags. Tags set by hand are kept in `entity_tags` (pulls may recreate nodes) and written to the node at once. On the node: `unhiro_tags` (all; what lists, filters and risk rules read), `unhiro_tags_manual`, `unhiro_tags_by` (`rule=tag`) and the indexed `unhiro_tags_stamp`, which clears tags a run no longer gave. `tags` itself is taken by Azure resource tags. List endpoints filter them with the `tags` kind of `InventoryGridParams`. API: `app/api/v1/tags.py`; Cypher conditions need `tags.rules.cypher`. Design: `todo/tagging.md`.
- `overview.py` — **inventory Overview** plumbing: builders register per platform type (`@register("azure")` in `integrations/azure/services/overview.py`, `"entraid"` in `integrations/entraid/services/overview.py`; Entra also accepts `ALL` = every enabled tenant), run their aggregate queries in parallel, and cache the payload in Redis (`overview:v2:<type>:<id>`, 24 h safety TTL). The risk-evaluation task calls `rebuild_all` when it finishes, so pages read a warm cache; `?refresh=true` recomputes on demand. Cold builds take 3–12 s on large tenants.

- `run_service.py` — **task runs** (table `task_executions`): list, detail, log, and search across logs, behind `/settings/executions` and `/settings/execution-logs`. Lists put their total in `X-Total-Count`, because the CLI reads them as plain arrays.
- `worker_service.py` — **workers are ephemeral**: a clean stop removes the record, a restart replaces the one with the same node name, and a silent worker is offline after 2 minutes and removed after `WORKER_OFFLINE_RETENTION_MINUTES` (60). Its unfinished runs are then marked failed, since an active run blocks its task. Runs refer to workers by `workers.name` (the Celery node name). Every 5 seconds a worker reports `busy` slots and applies the parallelism in `worker_settings`, kept per worker group (`UNHIRO_WORKER_GROUP`, default `default`, so it survives pod replacement; a worker starts with `UNHIRO_WORKER_CONCURRENCY` slots, or one per CPU; settings of groups unused for 30 days are dropped): the pool grows at once and shrinks only by idle processes (`worker_monitor.resize`). The scheduler is not a task: every worker's main process runs a `SchedulerThread` that ticks every 10 seconds, and the lease on the `SchedulerTask` row (`scheduler_service.claim`, 90 s, given back at shutdown) lets one worker start due runs. It takes no slot; the worker that holds the lease reports `runs_scheduler`.

**Task logs** never hold formatted log arguments, because those can contain names or secrets. A line is kept as written only when it goes through `log_event` (`app/workers/task_log.py`) or `update_progress`; use fixed words and counts there. Other lines reach a run's log only from warning level up, as a code location.

**Platform settings** are described by the config model of each integration: `title`, `description` and `ui` hints (`config_schema` in `api/schemas/platforms.py`). The UI builds its form from that schema, so a new setting needs a title and nothing in the frontend.

Integration-specific services live inside `app/integrations/<name>/services/`.

## app/workers

Celery worker infrastructure: base task class, worker configuration, task registry, credential helpers, and worker monitoring. At least one Celery worker must be running alongside the API server.

## app/tests

pytest test suite. (Structure to be defined as coverage grows.)

---

## Graph Model Architecture

The graph layer uses Neo4j and follows a **federation** model: a thin generic spine
shared across all integrations, with each platform keeping a native subgraph below the
"waterline". Two docs in `unhiro-backend/docs/` govern this — **read them before
touching the graph or adding an integration:**

- **[`identity-graph-model.md`](docs/identity-graph-model.md)** — the design and
  rationale (the "why"; deliberately no code).
- **[`integration-graph-contract.md`](docs/integration-graph-contract.md)** — the
  prescriptive rules and wiring checklist for a new integration (the "how").

What follows is a quick orientation; the contract doc is authoritative.

### The spine (generic, `app/models/graph/`)

- **`node.py`** — `GraphNode` base + `GraphNodeData` dataclass. Every node class declares
  `label`, `merge_keys`, and optional `mixin_labels`; factories return `GraphNodeData`,
  which carries label + composite key + properties + mixin labels together.
  `neo4j_service.create_or_update_node()` accepts it directly and stamps mixin labels.
- **`persona.py`** — the **`Persona` anchor node**: one per real-world subject,
  `kind: person | workload`, thin/attribute-light. The correlation/dedup lens. v1 keys
  it by the reliable shared key (email/UPN for person, app_id/client id for workload).
- **`identity.py`** — the **`Identity` mixin**. Per-platform accounts that *authenticate
  and hold access* inherit it, carry the `:Identity` label, and implement
  `normalize_identity_key(raw) -> str | None`. Linked to a `Persona` via `HAS_IDENTITY`.
- **`labels.py`** — cross-cutting mixin labels (`:RiskObject`, `:Credential`,
  `:Scope`, `:CloudAccount`) and generic edges (`CONTAINS`, `HAS_FINDING`).

```
(:Persona {kind:'person',   id:"jane@co.com"})-[:HAS_IDENTITY]->(:EntraIDUser:Identity)
(:Persona {kind:'workload', id:<app_id>})      -[:HAS_IDENTITY]->(:EntraIDServicePrincipal:Identity)
                                                -[:HAS_REGISTRATION]->(:EntraIDAppRegistration)
```

### Platform-specific layer — `app/integrations/<name>/models/graph/`

Each integration owns its native nodes entirely; everything below `:Identity` is
unconstrained. Labels are prefixed with the platform name in PascalCase
(`EntraIDServicePrincipal`, future `AWSIAMRole`, `GitHubAppInstallation`). Folder:
`constants.py` (NODE_*/REL_*), `base.py` (`<Name>Node` with platform/tenant tracking),
`nodes.py` (concrete classes; accounts inherit `Identity`, secrets carry `:Credential`,
the boundary carries `:Scope:CloudAccount`).

### The contract in one line

A new integration must: (1) expose authenticatable accounts as `:Identity`; (2) anchor
them under a `Persona` via `HAS_IDENTITY`; (3) tag risk via `:RiskObject` + `RiskFinding`;
(4) tag secrets via `:Credential` with a uniform `expires_at`; (5) model boundaries as
`:Scope` nodes with a `CONTAINS` tree. Permission mechanics stay **native** — never
generalized. Full step-by-step wiring is in
[`integration-graph-contract.md`](docs/integration-graph-contract.md) §4–5.
