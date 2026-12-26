/**
 * External-link validation endpoint (SPEC §13) — STRICT API-FREE. The artist
 * portal calls this as the artist pastes a public Spotify/SoundCloud link. Pure
 * URL/allowlist validation: no OAuth, no API keys, no audio import. The
 * response is exactly `ValidateExternalLinkResponse` from the contracts.
 *
 * OPTIONAL keyless oEmbed enrichment (title/art/author) is implemented in
 * ./oembed.ts and applied at persistence time (external-links repo, gated by
 * EXTERNAL_LINK_OEMBED); it is never required and never affects validity. It is
 * not surfaced through this endpoint because the shared `ExternalLinkValidation`
 * contract has no metadata field (promoting one is a contracts change — see the
 * task rootLevelNeeds).
 *
 *   POST /external-links/validate
 */
import { Hono } from "hono";
import {
  ValidateExternalLinkRequest,
  type ValidateExternalLinkResponse,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { validateExternalLink } from "./validator.js";

const routes = new Hono<AppEnv>();

/** POST /external-links/validate */
routes.post("/validate", requireAuth, async (c) => {
  const body = await validateBody(c, ValidateExternalLinkRequest);
  const result = validateExternalLink(body.url, body.provider);
  const payload: ValidateExternalLinkResponse = { result };
  return c.json(payload);
});

export default routes;
