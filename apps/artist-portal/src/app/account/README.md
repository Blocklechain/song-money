# `/account` — Account & privacy (SPEC §14, §15)

Self-contained Account & privacy screen for the one account (player + artist):
Terms/Privacy acceptance (re-prompts after a version bump), privacy consent
toggles, a "download my data" export with its short-lived signed link, and
App-Store-required account DELETION with a grace window + username confirmation
and honest "erased vs retained" copy.

- `gateway.ts` — the ONE place these screens talk to `services/api` account
  endpoints, validating every response against `@songmoney/contracts`. The
  interface is the render-test seam; production is `httpAccountGateway`.
- `useAccountGateway.ts` — binds the gateway to the session's API client.
- `AccountSettings.tsx` — the UI (injected gateway).
- `account.test.tsx` — render/interaction tests against a fake gateway.

**Nav:** a `/account` entry in `src/components/nav.ts` (shared scaffold) is a
lead integration step — see `docs/PHASE7_ACCOUNT.md` rootLevelNeed 6.
