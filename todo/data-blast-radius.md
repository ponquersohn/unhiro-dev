# Data Blast Radius

Status: steps 1 and 2 built (2026-12-16): Cyera import, levels on users and personas, live details.

> **Superseded in part (2026-12-18):** blast radius is becoming a normal risk (category `data`) — see [risk-model.md](risk-model.md).

How much sensitive data is exposed if an account is compromised or misused, as one level per
account. Cyera is the first source; others can be added. It is separate from risk: account and
persona risk levels, scores and categories do not change.

```
source (Cyera, ...) -> facts on the account -> rules -> data_blast_radius_level -> persona (highest)
```

| Layer | Where |
|---|---|
| Source registry, storage, account matching | `app/services/blast_radius/{sources,store,accounts}.py` |
| Rules (`blast_radius_rules` in Postgres) | `rules.py`, built-ins in `app/db/seed_blast_radius_rules.py` |
| Result on account and persona | `calculate.py` |
| Cyera import | `app/integrations/cyera/` |

## Decisions

- Facts are properties on the account, `blast_<source>_<fact>`. No new nodes or edges. A source
  writes and clears only its own properties.
- Every matching rule fires and the highest level wins. A missing fact never raises a level.
- No `RiskFinding` nodes: the risk engine would count them in the account's overall risk.
- Facts describe what could be reached. How likely an account is to be compromised is something
  else and needs its own field.
- Not elevated means no value. A failed import keeps the previous facts.

## Cyera

- Official spec: `https://api.cyera.io/docs` (log in to read it). Users come from
  `GET /v1/identities`: 100 per page, 10 calls per minute, highest exposure first.
- Match: `scopeNamespace` is `MicrosoftEntraId`, `scopeId` is the Entra tenant ID, then UPN, then
  mail. Cyera's own `uid` is not the Entra object ID.
- About 280,000 users share the same 5.7-5.9 million very sensitive records, mostly from one
  OneDrive. The count of the user in the middle of the list is subtracted from everyone.
- Reading stops `min_records` (1 million) above that amount, so no rule can match below it.
- Set up: add a credential with Cyera's client ID and
  secret, add a Cyera platform with it, then use Run tasks. The report is
  in the task execution's `details.report`.

## Stored or read live

Stored on the account: what lists filter on, rules read or account matching needs (status, type,
department, job title, created, last password change, AD sync and security ID, and the Cyera
totals). Everything else is read when somebody opens a user and cached in Redis for an hour
(`app/services/live_details.py`, encrypted, with its own time and a Refresh button):

- Entra: manager, company, office, employee ID, licenses, AD domain.
- Cyera: largest stores and how many identities reach each. Takes 10-20 seconds, works for every
  user.

The UI shows one button per source and opens a modal. The backend offers only sources whose
platform is connected, enabled and has a credential (`LiveSource.available`), so nothing in the UI
assumes Entra or Cyera. A new source gets a generic view until it has its own component in
`LiveDetailsModal.vue`.

A sync does not clear this cache. The data came straight from the source, so it is never older
than an hour.

## Remaining

3. **Edit rules in the UI**, reusing `ConditionNode.vue`.

Not planned yet: automatic runs (no scheduler exists), history, showing the import report in the
UI, Okta and AD matching, Defender and CrowdStrike (their APIs are not checked). Last sign-in, MFA
and Microsoft's own user risk need more Graph permissions than the app has.

## Adding a source

1. Register a `Source` with its facts (see `app/integrations/cyera/facts.py`) and import it in
   `sources._ensure_loaded`.
2. Collect everything first, match with `accounts.match`, then call `store.save` and `calculate`.
3. Add rules that use the new facts.
