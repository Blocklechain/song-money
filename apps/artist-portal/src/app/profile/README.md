# app/profile/ — Artist profile & account

**Owner: `auth/upload` build agent.**

The artist's public profile and account settings (SPEC §14): display
name/bio/links, registered passkeys (list/add/remove via `/auth/passkeys/*`),
email verification status, and **account deletion** (`DELETE /auth/me`, which
requires echoing the username to confirm). One account is both player and
artist — there is no separate artist account system.

Use `useSession()` (for the current `AuthUser` and `signOut`) and `useApi()` for
the passkey/account endpoints. Reuse `@/components/ui` primitives.
