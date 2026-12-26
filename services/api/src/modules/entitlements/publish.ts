/**
 * PURE artist-publish token rules (SPEC §10). Deterministic, DB-free — unit
 * tested. See docs/ECONOMY.md for the publish policy:
 *   - one upload token is consumed EXACTLY ONCE per song, at first publish;
 *   - the super-upload entitlement enables the BULK-publish workflow but does
 *     NOT waive the per-song upload-token cost.
 */
import type { PublishEligibility, TokenSource, WalletBalance } from "@songmoney/contracts";

export interface PublishInputs {
  songId: string;
  uploadBalance: WalletBalance;
  hasSuperUpload: boolean;
  alreadyPublished: boolean;
}

/** Decide whether a song can be published and whether it costs a token. */
export function decidePublishEligibility(inputs: PublishInputs): PublishEligibility {
  const { songId, uploadBalance, hasSuperUpload, alreadyPublished } = inputs;

  if (alreadyPublished) {
    return {
      song_id: songId,
      can_publish: true,
      requires_token: false,
      has_super_upload: hasSuperUpload,
      upload_balance: uploadBalance,
      consume_via: "none",
      reason: "already_published",
    };
  }

  const canAfford = uploadBalance.total >= 1;
  return {
    song_id: songId,
    can_publish: canAfford,
    requires_token: true,
    has_super_upload: hasSuperUpload,
    upload_balance: uploadBalance,
    consume_via: canAfford ? "upload_token" : "none",
    reason: canAfford ? null : "insufficient_upload_tokens",
  };
}

/** Which bucket a one-token publish draws from (free first, then purchased). */
export function chooseUploadSpendSource(balance: WalletBalance): TokenSource {
  return balance.free_balance > 0 ? "free" : "purchased";
}

/** Deterministic idempotency key for a publish debit (one per song). */
export function publishIdempotencyKey(songId: string): string {
  return `publish_consume:${songId}`;
}
