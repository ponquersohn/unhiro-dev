# Plan: Unified risk model

Status: agreed direction 2026-12-18, not started. Decisions below; step 1 is the first change.

## Context

Risk is produced in five places today, with three rule formats and two kinds of output:

| # | Mechanism | Rule format | Output |
|---|---|---|---|
| 1 | Risk engine (`risk_engine.py`, `rule_definitions`, 61 rules) | Cypher | `RiskFinding` nodes → `risk_level` / `risk_score` |
| 2 | Permission statements (`permission_risk_statements`, 2,735) | matcher + condition over grant facts | `effective_risk_level` on grant edges |
| 3 | App / persona aggregation (`app_risk.py`, `_dimensions`) | code | `direct/inherited/exposure/hygiene_risk_level` on nodes |
| 4 | Data blast radius (`blast_radius/`, `blast_radius_rules`, 5 rules) | JSON condition over facts | `data_blast_radius_*` on `Identity` / `Persona`, deliberately outside risk |
| 5 | Leftovers | — | `blast_testsource_*` properties, unused `permission_risk_definitions` table, `risk_policy_version` / `risk_classification_status` |

Only findings can be explained, have history and show in rule insights. Everything else is a
level written somewhere with its own logic.

## Model

```
extension (Entra, Azure, Cyera, …) → facts → rules engine → findings → levels
```

- **Extensions produce facts**, by any mechanism they need, including their own editable
  configuration. Permission statements (Entra), role capabilities (`role_grants.classify`,
  Azure) and `records_above_shared` (Cyera) are all calculated facts. Facts belong to the
  extension.
- **Only the rules engine produces findings.** Each extension ships its built-in rules (seeded,
  editable and disableable as today). Rules that span extensions (persona roll-ups, Cyera ×
  Azure) belong to the built-in **`system`** platform (`app/integrations/system/`). Every rule
  has a platform; `platform_type: None` goes away.
- **A finding** = entity + rule + **category** + level + reason (+ evidence, origin).
- **The level of an entity is the highest level among its counted findings.**

### Categories

| Category | Question | Examples today |
|---|---|---|
| `privilege` | What can it do? | Azure sub owner, secret read, vault policy write; granted critical Graph permission; permanent Global Admin |
| `data` | What business data can it read? | Cyera records above the shared amount |
| `exposure` | How easily can someone else act as it? | guest/large group owns or controls it, guest in privileged group, external/stale account, MFA off, public vault |
| `hygiene` | Is it badly maintained? | no owners, expired / long-lived / multiple secrets, multitenant, many permissions |

Key vault secret read is `privilege`: secrets are keys to other things. `data` is business
data from data sources (Cyera and later others).

### Inherited and combined are rules

No separate mechanisms. Both read other findings and run in a later stage (the engine already
has `direct` → `relationship` → `summary`):

- **Inherited:** "X owns or controls Y, and Y has a critical privilege finding" → a `privilege`
  finding on X, reason "via Y", `origin: inherited`.
- **Combined:** "X has a high privilege (or data) finding and an exposure finding" → a higher
  finding on X. Path-specific rules that already combine both in one query
  (`azure_guest_secret_read`, `cyera_exposed_*`) stay as they are; they are more precise.

### Expected privilege (tagging)

Some identities need broad access (management SPs, platform admins, data owners, break-glass).

- A **classification** (`automation`, `platform-admin`, `data-owner`, `break-glass`, …) with
  justification, set_by and expires_at is stored in Postgres (survives graph wipes, audit) and
  copied onto the node before evaluation (e.g. `n.unhiro_class`).
- It marks the entity's `privilege` / `data` findings `status: expected`. Expected findings stay
  visible but **do not count** towards the level.
- Combined rules **still see them**, so "expected admin SP + guest can add a secret" is critical.
- Rules for tagged identities: tag expired; tagged identity gained new scope (drift).
- Candidates are suggested (Owner / UAA / Key Vault Administrator at broad scope, top Cyera
  accounts, admin group members), never tagged automatically.

## Decisions (2026-12-18)

- **Recategorisation and blast radius ship together** (step 1 below).
- **`risk_level` = highest counted finding in `privilege`, `data`, `exposure`.** Hygiene has its own
  `hygiene_level` and does not raise `risk_level`; a combined rule can escalate when hygiene
  matters (e.g. long-lived secret + high privilege).
- **`risk_score` stays, for sorting only**: orders entities within a level. Never changes a level.
- **Source facts live on observation nodes** (long term over properties): a source's record of an
  identity is a real object in that source, linked to the matched account.
  `(:EntraIDUser)-[:OBSERVED_AS]->(:CyeraIdentity:Observation {uid, source_platform_id, run,
  observed_at, records, records_above_shared, trust_level, stale, enabled})`. Replaces the
  `blast_<source>_<fact>` properties and the prefix/cleanup logic in `blast_radius/store.py`.
  Updates the "graph holds only real things" rule: observations of a real source record are allowed.

## Migration

### Step 1 — Categories, `system` platform, Cyera as `data` rules (one change)

**Categories**
- Allowed: `privilege`, `data`, `exposure`, `hygiene` (validated in the rule schema; migrate stored
  values, including user-duplicated rules).
- `security` → `privilege`: `sp_critical_permission`, `sp_high_risk_permission`,
  `app_critical_permission`, `app_high_risk_permission`, `user_permanent_global_admin`.
- `security` → `exposure`: `user_guest_owns_app`, `user_guest_in_security_group`,
  `group_security_with_guest_members`, `group_owns_app`, `user_mfa_disabled_privileged`.
