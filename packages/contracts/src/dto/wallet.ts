/**
 * Token wallet contracts (SPEC §10). The wallet is the player/artist view of
 * their SERVER-AUTHORITATIVE balances: free promotional credits and purchased
 * credits are reported SEPARATELY per token kind, plus the durable entitlements
 * the account holds (e.g. super-upload). Never derived from a client value.
 */
import { z } from "zod";
import { IsoTimestamp } from "../common.js";
import { TokenKind } from "../tokens.js";
import { EntitlementKind } from "../entitlements.js";

/**
 * One token kind's balance, free vs purchased kept separate (SPEC §10). `total`
 * is `free_balance + purchased_balance` — spend draws from free first (so the
 * refundable/revocable purchased bucket is preserved as long as possible).
 */
export const WalletBalance = z.object({
  kind: TokenKind,
  free_balance: z.number().int().min(0),
  purchased_balance: z.number().int().min(0),
  total: z.number().int().min(0),
});
export type WalletBalance = z.infer<typeof WalletBalance>;

/** A durable entitlement the account holds. */
export const WalletEntitlement = z.object({
  entitlement: EntitlementKind,
  active: z.boolean(),
  granted_at: IsoTimestamp.nullable().default(null),
});
export type WalletEntitlement = z.infer<typeof WalletEntitlement>;

/**
 * GET /wallet — the caller's full economy state. Both token kinds are always
 * present (zeroed when no account row exists yet).
 */
export const WalletResponse = z.object({
  upload: WalletBalance,
  unlock: WalletBalance,
  entitlements: z.array(WalletEntitlement),
  updated_at: IsoTimestamp,
});
export type WalletResponse = z.infer<typeof WalletResponse>;
