# app/(auth)/ — Authentication routes

**Owner: `auth/upload` build agent.**

Unauthenticated routes rendered outside the app shell (centered card via
`layout.tsx`). Build the real screens here:

- `sign-in/` — username **or** email + password, plus passkey sign-in
  (SPEC §14). A placeholder exists.
- `sign-up/` — account creation (unique username, password policy from
  `@songmoney/contracts` `Username`/`Password`).
- `recover/`, `verify-email/` — password recovery + email-verification resend.

Wire everything to the scaffold's session layer — **do not re-implement auth
state or fetch `/auth/*` by hand**:

```ts
import { useSession } from "@/lib/session";
const { signIn, signUp, establish } = useSession();
// signIn({ identifier, password }) / signUp({ username, email, password })
// For passkeys: call api.request(...) for the ceremony, then establish(authResponse).
```

Add any **new** public (unauthenticated) route prefix to `PUBLIC_PATH_PREFIXES`
in `src/lib/session.tsx` so the route guard lets it through. After sign-in,
honor the `?next=` param the guard appends.
