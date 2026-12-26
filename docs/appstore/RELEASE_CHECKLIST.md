# Release Checklist — song.money Rhythm (App Store / TestFlight)

The single **go-live gate** for SPEC §21.7 acceptance: *"production-ready
TestFlight build with functioning backend and documented release procedures."*
Work top to bottom. Each box is owned by a named agent or is **GATED** on the
owner's Apple / infrastructure accounts (an agent cannot perform or fake a gated
step — no faked signed build, upload, or purchase; SPEC §22/§24/§27).

**Provisioning steps referenced below live in**
[`../../infrastructure/PROVISIONING.md`](../../infrastructure/PROVISIONING.md).
**Nothing here is pre-checked.**

> **Local dev is unaffected by this checklist.** The whole backend runs with **no
> production credential** via `scripts/dev-up.sh` (see
> [`../LOCAL_DEV.md`](../LOCAL_DEV.md)); external services use clearly-labelled
> dev adapters (local-fs/MinIO R2, the dev auth shim, the dev StoreKit seam).
> This checklist gates **production + App Store release only** (SPEC §24/§27).

---

## 1. Product completeness (Phases 1–6)
- [ ] All phase acceptance criteria met (SPEC §21) — lead confirms.
- [ ] Upload → three valid versioned charts + stored assets (§21.1).
- [ ] Gameplay plays start-to-finish on all three difficulties with sync (§21.2).
- [ ] Unlock/economy + Apple IAP entitlement path works (§21.3).
- [ ] Valid scores appear in game and on the public website (§21.4).
- [ ] Server-authoritative scoring / economy / moderation verified (SPEC §10, §16)
      — clients only reflect; the server is the sole authority.

## 2. Moderation, reporting, account deletion (SPEC §14, §15, §18)
- [ ] Reporting live end-to-end (`reports` table, migration 0005) — reachable in-app.
- [ ] Blocking live (`user_blocks`, 0005).
- [ ] Admin moderation actions + takedown live (`moderation_actions`, 0005).
- [ ] Copyright takedown request path live (`copyright_requests`, SPEC §19 / 0010).
- [ ] **Account deletion reachable in-app and honored server-side** (SPEC §14 /
      migration 0010) — data removal/retention documented in the Privacy Policy.
- [ ] UGC safety controls demonstrable to App Review (filter, report, block,
      takedown, published contact) — Apple Guideline 1.2.

## 3. Legal & policy (docs/legal/) — Legal agent
- [ ] Privacy Policy, Terms of Service, EULA, UGC Guidelines drafted.
- [ ] **GATED:** owner obtains qualified counsel review.
- [ ] **GATED:** policy URLs hosted + reachable; **linked in-app** and in the listing.
- [ ] Docs reflect the hard rules: Apple IAP only / no crypto / no Spotify-
      SoundCloud credentials / server is sole authority.

## 4. App Store metadata (docs/appstore/) — Release agent
- [ ] `LISTING.md` complete; Support / Marketing / Privacy URLs reachable (GATED).
- [ ] `APP_PRIVACY.md` **matches** `docs/legal/PRIVACY_POLICY.md` (App Privacy
      nutrition label is accurate — data types, linkage, tracking = none).
- [ ] `AGE_RATING.md` questionnaire recorded (UGC implications noted).
- [ ] `REVIEW_NOTES.md` complete; **GATED:** demo account seeded for App Review.
- [ ] `SCREENSHOTS.md` assets captured at required device sizes (GATED on sizes).

## 5. Infrastructure & ops (infrastructure/ — PROVISIONING.md)
- [ ] **GATED:** production Supabase project created; keys + `DATABASE_URL`
      captured (never committed) — PROVISIONING §1.
- [ ] Migrations **`0001,0002,0003,0005,0006,0007,0008,0009,0010`** applied in
      order to production (`0004` is verify-only) — PROVISIONING §1.
- [ ] DB invariants verified against production (`scripts/verify-db.sh` →
      "passed") — PROVISIONING §1.
