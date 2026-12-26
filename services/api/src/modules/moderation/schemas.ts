/**
 * Local request/response schemas for the user-to-user BLOCK feature (SPEC §15 /
 * App Store Guideline 1.2 — players can block abusive users).
 *
 * NOTE (ROOT NEED): `packages/contracts` does not yet define block DTOs. These
 * shapes are defined locally here so this module is self-contained; they should
 * be PROMOTED into `@songmoney/contracts` (e.g. `dto/moderation.ts`) by the
 * contracts owner so the Godot client and websites share one definition
 * (SPEC §17, §22). Listed in rootLevelNeeds — this module intentionally does
 * not modify the shared package.
 */
import { z } from "zod";
import { Uuid, IsoTimestamp } from "@songmoney/contracts";

/** POST /moderation/blocks — block another user. */
export const CreateBlockRequest = z.object({
  blocked_user_id: Uuid,
});
export type CreateBlockRequest = z.infer<typeof CreateBlockRequest>;

/** A single block entry. */
export const BlockEntry = z.object({
  blocked_user_id: Uuid,
  created_at: IsoTimestamp,
});
export type BlockEntry = z.infer<typeof BlockEntry>;

/** POST /moderation/blocks response + GET /moderation/blocks item shape. */
export const BlockResponse = BlockEntry;
export type BlockResponse = z.infer<typeof BlockResponse>;

/** GET /moderation/blocks response. */
export const BlockListResponse = z.object({
  blocks: z.array(BlockEntry),
});
export type BlockListResponse = z.infer<typeof BlockListResponse>;

/** DELETE /moderation/blocks/:userId response. */
export const UnblockResponse = z.object({
  removed: z.boolean(),
});
export type UnblockResponse = z.infer<typeof UnblockResponse>;
