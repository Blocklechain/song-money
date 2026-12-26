/**
 * Unlock a published song for a player (SPEC §10). An unlock is PERMANENT and
 * costs exactly ONE unlock token — once. Replays never re-charge.
 *
 * Exactly-once is enforced by two DB guarantees, so this works even under
 * concurrent requests and process crashes:
 *   - `token_transactions.idempotency_key` UNIQUE → the debit applies at most
 *     once (deterministic key `unlock_consume:<user>:<song>`).
 *   - `player_song_unlocks (user_id, song_id)` UNIQUE → the unlock row exists at
 *     most once.
 * The debit is written BEFORE the unlock row; a retry after a partial failure
 * skips the already-applied debit and completes the unlock. The balance CHECK
 * (>= 0) on `token_accounts` aborts the debit if the bucket is empty.
 *
 * NOTE (rootLevelNeed): for strict single-statement atomicity the production
 * path should call a `SECURITY DEFINER` Postgres RPC `unlock_song(user, song)`.
 * Until that migration lands this ordered, idempotent sequence is correct.
 */
import { AppError } from "@songmoney/shared";
import type { AnalyticsEventInput, UnlockResponse } from "@songmoney/contracts";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { readWalletBalance } from "../wallet/service.js";
import { emitAnalyticsEvent } from "../analytics/emit.js";
import { resolveFreeUnlock, type FreeUnlockDecision } from "../campaigns/free-unlock.js";
import { applyUnlockDebit, canSpendUnlock, chooseSpendSource, unlockIdempotencyKey } from "./spend.js";

/**
 * Cross-module seams injected into `unlockSong` (defaults are the real wired
 * implementations; tests supply fakes so no campaign/analytics DB is needed):
 *   - `resolveFree`  the server-clock free-unlock resolver (campaigns module).
 *   - `emit`         the fire-and-forget analytics producer (SPEC §12, PHASE6 §1).
 */
export interface UnlockDeps {
  resolveFree?: (songId: string, now?: Date) => Promise<FreeUnlockDecision>;
  emit?: (input: AnalyticsEventInput, actingUserId: string | null) => Promise<boolean>;
  now?: Date;
}

/** Postgres unique-violation SQLSTATE. */
function isUniqueViolation(error: { code?: string } | null): boolean {
  return error?.code === "23505";
}

/**
 * Postgres check-violation SQLSTATE. On the unlock debit this means the
 * `token_accounts` `>= 0` CHECK (enforced inside `token_tx_apply()`) aborted the
 * insert because the bucket is empty — i.e. the caller cannot afford the spend.
 * This can only happen when a concurrent spend drained the bucket between our
 * balance read and this debit (the non-racing path is already rejected above by
 * `canSpendUnlock`). It is a clean "insufficient", never an internal fault, and
 * the aborted insert guarantees the balance never goes negative.
 */
function isCheckViolation(error: { code?: string } | null): boolean {
  return error?.code === "23514";
}

/**
 * Assert a song exists and is published (players only unlock published songs).
 * Returns the owning `artist_id` (nullable) for the analytics `unlock` event.
 */
async function requirePublishedSong(songId: string): Promise<{ artist_id: string | null }> {
  const { data, error } = await db().from("songs").select("id, status, artist_id").eq("id", songId).maybeSingle();
  if (error) throw AppError.internal(`song read failed: ${error.message}`);
  if (!data) throw AppError.notFound("Song not found");
  if ((data as { status: string }).status !== "published") {
    throw new AppError("unprocessable", "Song is not available to unlock");
  }
  return { artist_id: (data as { artist_id?: string | null }).artist_id ?? null };
}

/**
 * Server-clock free-unlock resolution, isolated so a campaign-subsystem hiccup
 * can never fail (or wrongly bypass the charge on) a paid unlock: on any error we
 * log and treat the song as NOT free-unlockable, falling through to the token
 * path (fail-safe toward the authoritative economy). Grants are only ever made
 * when the covering campaign is EFFECTIVELY active and its free-unlock window is
 * open at the server clock (the pure derivation in campaigns/free-unlock.ts).
 */
async function resolveFreeSafe(
  resolveFree: NonNullable<UnlockDeps["resolveFree"]>,
  songId: string,
  now: Date,
): Promise<FreeUnlockDecision> {
  try {
    return await resolveFree(songId, now);
  } catch (err) {
    logger().warn("unlock.freeUnlock resolve failed (treating as ineligible)", {
      songId,
      error: err instanceof Error ? err.message : String(err),
    });
    return { eligible: false, campaign_id: null };
  }
}

