# Tagging

**Agreed and built 2026-12-23.** Label inventory objects with `key:value` tags, set by hand or by tag rules,
so lists can be filtered by them and risk rules can use them.

## Model

- A tag is `key` or `key:value`, normalised to lower case (`[a-z0-9._:/@-]`, spaces become `-`,
  at most 100 characters). Examples: `audience:multi-tenant`, `env:prod`, `crown-jewel`.
- Taggable kinds use the frontend's entity kinds and row ids:

  | Kind | Label | Id |
  |---|---|---|
  | `users` | `EntraIDUser` | `object_id` |
  | `groups` | `EntraIDGroup` | `object_id` |
  | `service-principals` | `EntraIDServicePrincipal` | `object_id` |
  | `apps` | `EntraIDAppRegistration` | `app_id` |
  | `azure` | `AzureObject` | `uid` |
  | `directory` | `ADObject` | `object_id` |
  | `personas` | `Persona` | `id` (no platform) |

- Graph properties on the node (`tags` is taken by Azure resource tags):
  - `unhiro_tags`: every tag, sorted. Risk rules read this one (`'x' IN n.unhiro_tags`).
  - `unhiro_tags_manual`: tags set by hand.
  - `unhiro_tags_by`: `rule_name=tag` for each tag a rule set (shown in the blade).
  - `unhiro_tags_stamp`: the run that last wrote them (to clear what no longer applies).
- No Tag nodes or edges (the graph holds only real things).

## Manual tags

- Postgres `entity_tags` (kind, platform_id, entity_id, tag, created_by, created_at) is the
  record, because pulls may delete and recreate nodes. Each change is also written to the node
  at once; every tag run writes them again.
- Rules never remove manual tags.

## Tag rules

- Postgres `tag_rules`: name, display name, description, entity kind, condition type
  (`match` builder or `cypher`), conditions, Cypher query, tag template, enabled, built-in,
  customised fields.
- **Builder:** all of a list of `{attribute, operator, value}` (equals, not equals, contains,
  starts with, ends with, one of, exists, missing, greater, less, true, false). Any stored property,
  `extra_*` included. Compiled to Cypher on the server; attribute names checked, values passed as
  parameters.
- **Cypher:** read-only (the risk rules' check). Returns `entity_id`, optionally `platform_id`,
  and the columns the template names.
- **Template:** `crown-jewel` or `dept:{department}`. A list value gives one tag per item; an empty
  value gives none.
- Applied as the first step of every risk evaluation (under its lock), so risk rules can use tags,
  and by a small worker job queued when a tag rule changes. Tags a rule no longer gives are removed.
- Built-in rules (editable, off until switched on): app registration audience
  (`audience:single-tenant|multi-tenant|multi-tenant-personal|personal`), service principal
  audience and owner (`owner:internal|external|microsoft`, `identity:managed`).

## Access

`tags.view` (readers), `tags.manage` (manual tags), `tags.rules.manage` (builder rules),
`tags.rules.cypher` (Cypher conditions; administrators only by default).

## Interface

- Tags column (chips) with a text filter on users, groups, service principals, apps, Azure and AD.
- Tags section in the blade: chips with their source, add and remove with `tags.manage`.
- Settings → Tags: tags in use with counts, rules with preview ("would tag N"), apply now.

## Later

Explore tag filter, persona tags in Identities, a colour/description catalogue, tag-based
risk rule examples.
