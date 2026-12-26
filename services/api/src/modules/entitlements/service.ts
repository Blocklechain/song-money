/**
 * Entitlements + artist publish (SPEC §10).
 *
 * `publish-eligibility` answers whether an artist can publish a ready song and
 * whether it will cost an upload token. `publishSong` finalizes publication:
 * it consumes exactly one upload token (idempotent, key
 * `publish_consume:<song>`) as the song flips to `published`. This is the
 * deferred debit the create-time reservation anticipated (see
 * `songs/reservations.ts`); a failed song never reaches here, so a token is
 * never permanently consumed for failed processing.
 *
 * ATOMICITY: the debit + status flip run in ONE transaction via the
 * `SECURITY DEFINER` RPC `public.publish_song(p_song_id, p_user_id)` (migration
 * 0006). The debit is keyed `publish_consume:<song>` — byte-identical to the
 * chart-worker publish step — so whichever publish path runs first consumes the
 * one token and the other is an idempotent no-op (UNIQUE(idempotency_key)). A
 * failed song never reaches here, so a token is never permanently consumed for
 * failed processing.
 */
import { AppError } from "@songmoney/shared";
import type { PublishEligibility, PublishResult, SuperUploadEntitlement } from "@songmoney/contracts";
import { db } from "../../db.js";
import type { ArtistRow } from "../artist/repo.js";
import { readWalletBalance } from "../wallet/service.js";
import { decidePublishEligibility } from "./publish.js";

/** The caller's super-upload entitlements (active + inactive). */
export async function listSuperUploadEntitlements(userId: string): Promise<SuperUploadEntitlement[]> {
  const { data, error } = await db()
    .from("purchase_entitlements")
    .select("user_id, entitlement, active, purchase_id, created_at")
    .eq("user_id", userId)
    .eq("entitlement", "super_upload");
  if (error) throw AppError.internal(`entitlements read failed: ${error.message}`);
  return (data ?? []).map((r) => ({
    user_id: r.user_id as string,
    entitlement: "super_upload" as const,
    active: Boolean(r.active),
    purchase_id: (r.purchase_id as string | null) ?? null,
    created_at: r.created_at as string,
  }));
}

async function hasActiveSuperUpload(userId: string): Promise<boolean> {
  const { count, error } = await db()
    .from("purchase_entitlements")
    .select("id", { count: "exact", head: true })
    .eq("user_id", userId)
    .eq("entitlement", "super_upload")
    .eq("active", true);
  if (error) throw AppError.internal(`entitlement check failed: ${error.message}`);
  return (count ?? 0) > 0;
}

/** Load a song owned by the artist (404 otherwise — don't leak existence). */
async function requireOwnedSong(artist: ArtistRow, songId: string): Promise<{ status: string; published_at: string | null }> {
  const { data, error } = await db()
    .from("songs")
    .select("artist_id, status, published_at")
    .eq("id", songId)
    .maybeSingle();
  if (error) throw AppError.internal(`song read failed: ${error.message}`);
  if (!data || (data as { artist_id: string }).artist_id !== artist.id) throw AppError.notFound("Song not found");
  return data as { status: string; published_at: string | null };
}

/** GET /entitlements/publish-eligibility/:songId */
export async function getPublishEligibility(userId: string, artist: ArtistRow, songId: string): Promise<PublishEligibility> {
  const song = await requireOwnedSong(artist, songId);
  const [uploadBalance, superUpload] = await Promise.all([
    readWalletBalance(userId, "upload"),
    hasActiveSuperUpload(userId),
  ]);
  return decidePublishEligibility({
    songId,
    uploadBalance,
    hasSuperUpload: superUpload,
    alreadyPublished: song.status === "published",
  });
}

/** POST /entitlements/publish — consume a token and mark the song published. */
export async function publishSong(userId: string, artist: ArtistRow, songId: string): Promise<PublishResult> {
  const song = await requireOwnedSong(artist, songId);

  if (song.status === "published") {
    const balance = await readWalletBalance(userId, "upload");
    return {
      song_id: songId,
      status: "published",
      published_at: song.published_at ?? new Date().toISOString(),
      token_consumed: false,
      consume_via: "none",
      upload_balance: balance,
    };
  }
  if (song.status !== "ready") {
    throw new AppError("unprocessable", `Song is not ready to publish (status: ${song.status})`);
  }

  const balance = await readWalletBalance(userId, "upload");
  if (balance.total < 1) {
    throw new AppError("unprocessable", "Insufficient upload tokens", { balance });
  }

  // Consume one upload token AND flip the song to `published` in ONE
  // transaction (migration 0006). Idempotent on `publish_consume:<song>`, the
  // canonical key shared with the chart-worker publish step — so no publish path
  // can double-spend, and the debit is never left without the publish (atomic).
  const { data, error } = await db().rpc("publish_song", {
    p_song_id: songId,
    p_user_id: userId,
  });
  if (error) {
    // 23514 = the token_accounts CHECK / our explicit insufficiency raise.
    if (error.code === "23514") {
      const current = await readWalletBalance(userId, "upload");
      throw new AppError("unprocessable", "Insufficient upload tokens", { balance: current });
    }
    throw AppError.internal(`publish failed: ${error.message}`);
  }

  const result = (data ?? {}) as { token_consumed?: boolean; published_at?: string | null };
  const tokenConsumed = Boolean(result.token_consumed);
  const after = await readWalletBalance(userId, "upload");
  return {
    song_id: songId,
    status: "published",
    published_at: result.published_at ?? new Date().toISOString(),
    token_consumed: tokenConsumed,
    consume_via: tokenConsumed ? "upload_token" : "none",
    upload_balance: after,
  };
}
