# `entitlements` module (SPEC §10)

Durable entitlements + the artist **publish** token-consumption path, mounted at
`/entitlements`.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/entitlements` | bearer | The caller's super-upload entitlements (`SuperUploadEntitlement[]`) |
| GET | `/entitlements/publish-eligibility/:songId` | bearer (artist) | Can this artist publish; does it cost a token? (`PublishEligibility`) |
| POST | `/entitlements/publish` | bearer (artist) | Consume a token and publish a ready song (`PublishRequest` → `PublishResult`) |

## Publish policy (SPEC §10) — documented & overridable

An upload token is consumed **exactly once per song**, when it first reaches
`published`. This is the deferred debit the create-time **reservation**
anticipated (`songs/reservations.ts` writes no ledger row; the debit lands here).
A song that fails processing never reaches publish, so a token is **never**
permanently consumed for failed processing (SPEC §10).

The **super-upload** entitlement unlocks the BULK-publish WORKFLOW (SPEC §10); it
does **not** waive the per-song upload-token cost, so "1 token per published
song" holds in both the single and bulk paths. See `docs/ECONOMY.md` — if the
lead changes this, it is a one-line change in `publish.ts::decidePublishEligibility`
and the consume step; the `consume_via` contract already allows it.

Exactly-once: the debit idempotency key is `publish_consume:<song>`; the status
flip is a no-op when already published. Pure rules in `publish.ts`
(unit-tested); DB in `service.ts`.

### rootLevelNeed

- Single-statement atomicity (debit + status flip) wants a `SECURITY DEFINER`
  RPC `publish_song(song)` in a new migration.
- The processing pipeline's publish step (`chart-worker` / `processing` module)
  should call `entitlements/service.ts::publishSong` instead of flipping
  `songs.status` directly, so the token debit is never skipped.