- Azure: rules about who can reach/take over (`guest_*`, `external_*`, `large_group_write`,
  `public_vault`, `purge_protection_disabled`, `legacy_vault`, `unresolved_privilege`) are reviewed one
  by one: path-specific guest × capability rules stay `privilege`-level scenario rules, vault
  configuration rules become `exposure`. Decide per rule in the change.
- `inherited` (6, all disabled) → `privilege`, relationship stage; stay disabled until step 3.
- `risk_engine._dimensions`: write `privilege_level`, `data_level`, `exposure_level`,
  `hygiene_level` next to the old fields (removed in step 2).

**`system` platform**
- `ENTITY_CONFIG`: `(None, persona|principal|identity)` → `("system", "persona")`; drop the legacy
  aliases after migrating stored rules.
- `stage()` (`risk_engine.py:68`): use `evaluation_stage` only; set it explicitly on the roll-ups.
- Persona roll-ups become **per category**: "persona has a critical/high `<category>` finding" for
  privilege, data, exposure (6 rules; hygiene is not rolled up into risk). The roll-up finding
  carries the category of what it rolls up.
- Entra built-ins move from `app/db/seed_rules.py` into the Entra extension; `system` rules into
  `app/integrations/system/`. Seeding/refresh collects built-ins from every registered platform.

**Cyera**
- Import writes `CyeraIdentity:Observation` nodes (MERGE on `source_platform_id` + `uid`) and an
  `OBSERVED_AS` edge from the matched `EntraIDUser` (matching stays in `blast_radius/accounts.py`:
  unambiguous only). Unmatched records are kept without an edge, so they can be counted and shown.
  After a **complete** import, delete this platform's observations from earlier runs.
- `report_only` keeps working: count levels without writing.
- Rules on platform `cyera`, `entity_type: identity` → `("Identity", "object_id")` in
  `ENTITY_CONFIG`, category `data`, Cypher over the observation, e.g.
  `MATCH (i:EntraIDUser)-[:OBSERVED_AS]->(c:CyeraIdentity) WHERE c.enabled AND
  c.records_above_shared >= $min RETURN i.object_id AS entity_id, i.source_platform_id AS
  source_platform_id, {records: c.records_above_shared} AS evidence`. Thresholds in
  `condition_params` so they stay tunable.
- `cyera_records_{critical,high,medium}` → `data`; `cyera_exposed_{critical,high}` → combined
  rules (data × exposure), kept as single queries.
- Rule evaluation after a Cyera import (today `calculate()` runs after it): trigger a normal risk
  evaluation.
- Remove: `blast_radius/{calculate,rules,store,sources}.py` (facts catalogue moves to the Cyera
  extension or goes away), `blast_radius_rules` table + seeds, `data_blast_radius_*` and
  `blast_*` properties (one-off cleanup query).
- Graph explorer / `visible()`: treat `Observation` like `RiskFinding` bookkeeping unless asked for.
- Frontend: `BlastRadiusFacts.vue`, `UserOverview.vue`, `IdentitiesView.vue`, `UsersView.vue`,
  `EntityDetailView.vue`, `reports/model.ts`, `lib/identity.ts`, `lib/api.ts` read `data_level` and
  `data` findings (and the observation for the facts panel) instead of `data_blast_radius_*`.
- Update `todo/data-blast-radius.md`.

**Done when:** every rule has one of the 4 categories and a platform; no `platform_type: None`;
Cyera levels match today's `data_blast_radius_level` counts on the live graph (1,788 / 3,106 /
11,131) as `data` findings; the overall `risk_level` now includes them.

### Step 2 — Levels from findings only

- Per entity: `risk_level` = highest counted finding; per category `privilege_level`,
  `data_level`, `exposure_level`, `hygiene_level` (replace `direct/inherited/exposure/hygiene_risk_level`
  from `_dimensions` and `app_risk.py`).
- `aggregate_app_risk` and the persona floor from SP grants become rules (privilege from granted
  permission levels is already a rule: `app_granted_*`).
- `risk_score`: ordering within a level only (e.g. counted findings), never changes a level.
- `risk_level` ignores `hygiene`; `hygiene_level` stands alone.
- Backend: ~20 files use `risk_score`, ~12 the dimension levels; frontend ~8. API schemas keep
  field names where practical during the switch.

### Step 3 — Inherited and combined rules

- Rewrite and enable the 6 `inherited` rules as `privilege` relationship-stage rules with
  evidence of the control path.
- First combined rules: high privilege + exposure → critical; high data + exposure → critical.

### Step 4 — Classifications and expected findings

- Postgres table, API, UI on the identity page ("mark as expected …", required justification,
  expiry), copy onto the node before evaluation.
- Engine: set `status: expected` on matching findings; level ignores expected findings.
- Drift and expiry rules; candidate suggestions.

### Step 5 — Cleanup

- Remove `blast_testsource_*` properties, `permission_risk_definitions` table,
  `risk_policy_version`, `risk_classification_status`.
- Optional: rename edge `effective_risk_level` to a fact-like name (e.g. `permission_severity`)
  so "risk" on an entity always comes from findings.

## Open questions

1. **Combined rules:** how far to escalate (one step up, or straight to critical)?
2. **Classifications:** which classes, and is one classification per identity enough?
3. **Rename** `effective_risk_level`?
4. **Azure rules:** per-rule category for the configuration rules (`public_vault`,
   `purge_protection_disabled`, `legacy_vault`) — exposure or hygiene?
