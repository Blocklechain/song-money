/**
 * Economy domain enums shared across the Phase-3 catalog/economy contracts
 * (SPEC §10). These sit alongside `tokens.ts` (TokenKind/TokenSource/TokenReason)
 * and are the single source of truth for entitlement kinds, purchase status, the
 * IAP platform/environment, and how a song unlock was obtained.
 *
 * Additive: importing these never changes the existing `tokens.ts` shapes.
 */
import { z } from "zod";

/**
 * Durable, non-consumable entitlements granted by a one-time purchase (SPEC §10).
 * Currently only the $19.99 super-upload bulk-publish capability. Mirrors the
 * `purchase_entitlements.entitlement` / `token_products.entitlement` CHECK.
 */
export const EntitlementKind = z.enum(["super_upload"]);
export type EntitlementKind = z.infer<typeof EntitlementKind>;

/**
 * Lifecycle of an Apple IAP purchase row (SPEC §10). Mirrors the
 * `purchase_transactions.status` CHECK exactly.
 *  - `pending`  — recorded, not yet verified.
 *  - `verified` — Apple verification succeeded; any token/entitlement granted.
 *  - `refunded` — Apple reported a refund; grants are reversed.
 *  - `revoked`  — entitlement revoked (family sharing, chargeback, admin).
 */
export const PurchaseStatus = z.enum(["pending", "verified", "refunded", "revoked"]);
export type PurchaseStatus = z.infer<typeof PurchaseStatus>;

/** Payment platform. Apple IAP only in Phase 3 (SPEC §10 — no crypto, no workarounds). */
export const IapPlatform = z.enum(["apple"]);
export type IapPlatform = z.infer<typeof IapPlatform>;

/** StoreKit environment a receipt was produced in. */
export const IapEnvironment = z.enum(["production", "sandbox"]);
export type IapEnvironment = z.infer<typeof IapEnvironment>;

/**
 * How a player obtained a permanent song unlock (SPEC §10). Mirrors the
 * `player_song_unlocks.source` CHECK.
 *  - `token`         — spent one unlock token (the common path).
 *  - `free_campaign` — an active free-unlock campaign window (SPEC §8/§11).
 *  - `grant`         — an administrative / promotional grant.
 */
export const UnlockSource = z.enum(["token", "free_campaign", "grant"]);
export type UnlockSource = z.infer<typeof UnlockSource>;
