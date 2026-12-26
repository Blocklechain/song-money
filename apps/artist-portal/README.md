# apps/artist-portal — Artist Portal (Next.js)

The artists-only promotion console (SPEC §2B / §11 / §12 / §15, Phase 6):
uploads + auto-charting status, song management, campaign creation/scheduling,
analytics, profile/account, and rights/moderation surfaces. A professional
promotion tool — **not** gameplay and **not** the public leaderboards.

Built on Next.js 15 (App Router), matching `apps/leaderboards`' versions and
tooling. Consumes `services/api` over REST using the shared DTOs from
`@songmoney/contracts` (the single source of truth — client and server never
drift). The **server is the sole authority** for everything (SPEC §16); this
app only reflects server state and never fabricates auth, analytics or campaign
status.

## This is the shared scaffold

The Phase-6 scaffold (owned by the scaffold agent) stands up the app skeleton.
Three build agents fill in **disjoint** route folders — they must not edit the
shared scaffold files below.

### Shared scaffold (do not edit — owned by the scaffold agent)
- `src/app/layout.tsx`, `src/app/globals.css` — root layout + design tokens
  (light/dark via `data-theme`, set pre-paint by `ThemeScript`).
- `src/components/Providers.tsx` — theme → loading bar → toasts → session →
  route gate.
- `src/components/AppChrome.tsx` — route guard + chrome selector.
- `src/components/AppShell.tsx` — top bar + sidebar + content well.
- `src/components/DashboardHome.tsx`, `src/components/nav.ts` — dashboard shell
  and the section map (single source of truth for nav + dashboard).
- `src/components/Placeholder.tsx`, `src/components/ThemeToggle.tsx`.
- `src/components/ui/*` — shared primitives: `Button`, `Card`, `Field`/`Input`/
  `Textarea`/`Select`, `DataTable`, `ToastProvider`/`useToast`,
  `LoadingBarProvider`/`useLoadingBar`. Import from `@/components/ui`.
- `src/lib/config.ts` — env-driven config (`NEXT_PUBLIC_*`).
- `src/lib/api.ts` — typed `ApiClient` + `ApiError`/`NetworkError`. Parses every
  response through a `@songmoney/contracts` schema.
- `src/lib/session.tsx` — `SessionProvider`, `useSession()`, `useApi()`, and the
  guard's `PUBLIC_PATH_PREFIXES`/`isPublicPath`.
- `src/lib/theme.tsx` — `ThemeProvider`, `ThemeScript`, `useTheme()`.

### Build-agent route folders (disjoint — each has a README naming its owner)
| Folder | Owner |
|---|---|
| `src/app/(auth)/` | `auth/upload` |
| `src/app/upload/` | `auth/upload` |
| `src/app/profile/` | `auth/upload` |
| `src/app/songs/` | `campaigns` |
| `src/app/campaigns/` | `campaigns` |
| `src/app/analytics/` | `analytics` |

Each folder currently holds a clearly-labelled **placeholder** page (never a
silent mock, SPEC §24) that the owning agent replaces.

## Using the scaffold (build agents)

```tsx
"use client";
import { useApi, useSession } from "@/lib/session";
import { useToast, useLoadingBar, Card, CardBody, Button, DataTable } from "@/components/ui";
import { SomeResponse } from "@songmoney/contracts";

function Screen() {
  const api = useApi();            // bearer-bound to the signed-in session
  const toast = useToast();
  const { track } = useLoadingBar();
  async function load() {
    const data = await track(api.request("/some/endpoint", { schema: SomeResponse }));
    // render `data`…
  }
  // …
}
```

- Auth: `useSession().signIn(...)`, `signUp(...)`, `establish(authResponse)`,
  `signOut()`. The guard redirects unauthenticated users to `/sign-in?next=…`.
- Never hand-roll `fetch` or re-type a response — use `api.request({ schema })`
  with the contract DTO.

## Local dev

```bash
# from repo root
npm install
npm run build --workspace apps/artist-portal   # next build
npm run test  --workspace apps/artist-portal    # vitest smoke test
npm run dev   --workspace apps/artist-portal     # http://localhost:3001
```

Config via `.env` (see `.env.example`): `NEXT_PUBLIC_API_BASE_URL` points at
`services/api` (default `http://localhost:8787`). Sign-in needs that API
running; the portal ships **no** bundled fake auth.

## rootLevelNeeds (for the lead's integration pass)

See the returned Phase-6 report. In short: the passkey ceremony DTOs currently
live in the API module (`services/api/src/modules/auth/dto.ts`) rather than in
`@songmoney/contracts`; when they are promoted to contracts, the auth build
agent should import them for the passkey UI instead of typing the ceremony
payloads locally. No API change is required for this scaffold.