/** Existing unlock for (user, song), or null. */
async function existingUnlock(userId: string, songId: string): Promise<{ source: string; created_at: string } | null> {
  const { data, error } = await db()
    .from("player_song_unlocks")
    .select("source, created_at")
    .eq("user_id", userId)
    .eq("song_id", songId)
    .maybeSingle();
  if (error) throw AppError.internal(`unlock read failed: ${error.message}`);
  return (data as { source: string; created_at: string } | null) ?? null;
}

export async function unlockSong(
  userId: string,
  songId: string,
  deps: UnlockDeps = {},
): Promise<UnlockResponse> {
  const resolveFree = deps.resolveFree ?? ((id, now) => resolveFreeUnlock(id, now));
  const emit = deps.emit ?? emitAnalyticsEvent;
  const now = deps.now ?? new Date();
  const { artist_id } = await requirePublishedSong(songId);

  // Fire the `unlock` analytics producer (SPEC §12 / PHASE6 §1) after a genuinely
  // new unlock succeeds. `emit` never throws and runs AFTER the authoritative
  // write, so awaiting it can never roll back or fail the unlock (SPEC §12).
  const emitUnlock = async (campaignId: string | null): Promise<void> => {
    await emit(
      { kind: "unlock", song_id: songId, artist_id, campaign_id: campaignId, props: {} },
      userId,
    );
  };

  // Permanent + idempotent: if already unlocked, never charge again (no new event).
  const already = await existingUnlock(userId, songId);
  if (already) {
    const balance = await readWalletBalance(userId, "unlock");
    return {
      song_id: songId,
      unlocked: true,
      source: already.source as UnlockResponse["source"],
      already_unlocked: true,
      unlock_balance: balance,
      created_at: already.created_at,
    };
  }

  // FREE-UNLOCK (SPEC §11): before charging a token, ask the server clock whether
  // an active campaign's free-unlock window covers this song. If so, record the
  // permanent unlock with source 'free_campaign' and spend NO token.
  const free = await resolveFreeSafe(resolveFree, songId, now);
  if (free.eligible) {
    const unlock = await db()
      .from("player_song_unlocks")
      .insert({ user_id: userId, song_id: songId, source: "free_campaign" });
    if (unlock.error && !isUniqueViolation(unlock.error)) {
      throw AppError.internal(`unlock write failed: ${unlock.error.message}`);
    }
    const balance = await readWalletBalance(userId, "unlock");
    await emitUnlock(free.campaign_id);
    return {
      song_id: songId,
      unlocked: true,
      source: "free_campaign",
      already_unlocked: false,
      unlock_balance: balance,
      created_at: new Date().toISOString(),
    };
  }

  const balance = await readWalletBalance(userId, "unlock");
  if (!canSpendUnlock(balance)) {
    throw new AppError("unprocessable", "Insufficient unlock tokens", { balance });
  }
  const source = chooseSpendSource(balance);

  // 1) Debit one token (idempotent). The BEFORE-INSERT trigger derives
  //    balance_after and the CHECK aborts if the bucket would go negative.
  const debit = await db()
    .from("token_transactions")
    .insert({
      user_id: userId,
      kind: "unlock",
      source,
      reason: "unlock_consume",
      delta: -1,
      balance_after: 0, // overwritten by token_tx_apply()
      idempotency_key: unlockIdempotencyKey(userId, songId),
      reference_id: songId,
    });
  // A duplicate idempotency key means another request already charged this exact
  // (user, song) unlock — proceed to (idempotently) record the unlock row. A
  // check violation means a concurrent spend emptied the bucket first: that is a
  // clean insufficient-balance rejection, and the aborted debit kept the balance
  // non-negative (no unlock row is written).
  if (debit.error && isCheckViolation(debit.error)) {
    throw new AppError("unprocessable", "Insufficient unlock tokens", {
      balance: await readWalletBalance(userId, "unlock"),
    });
  }
  if (debit.error && !isUniqueViolation(debit.error)) {
    throw AppError.internal(`unlock debit failed: ${debit.error.message}`);
  }

  // 2) Record the permanent unlock (idempotent via UNIQUE(user, song)).
  const unlock = await db()
    .from("player_song_unlocks")
    .insert({ user_id: userId, song_id: songId, source: "token" });
  if (unlock.error && !isUniqueViolation(unlock.error)) {
    throw AppError.internal(`unlock write failed: ${unlock.error.message}`);
  }

  const after = debit.error ? await readWalletBalance(userId, "unlock") : applyUnlockDebit(balance, source);
  await emitUnlock(null);
  return {
    song_id: songId,
    unlocked: true,
    source: "token",
    already_unlocked: false,
    unlock_balance: after,
    created_at: new Date().toISOString(),
  };
}
