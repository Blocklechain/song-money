# Phase 7 — OPS / LEGAL / iOS-EXPORT scaffold (handoff map)

This note records the skeleton directories + templates stood up by the Phase-7
**OPS/LEGAL/iOS-EXPORT scaffold** pass, who owns filling each, and the
cross-folder integration needs for the lead. It is a handoff map, not product
content — the named build agents fill the bodies in disjoint areas (SPEC §22).

## What was created (skeletons/templates only)

| Area | Paths | Filled by |
|---|---|---|
| Legal | `docs/legal/{README,PRIVACY_POLICY,TERMS_OF_SERVICE,EULA,UGC_GUIDELINES}.md` | Legal/Policy agent (+ counsel, GATED) |
| App Store | `docs/appstore/{README,LISTING,APP_PRIVACY,AGE_RATING,REVIEW_NOTES,SCREENSHOTS,RELEASE_CHECKLIST}.md` | Release agent |
| Env templates | `infrastructure/env/{README,env.production.example,env.staging.example,env.apple.example}` | Ops + Payments agents (values GATED to owner) |
| Provisioning | `infrastructure/PROVISIONING.md` | Ops agent |
| Monitoring | `infrastructure/monitoring/README.md` | Ops agent |
| Backups | `infrastructure/backups/README.md` | Ops agent |
| Load test | `infrastructure/load-test/README.md` | Ops + testing agents |
| iOS export | `apps/game/export_presets.cfg.example`, `apps/game/ios/{README.md,ExportOptions.plist,fastlane/{Appfile,Fastfile,README.md}}` | iOS Release agent (Apple steps GATED) |

Nothing here changes `project.godot`, autoloads, scenes, migrations, contracts,
or any build-agent source. The Godot headless test suite and `npm run build` are
unaffected (verified).

## rootLevelNeeds (outside the scaffold folders — for the lead / other agents)

1. **New migration `0010`** (DB/auth agent): the task permits genuinely-new
   Phase-7 structure only in a new `0010`, wired into `scripts/_lib.sh::apply_schema`
   and `tests/conftest.py` (both currently list through `0009`). This scaffold
   does NOT add it. `infrastructure/PROVISIONING.md` forward-references applying
   `0001..0010`; if `0010` is not created, change that range to `0001..0009`.
2. **StoreKit `.storekit` config + native bridge/verifier** (payments + gameplay
   agents): `apps/game/ios/README.md` and `docs/appstore/RELEASE_CHECKLIST.md` §4
   reference a simulator `.storekit` config and the `StoreProvider`/
   `ReceiptVerifier` seam. Those live in the game/payments folders, not here.
3. **Account-deletion feature reachability** (gameplay + DB/auth): the legal +
   app-store docs assert an in-app account-deletion flow (SPEC §14). The lead
   confirms the real flow exists before submission.
4. **Moderation tables referenced by the legal docs**: `reports`,
   `moderation_actions`, `user_blocks` (migration 0005), `copyright_requests`
   (SPEC §19). The UGC/privacy docs point at these — the moderation agent owns the
   runtime behavior.
5. **Hosted policy URLs + App Store Connect metadata**: GATED on the owner; the
   templates leave `{{PLACEHOLDERS}}` for every owner-provided value.

## Gated (owner / Apple) — cannot be done or faked by any agent
Apple Developer membership; App Store Connect app + IAP products + sandbox tester;
signing certs + provisioning profiles + Team ID; iOS export templates install;
archive/export/TestFlight upload; live Supabase project + R2 bucket + hosting/DNS;
counsel review of the legal documents. Each is labeled in the relevant file.
