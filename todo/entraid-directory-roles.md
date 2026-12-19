# Collect Entra ID directory roles + free user/group fields, and wire the rules & searches they unlock

## Context

We recently added EntraID users and groups to the graph and (in the prior change) added
the directory-data-backed risk rules and workbench searches that the *currently collected*
facts support (`user_type`, `security_enabled`, `MEMBER_OF`, `OWNED_BY`).

This is the follow-up to "any other facts to collect?" — what additional EntraID facts
unlock more user/group risk. Two disabled rules in `seed_rules.py`
(`user_permanent_global_admin`, `user_mfa_disabled_privileged`) are blocked on data we
don't collect: **directory role assignments** and **MFA state**.

**Decisions made with the user:**
- Tenant app registration already has **Directory.Read.All**. Scope this change to
  **"free fields + directory role data"** (no new Graph consent). MFA / sign-in activity
  (which need `AuditLog.Read.All` / `Reports.Read.All`) are explicitly deferred to a later
  "Everything" pass — so `user_mfa_disabled_privileged` stays disabled, and we do **not**
  add `signInActivity`.
- Deliver **end-to-end**: collect the facts *and* wire the risk rules + workbench searches
  they unlock.

**Verified during planning:** the msgraph SDK exposes
`directory_role_collection_response` and `directory_object_collection_response`; the
directory-sync config flags are `sync_users_and_groups` / `sync_group_memberships`
(`full_poll.py:86-87`).

**Key data-shape constraint:** `/directoryRoles` returns only *activated* roles, and
`/directoryRoles/{id}/members` returns *effective* members without distinguishing
permanent vs PIM-eligible. So the blocked rule's `assignment_type='permanent'` predicate
cannot be satisfied. Resolution: stamp `assignment_type='active'` on `HAS_ROLE` edges
(forward-compatible with a future PIM collector) and classify privilege by the **role**,
not the assignment — renaming the rule to "holds a privileged directory role".

---

## 1. Free fields (Directory.Read.All already covers these)

Widen the `$select` and serialized dicts in the collector, and the props in the batch
writers. **Exclude `signInActivity`** (needs AuditLog.Read.All).

**Users** — `entra_collector.py` `stream_all_users()` (`$select` ~line 1229, dict ~1239):
add `accountEnabled`, `createdDateTime`, `onPremisesSyncEnabled` → dict keys
`account_enabled`, `created_datetime`, `on_premises_sync_enabled`. Coerce
`created_datetime` to ISO string in the collector (`.isoformat()`) so the write path
matches the certificate pattern.

**Groups** — `stream_all_groups()` (`$select` ~line 1271, dict ~1284): add
`isAssignableToRole`, `groupTypes`, `createdDateTime`, `membershipRule`, `visibility` →
dict keys `is_assignable_to_role`, `group_types`, `created_datetime`, `membership_rule`,
`visibility`.

**Batch writers** — `neo4j_batch_service.py`:
- `create_user_nodes_batch()` (props ~221, query ~233): add the three props; add temporal
  coercion line `SET u.created_datetime = datetime(u.created_datetime)` before the
  `created_at` CASE (mirrors cert writer at lines 357-360; per the temporal invariant in
  CLAUDE.md). `_strip_none` protects against nulling on missing values.
- `create_group_nodes_batch()` (props ~259, query ~271): add the five props; add
  `SET g.created_datetime = datetime(g.created_datetime)` coercion.

---

## 2. New `EntraIDDirectoryRole` node (global catalog, like permission nodes)

- **`constants.py`**: `NODE_DIRECTORY_ROLE = "EntraIDDirectoryRole"`;
  `REL_HAS_ROLE = "HAS_ROLE"`.
- **`nodes.py`**: `EntraIDDirectoryRoleNode(EntraIDNode)` with
  `label = NODE_DIRECTORY_ROLE`, `merge_keys = ("role_template_id",)` (single global key,
  mirrors `EntraIDPermissionNode`). Not an `:Identity`.
- **`db/neo4j.py` `init_constraints()`** (lines 140-177): add global single-key constraint
  `CREATE CONSTRAINT entraid_directory_role_id ... REQUIRE r.role_template_id IS UNIQUE`
  (near the permission-catalog constraints ~156) and lookup index on `r.role_name`. **No
  per-label risk index** — the consolidated `:RiskObject` index covers it.
