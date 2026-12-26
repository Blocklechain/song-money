/**
 * Entitlement + artist-publish contracts (SPEC §10). Covers the durable
 * super-upload entitlement and the token-consumption check that gates an
 * artist publishing a song.
 *
 * PUBLISH POLICY (documented, overridable — see docs/ECONOMY.md):
 *   An upload token is consumed EXACTLY ONCE per song, when it first reaches
 *   `published`. The super-upload entitlement unlocks the BULK-publish WORKFLOW
 *   (SPEC §10); it does NOT waive the per-song upload-token cost, so "1 token
 *   per published song" holds in both the single and bulk paths. `consume_via`
 *   therefore reports `upload_token` on a real publish and `none` only for an
 *   idempotent replay of an already-published song.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "../common.js";
import { SongStatus } from "./songs.js";
import { WalletBalance } from "./wallet.js";

/** A durable super-upload entitlement row (mirrors `purchase_entitlements`). */
export const SuperUploadEntitlement = z.object({
  user_id: Uuid,
  entitlement: z.literal("super_upload"),
  active: z.boolean(),
  purchase_id: Uuid.nullable().default(null),
  created_at: IsoTimestamp,
});
export type SuperUploadEntitlement = z.infer<typeof SuperUploadEntitlement>;

/** How a publish settled the upload-token cost. */
export const PublishConsumeVia = z.enum(["upload_token", "none"]);
export type PublishConsumeVia = z.infer<typeof PublishConsumeVia>;

/**
 * GET /entitlements/publish-eligibility/:songId — can this artist publish this
 * song right now, and will it cost a token? `requires_token` is false only when
 * the song is already published (idempotent) — see the publish policy above.
 */
export const PublishEligibility = z.object({
  song_id: Uuid,
  can_publish: z.boolean(),
  requires_token: z.boolean(),
  has_super_upload: z.boolean(),
  upload_balance: WalletBalance,
  consume_via: PublishConsumeVia,
  reason: z.string().nullable().default(null),
});
export type PublishEligibility = z.infer<typeof PublishEligibility>;

/** POST /entitlements/publish — finalize publication of a ready song. */
export const PublishRequest = z.object({
  song_id: Uuid,
});
export type PublishRequest = z.infer<typeof PublishRequest>;

/**
 * Result of publishing a song. `token_consumed` reflects whether a
 * `publish_consume` ledger debit landed on this call; `upload_balance` is the
 * authoritative balance afterwards.
 */
export const PublishResult = z.object({
  song_id: Uuid,
  status: SongStatus,
  published_at: IsoTimestamp,
  token_consumed: z.boolean(),
  consume_via: PublishConsumeVia,
  upload_balance: WalletBalance,
});
export type PublishResult = z.infer<typeof PublishResult>;
