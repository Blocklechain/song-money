# docs/legal/ — Legal & Policy documents (Phase 7 skeleton)

**Status: SKELETON / PLACEHOLDERS.** This directory was stood up by the Phase-7
OPS/LEGAL scaffold pass. The files here are empty-of-content placeholders with a
fixed outline. The Phase-7 **Legal / Policy build agent** fills the body of each;
the repo lead integrates and the **owner obtains counsel review** before any of
these are published or linked from the App Store listing or the apps.

> These are drafting scaffolds, **not legal advice**. Final text and its legal
> sufficiency are the owner's responsibility with qualified counsel. SPEC §15
> is explicit: "A rights-attestation checkbox alone does not establish ownership
> or satisfy all legal requirements."

## Files & ownership

| File | Owner (fills content) | Backing spec |
|---|---|---|
| `PRIVACY_POLICY.md` | Legal/Policy agent + database/auth agent (data inventory) | SPEC §12 (analytics/privacy), §14 (accounts/deletion), §20 |
| `TERMS_OF_SERVICE.md` | Legal/Policy agent | SPEC §10 (IAP/no cash payout), §15, §16 |
| `EULA.md` | Legal/Policy agent | Apple Standard EULA baseline + §10 |
| `UGC_GUIDELINES.md` | Legal/Policy agent + moderation agent | SPEC §15 (UGC/moderation/copyright) |

## Hard constraints these documents MUST reflect (do not contradict)

- **No cryptocurrency / blockchain.** Monetization is Apple IAP only (SPEC §10).
- **No Spotify/SoundCloud API, OAuth or credentials.** External links are
  user-pasted public links + keyless oEmbed only; playable audio is always the
  artist's own uploaded master (SPEC §13).
- **Server is the sole authority** for balances, tokens, scores, entitlements,
  moderation decisions (SPEC §10, §16).
- UGC requires rights attestation, reporting, admin review, takedown, suspension,
  blocking (SPEC §15). Reference the live data: `reports`, `moderation_actions`,
  `user_blocks` (migration 0005), `copyright_requests` (SPEC §19).
- Account deletion is a first-class, documented flow (SPEC §14).

## Gated (owner) steps

- [ ] **GATED:** Owner obtains qualified legal counsel review of all four
      documents before publication.
- [ ] **GATED:** Owner provides the legal entity name, jurisdiction/governing
      law, contact + copyright-agent (DMCA) address, and hosting URLs — these
      are placeholders (`{{LEGAL_ENTITY}}`, `{{GOVERNING_LAW}}`, …) until filled.
- [ ] **GATED:** Public hosting of the policy URLs (App Store Connect requires a
      reachable Privacy Policy URL; see `docs/appstore/LISTING.md`).