- **Static privilege classification** (module-level dict in `neo4j_batch_service.py`,
  mirroring how `permission_catalog` assigns `risk_level`): map well-known
  `roleTemplateId` GUIDs (and a `role_name` fallback) → `critical`/`high`. Includes Global
  Administrator, Privileged Role Administrator, Privileged Authentication Administrator
  (critical); Application/Cloud Application/User/Exchange/Conditional Access/Security/
  Helpdesk/Password/Authentication Administrator (high).
- **`create_directory_role_nodes_batch()`** (new, after `create_permission_nodes_batch`):
  UNWIND/MERGE on `role_template_id`, stamping `role_name`, `description`, `is_privileged`,
  and the static classification under **`role_risk_level` / `role_risk_score`** —
  deliberately NOT `risk_level`/`risk_score`, which the risk engine's
  `_aggregate_risk_scores` (risk_engine.py:264-283) owns and would overwrite.

---

## 3. New `HAS_ROLE` relationship + orchestration

- **`create_role_assignment_relationships_batch()`** (new, after the membership writer
  ~line 781): MATCH-only, **3-way partition** by `member_type`
  (user / group / service_principal — vs the 2-way membership writer), MERGE `HAS_ROLE`
  with `assignment_type='active'` and `scan_marker`. Target role keyed by global
  `role_template_id`; member keyed by `(object_id, source_platform_id)`.
- **`collect_directory_roles()`** (new collector method after `stream_all_groups`):
  page `/directoryRoles` (reusing the raw-URL + `_fetch_delta_page` pattern at lines
  1148-1220), and for each role page `/directoryRoles/{id}/members`, reading `@odata.type`
  from `additional_data` to set `member_type`. Returns `(roles, edges)` where edges are
  `{member_id, role_template_id, member_type}`. Imports
  `DirectoryRoleCollectionResponse`, `DirectoryObjectCollectionResponse` (verified present).
- **`full_poll.py` `_sync_directory()`** (lines 486-551): after the nested-group membership
  block (before the stale-sweep at 543), add a `syncing_roles` step that calls
  `collect_directory_roles()` → `create_directory_role_nodes_batch()` →
  `create_role_assignment_relationships_batch(..., scan_marker=scan_id)`. Add
  `roles` / `role_assignments` counts to the returned `directory_summary` (flows into
  `result.details.directory` automatically). SPs already exist by this point (written in
  `_execute_scan` before `_sync_directory`). Roles are a global catalog — not swept, no
  CONTAINS edge.

---

## 4. Risk engine config

- **`risk_engine.py` `ENTITY_CONFIG`**: add
  `("entraid", "directory_role"): ("EntraIDDirectoryRole", "role_template_id")` (after the
  `group` row already added). Required so the role-targeting rule's findings persist.

---

## 5. Risk rules (`seed_rules.py BUILTIN_RULES`)

All `condition_query` Cypher avoids the write-keyword tokens
(`create|merge|set|delete|remove|detach`) checked by `validate_cypher`, and returns
`entity_id` matching the `id_field` for its `entity_type`.

- **Rename + unblock** `user_permanent_global_admin` → `user_holds_privileged_role`
  (enabled): `MATCH (u:EntraIDUser)-[:HAS_ROLE]->(r:EntraIDDirectoryRole) WHERE
  r.role_risk_level IN ['critical','high']`. (`refresh_builtin_rules` deletes the old name,
  inserts the new.) Critical / score 100.
- **`group_assignable_to_role`** (medium): `g.is_assignable_to_role = true`.
- **`group_holds_privileged_role`** (high): group with a privileged `HAS_ROLE` edge.
- **`sp_holds_privileged_role`** (critical): service principal with a privileged role
  (workload-identity persistence).
- **`guest_holds_privileged_role`** (critical): `user_type='Guest'` + privileged role.
- **`user_disabled_owns_app`** (high): `account_enabled = false` user still `OWNED_BY` an
  app (uses the new free field).
- **`user_disabled_with_role`** (high): disabled user still holding a directory role.
- **`role_with_excessive_members`** (medium, `entity_type: directory_role`): privileged
  role with `> 5` standing members — exercises the new ENTITY_CONFIG row.

