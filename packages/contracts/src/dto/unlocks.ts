/**
 * Song unlock contracts (SPEC §10). A player spends ONE unlock token to unlock a
 * song permanently; the unlock is idempotent per (user, song) — replays never
 * cost another token. Spend draws from the free bucket first, then purchased.
 */
import { z } from "zod";
import { IsoTimestamp, Uuid } from "../common.js";
import { UnlockSource } from "../entitlements.js";
import { WalletBalance } from "./wallet.js";

/**
 * POST /unlocks — unlock a published song for the authenticated caller. The
 * server derives a deterministic idempotency key (`unlock_consume:<user>:<song>`);
 * a client-supplied `idempotency_key` is accepted for client-side retry safety
 * but never trusted over the server's own key.
 */
export const UnlockRequest = z.object({
  song_id: Uuid,
  idempotency_key: z.string().min(1).max(128).optional(),
});
export type UnlockRequest = z.infer<typeof UnlockRequest>;

/**
 * POST /unlocks response. `already_unlocked` is true when the song was already
 * unlocked (no token spent — idempotent replay). `unlock_balance` is the
 * caller's unlock-token balance AFTER the operation (authoritative).
 */
export const UnlockResponse = z.object({
  song_id: Uuid,
  unlocked: z.literal(true),
  source: UnlockSource,
  already_unlocked: z.boolean(),
  unlock_balance: WalletBalance,
  created_at: IsoTimestamp,
});
export type UnlockResponse = z.infer<typeof UnlockResponse>;