- [ ] **GATED:** production Cloudflare R2 private bucket + scoped keys + CORS —
      PROVISIONING §2.
- [ ] API deployed; `/health` green; `AUTH_BACKEND=supabase` (not the dev adapter)
      — PROVISIONING §3.
- [ ] chart-worker deployed (persistent, `ffmpeg`+`ffprobe` on PATH) — PROVISIONING §3.
- [ ] All env set from `infrastructure/env/env.production.example`; **no secret in
      git** — PROVISIONING §3.
- [ ] **GATED:** hosting + DNS/TLS for `api.` / `portal.` / `leaderboards.`;
      CORS + WebAuthn origins match — PROVISIONING §4–§5.
- [ ] Monitoring configured on **real** signals — `infrastructure/monitoring/`
      (PROVISIONING §6).
- [ ] Backups scheduled **and a restore drill performed + recorded here** —
      `infrastructure/backups/` (PROVISIONING §6).
      - Restore drill result: `__DATE__ / __OPERATOR__ / __OUTCOME__`
- [ ] Load test run on **staging** + results recorded here —
      `infrastructure/load-test/` (PROVISIONING §6).
      - Load test result: `__DATE__ / __SCENARIO__ / __HEADLINE_NUMBERS__ / PASS|FAIL`

## 6. Payments / IAP (SPEC §10)
- [ ] IAP products defined in config (`infrastructure/env/env.apple.example`):
      `IAP_PRODUCT_UPLOAD_TOKEN_1` ($1 → 1 upload token),
      `IAP_PRODUCT_UNLOCK_TOKENS_10` ($1 → 10 unlock tokens),
      `IAP_PRODUCT_SUPER_UPLOAD` ($19.99 one-time).
- [ ] Server-side receipt verification + dedupe + append-only ledger
      (`purchase_transactions` / `purchase_entitlements`); server never trusts a
      client purchase flag.
- [ ] **GATED:** the three IAP products created in App Store Connect (ids match).
- [ ] **GATED:** App Store Server API key (`.p8` + issuer/key id) + Notifications
      V2 URL configured — PROVISIONING §7.
- [ ] **GATED:** StoreKit sandbox tester created; a sandbox purchase exercised
      end-to-end against the server verifier.
- [ ] Local `.storekit` config present for simulator testing — see
      `apps/game/ios/README.md` (owned by the payments/iOS agent; see
      rootLevelNeed below if absent).

## 7. iOS build & signing (apps/game/ios/)
- [ ] Godot project exports headless-clean (`godot --headless --path apps/game
      --script res://tests/run_tests.gd` → exit 0); `export_presets.cfg` iOS
      preset filled from the `.example`.
- [ ] **GATED:** Godot 4.7.2 iOS export templates installed on the build machine.
- [ ] **GATED:** Apple Distribution certificate + provisioning profile for
      `money.song.rhythm` installed; Team ID in `export_presets.cfg` +
      `ExportOptions.plist`.
- [ ] **GATED:** archive built and validated (`xcodebuild archive` /
      `-exportArchive`) — PROVISIONING §7.
- [ ] **GATED:** **TestFlight upload** (SPEC §21.7) — owner's Apple step; fastlane
      lanes error until credentials exist and never fake an upload.

## 8. Final sign-off (SPEC §22)
- [ ] Lead final acceptance recorded: `__DATE__ / __COMMIT__ / __NAME__`.

---

### Global hard rules (must hold at every box above)
- **Apple IAP is the only monetization path** — no crypto/blockchain, no external
  payment processor (SPEC §10).
- **No Spotify/SoundCloud credentials anywhere** — pasted public links + keyless
  oEmbed only; never a required credential, including in the production env
  templates (SPEC §13).
- **The server is the sole authority** for balances, tokens, scores, progression,
  campaign state, analytics, leaderboards, and moderation decisions (SPEC §10/§16).
- **No secrets in git** — templates carry placeholders only; real values live in
  the host secret store (SPEC §25).