`user_mfa_disabled_privileged` stays **disabled** (MFA deferred).

---

## 6. Workbench searches (`seed_queries.py EXAMPLE_QUERIES`)

New **Roles** category: Privileged Role Holders; Role Assignment Counts; Role-Assignable
Groups; Guests with Directory Roles; Service Principals with Directory Roles.

Additions to **Users**: Recently Created Users (`created_datetime`); Disabled User Accounts
(`account_enabled = false`); Cloud-Only vs Synced Users (`on_premises_sync_enabled`).

`refresh_example_queries` upserts by name on startup; new categories surface automatically
(backend + frontend categories are dynamic).

---

## Critical files

- `app/integrations/entraid/services/entra_collector.py` — `$select` widening + `collect_directory_roles()`
- `app/integrations/entraid/neo4j_batch_service.py` — user/group props, role node writer, HAS_ROLE writer, privileged-role classification dict
- `app/integrations/entraid/tasks/full_poll.py` — `_sync_directory()` role step
- `app/integrations/entraid/models/graph/constants.py` + `nodes.py` — role label/rel + node class
- `app/db/neo4j.py` — role constraint + index
- `app/services/risk_engine.py` — `directory_role` ENTITY_CONFIG row
- `app/db/seed_rules.py` — unblock/rename + 7 new rules
- `app/db/seed_queries.py` — Roles category + Users additions

---

## Verification

1. Apply schema: restart backend, or `python -c "from app.db.neo4j import neo4j_conn; neo4j_conn.init_constraints()"`.
2. Re-seed: `python -m app.db.refresh_seeds` (deletes renamed rule, inserts new rules/queries).
3. Ensure platform `config.sync_users_and_groups = true` (and `sync_group_memberships = true`), then trigger a full poll. Watch for the `[ROLES] N roles, M assignment edges` log and `syncing_roles` progress.
4. Spot-check nodes/edges:
   - `MATCH (r:EntraIDDirectoryRole) RETURN r.role_name, r.role_risk_level ORDER BY r.role_risk_level`
   - `MATCH (m)-[:HAS_ROLE]->(r:EntraIDDirectoryRole) RETURN head([l IN labels(m) WHERE l STARTS WITH 'EntraID']) AS t, count(*)`
5. Confirm free fields + temporal coercion landed (sortable, not strings):
   `MATCH (u:EntraIDUser) WHERE u.created_datetime IS NOT NULL RETURN u.account_enabled, u.on_premises_sync_enabled, u.created_datetime LIMIT 5`
6. Run a risk evaluation; check findings exist for the new rule names and that
   `EntraIDDirectoryRole` nodes got materialized `risk_level` (validates the ENTITY_CONFIG row).

## Risks

- `/directoryRoles` returns only *activated* roles (an unactivated privileged role with no members is invisible — acceptable).
- Permanent vs PIM-eligible is unknowable here → `assignment_type='active'`, rule says "holds privileged role", not "permanent". Future PIM collector adds `'eligible'` edges with no schema change.
- A user privileged *transitively* via a role-assignable group gets no direct `HAS_ROLE` edge; covered in two hops by `group_holds_privileged_role` + `MEMBER_OF`. A transitive rule is a possible follow-up.
- `HAS_ROLE` stale edges aren't swept (roles aren't in `sweep_stale_directory_nodes`) — same gap as `MEMBER_OF` today; optional scan_marker sweep later.
- Use `role_risk_level`/`role_risk_score` on role nodes, never `risk_level`/`risk_score` (the engine clobbers the latter).
- **watchmedo gotcha:** editing any `.py` SIGTERMs the Celery worker and kills in-flight tasks — finish edits and let the worker restart *before* triggering a poll.

---

## Future ("Everything" pass — needs new Graph consent)

- **MFA registration state** (`Reports.Read.All` / `AuthenticationMethod`) → unblocks `user_mfa_disabled_privileged`.
- **Sign-in activity** (`AuditLog.Read.All`, `signInActivity` on `/users`) → stale-account detection, last-sign-in for privileged users.
- **PIM eligible assignments** (`/roleManagement/directory/roleEligibilitySchedules`) → `assignment_type='eligible'` edges, permanent-vs-eligible rules.
