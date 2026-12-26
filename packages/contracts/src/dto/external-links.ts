/**
 * External-link endpoint DTOs (SPEC §13). Setting a song's public discovery
 * links, and a standalone validation endpoint the portal calls as the artist
 * types. API-free: validation is pure URL/allowlist work plus optional
 * unauthenticated oEmbed — never OAuth or API keys.
 */
import { z } from "zod";
import { Uuid } from "../common.js";
import {
  ExternalLink,
  ExternalLinkInput,
  ExternalLinkProvider,
  ExternalLinkValidation,
} from "../external-links.js";

/** POST /songs/:songId/external-links */
export const SetExternalLinksRequest = z.object({
  links: z.array(ExternalLinkInput).max(10),
});
export type SetExternalLinksRequest = z.infer<typeof SetExternalLinksRequest>;

/** POST /songs/:songId/external-links response. */
export const ExternalLinksResponse = z.object({
  song_id: Uuid,
  links: z.array(ExternalLink),
  /** Links that failed validation and were rejected. */
  rejected: z.array(ExternalLinkValidation),
});
export type ExternalLinksResponse = z.infer<typeof ExternalLinksResponse>;

/** POST /external-links/validate */
export const ValidateExternalLinkRequest = z.object({
  provider: ExternalLinkProvider.optional(),
  url: z.string().min(1).max(2048),
});
export type ValidateExternalLinkRequest = z.infer<typeof ValidateExternalLinkRequest>;

/** POST /external-links/validate response. */
export const ValidateExternalLinkResponse = z.object({
  result: ExternalLinkValidation,
});
export type ValidateExternalLinkResponse = z.infer<typeof ValidateExternalLinkResponse>;
