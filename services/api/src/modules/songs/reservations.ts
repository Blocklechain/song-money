/**
 * Upload-token RESERVATION logic (SPEC §10). An upload token is consumed ONLY
 * when a song successfully reaches `published`; failed processing must never
 * permanently consume a token. At song-create time we therefore *reserve* a
 * token logically — we do NOT write a `publish_consume` ledger row. The ledger
 * debit happens later, at publish (a step the processing pipeline owns).
 *
 * The reservation count is derived, needing no extra table: every song an
 * artist has in a non-terminal state (`processing`/`ready`) holds one
 * outstanding reservation. On failure the song becomes `failed`, the
 * reservation is released automatically, and the token balance is untouched.
 * On publish the song leaves the in-flight set as the ledger debit lands, so
 * the balance stays consistent.
 *
 *   available_to_reserve = balance - in_flight_count
 *   a new song may be created iff available_to_reserve >= 1
 *
 * IAP purchases are Phase 3; here `balance` is driven by the free signup grant.
 */
import { AppError } from "@songmoney/shared";
import { db } from "../../db.js";

/** Song statuses that hold an outstanding (not-yet-charged) upload reservation. */
export const RESERVING_SONG_STATUSES = ["processing", "ready"] as const;

export interface ReservationInputs {
  /** Total current upload-token balance (free + purchased). */
  balance: number;
  /** Outstanding reservations (in-flight songs). */
  reserved: number;
}

/** Tokens still available to reserve right now. Never negative. */
export function availableUploads({ balance, reserved }: ReservationInputs): number {
  return Math.max(0, balance - reserved);
}

/** Can the artist reserve `count` more upload tokens? */
export function canReserveUploads(inputs: ReservationInputs, count = 1): boolean {
  return count >= 1 && availableUploads(inputs) >= count;
}

/** Current upload-token balance for a user (free + purchased); 0 if no row. */
export async function getUploadBalance(userId: string): Promise<number> {
  const { data, error } = await db()
    .from("token_accounts")
    .select("free_balance, purchased_balance")
    .eq("user_id", userId)
    .eq("kind", "upload")
    .maybeSingle();
  if (error) throw AppError.internal(`token balance read failed: ${error.message}`);
  if (!data) return 0;
  return (data.free_balance ?? 0) + (data.purchased_balance ?? 0);
}

/** Count an artist's in-flight (reserving) songs. */
export async function getReservedCount(artistId: string): Promise<number> {
  const { count, error } = await db()
    .from("songs")
    .select("id", { count: "exact", head: true })
    .eq("artist_id", artistId)
    .in("status", RESERVING_SONG_STATUSES as unknown as string[]);
  if (error) throw AppError.internal(`reservation count read failed: ${error.message}`);
  return count ?? 0;
}

/**
 * Assert the artist can reserve `count` more upload tokens, else throw a 422.
 * Reads the live balance + outstanding reservations. This is a check, NOT a
 * ledger write — no token is consumed here (SPEC §10).
 */
export async function assertCanReserve(userId: string, artistId: string, count = 1): Promise<ReservationInputs> {
  const [balance, reserved] = await Promise.all([getUploadBalance(userId), getReservedCount(artistId)]);
  const inputs: ReservationInputs = { balance, reserved };
  if (!canReserveUploads(inputs, count)) {
    throw new AppError("unprocessable", "Insufficient upload tokens", {
      balance,
      reserved,
      available: availableUploads(inputs),
      requested: count,
    });
  }
  return inputs;
}
