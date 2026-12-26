# API Modules — contract

The API is **module-per-folder** (SPEC §17). The bootstrap in `src/index.ts`
auto-mounts every module via `src/router.ts`. There is no central route
registry to edit.

## The contract

1. Add exactly one folder: `src/modules/<name>/`.
2. It MUST contain `routes.ts` whose **default export is a Hono router**:

   ```ts
   // src/modules/songs/routes.ts
   import { Hono } from "hono";
   import type { AppEnv } from "../../auth-middleware.js";
   import { requireAuth, getAuth } from "../../auth-middleware.js";
   import { validateBody } from "../../validate.js";
   import { CreateSongRequest } from "@songmoney/contracts";

   const routes = new Hono<AppEnv>();

   routes.post("/", requireAuth, async (c) => {
     const auth = getAuth(c);
     const body = await validateBody(c, CreateSongRequest);
     // ...implement...
     return c.json({ ok: true });
   });

   export default routes;
   ```

3. The router is mounted at `/<name>` (folder `songs` → `/songs`). Define paths
   **relative** to that mount (`/`, `/:id`, `/:id/external-links`).

## Rules

- Use shapes from `@songmoney/contracts` for every request/response. Never
  invent a schema that duplicates or conflicts with a contract (SPEC §22).
- Validate untrusted input with `validate` / `validateBody` / `validateQuery`
  from `src/validate.ts`. Throw `AppError` (from `@songmoney/shared`) for
  failures; the global handler renders the standard error envelope.
- Read the authenticated principal with `getAuth(c)` after `requireAuth`.
  Assert resource ownership explicitly — the service-role DB client bypasses
  RLS (SPEC §14, §16).
- An agent owns ONLY its own module folder. Do not edit `index.ts`,
  `router.ts`, or another agent's module.

## Phase-1 module map (owners add these folders)

| Folder | Endpoints (mounted under) |
|---|---|
| `auth` | `POST /auth/signup`, `POST /auth/signin`, `POST /auth/signout`, `GET /auth/me` |
| `artist` | `POST /artist/profile`, `PATCH /artist/profile`, `GET /artist/profile` |
| `uploads` | `POST /uploads/presign` |
| `songs` | `POST /songs`, `POST /songs/bulk`, `POST /songs/:id/external-links` |
| `processing` | `GET /processing/:jobId`, `GET /processing?batch_id=`, `POST /processing/:jobId/retry` |
| `external-links` | `POST /external-links/validate` |
| `moderation` | `POST /moderation/reports`, `POST /moderation/takedowns` |
