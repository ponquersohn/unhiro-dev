# Imported account relations (secondary / controlled accounts)

Status: planned, not started (2026-12-15).

## Goal

Record relations between people and accounts that no platform reports, for example:
Jane Doe (`jane.doe@example.com`) controls the secondary account
`jdoe@example.com`.

This is **not** identity merging. `HAS_IDENTITY` means "this account is this person's
login" (including B2B guests, linked by home object ID). A controlled account keeps its
own persona and its own risk, and gains an explicit link to the person who controls it.

## Proposed model

`(:Persona {kind:'person'})-[:CONTROLS_ACCOUNT]->(:Identity)` with properties:
`relation` (`secondary`, `admin`, `service`, `shared`), `source` (`manual`, `import:<name>`),
`status` (`suggested`, `confirmed`, `rejected`), `evidence`, `created_by`, `updated_at`.

- Separate from the derived `CONTROLS` layer in
  [graph-explorer-and-attack-paths.md](graph-explorer-and-attack-paths.md), which may
  later read confirmed links as one of its inputs.
- Postgres holds the source of truth, keyed by platform + object ID. Neo4j edges are
  rebuilt from it, so a poll that deletes and recreates a node does not lose the relation.

## Phases

1. **Manual and CSV import.** Columns: person (email or object ID), account (UPN or
   object ID), relation. Preview before applying; report unmatched and ambiguous rows.
2. **Show it.** "Controls" section on the persona page, "Controlled by" on the account,
   and an edge in Graph Explorer.
3. **Suggestions.** Propose candidates for a person to confirm; never link automatically.
4. **Risk.** Show controlled-account risk on the person as a separate figure. Only
   confirmed links count.

## Evidence for suggestions: `employeeId`

James's two PEP accounts share an `employeeId` (not collected today). Measured on PEP,
2026-12-15: 9,608 IDs are shared by 25,745 accounts. For 1,589 of those IDs the display
names have no word in common, and one ID covers 793 accounts. So it is useful evidence,
but not safe as an automatic key.

## Open questions

- Which system is the source for imports (HR, CMDB, privileged-access tool)?
- Can an account have several controllers (shared accounts)? The model allows it.
- Should controlled-account risk change the person's own score, or only be shown beside it?
