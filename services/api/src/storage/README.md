# `services/api/src/storage` — object storage client

Cloudflare R2 (S3 API) client for the API (SPEC §17). The API is the only
issuer of presigned URLs; clients PUT/GET bytes directly to storage so the API
never proxies large uploads/downloads.

## What it stores

| Kind | Access | Notes |
|---|---|---|
| `master` | **private** | artist's uploaded master — never public (SPEC §13) |
| `artwork` | private / CDN | cover art |
| `transcoded_audio` | private / CDN | gameplay audio (pipeline, Phase 1 worker) |
| `preview` | private / CDN | short preview clip |
| `chart` | private / CDN | generated chart JSON |

`publicUrl(key)` returns a CDN URL only when `R2_PUBLIC_BASE_URL` is set;
otherwise callers fall back to a short-lived `presignGet`. Masters are always
served via presigned GET, never a public URL.

## Two adapters (SPEC §24 — never a silent mock)

`getStorage()` resolves the adapter from the environment:

- **`r2`** (production): all of `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`,
  `R2_SECRET_ACCESS_KEY`, `R2_ENDPOINT` are present. Presigning is done by a
  self-contained AWS SigV4 implementation (`sigv4.ts`, `node:crypto` only — no
  AWS SDK dependency). Path-style addressing, region `auto`, service `s3`.
- **`dev`** (local): when those credentials are absent. Objects live on the
  local filesystem under `DEV_STORAGE_DIR/<bucket>`; presigned URLs point back
  at the API's dev object route (`PUT|GET /uploads/_dev/objects/:key`) and are
  signed with an HMAC + expiry so tampered/expired links are rejected. The
  adapter logs `adapter=dev` at init so it is never mistaken for production.

Both implement the same `StorageClient` interface (`types.ts`), so module code
is adapter-agnostic.

## Interface

```ts
const storage = getStorage();
await storage.presignPut({ key, contentType });  // → { url, method:"PUT", headers, expiresAt }
await storage.presignGet({ key });               // → { url, expiresAt }
await storage.stat(key);                          // HEAD → { exists, sizeBytes, contentType }
await storage.putObject(key, body, contentType);  // server-side write (charts)
await storage.getObject(key);                     // server-side read
storage.publicUrl(key);                           // CDN url or null
```

Keys are built by `keys.ts` (`buildUploadKey`, `buildChartKey`) — opaque,
unguessable, grouped by artist/kind; hostile file names can never inject path
segments.
