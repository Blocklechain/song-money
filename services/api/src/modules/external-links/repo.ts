/**
 * Persistence for external discovery links (SPEC §13). Shared by the artist and
 * songs modules. Links are polymorphic: `owner_type` is 'artist' (owner_id =
 * artist_profiles.id) or 'song' (owner_id = songs.id). Validation/normalization
 * is done by ./validator.ts before any row is written; non-allowlisted or
 * malformed links are rejected, never stored.
 */
import { AppError, bool } from "@songmoney/shared";
import type { ExternalLink, ExternalLinkInput, ExternalLinkValidation } from "@songmoney/contracts";
import { db } from "../../db.js";
import { validateExternalLink } from "./validator.js";
import { enrichViaOEmbed } from "./oembed.js";

export type LinkOwnerType = "artist" | "song";

interface LinkRow {
  provider: string;
  kind: string;
  url: string;
  resource_id: string | null;
  enriched: boolean;
}

function toDto(row: LinkRow): ExternalLink {
  return {
    provider: row.provider as ExternalLink["provider"],
    kind: row.kind as ExternalLink["kind"],
    url: row.url,
    resource_id: row.resource_id,
    enriched: row.enriched,
  };
}

/** Validate inputs → {valid links to persist, rejected with reasons}. */
export function partitionLinks(inputs: ExternalLinkInput[]): {
  valid: ExternalLinkValidation[];
  rejected: ExternalLinkValidation[];
} {
  const valid: ExternalLinkValidation[] = [];
  const rejected: ExternalLinkValidation[] = [];
  for (const input of inputs) {
    const result = validateExternalLink(input.url, input.provider);
    if (result.valid) valid.push(result);
    else rejected.push(result);
  }
  return { valid, rejected };
}

/** Read an owner's links as DTOs. */
export async function fetchLinks(ownerType: LinkOwnerType, ownerId: string): Promise<ExternalLink[]> {
  const { data, error } = await db()
    .from("external_links")
    .select("provider, kind, url, resource_id, enriched")
    .eq("owner_type", ownerType)
    .eq("owner_id", ownerId)
    .order("created_at", { ascending: true });
  if (error) throw AppError.internal(`external_links read failed: ${error.message}`);
  return (data ?? []).map((r) => toDto(r as LinkRow));
}

/**
 * Replace all of an owner's links with the validated subset of `inputs`.
 * Returns the stored links plus any rejected inputs (for the caller to surface).
 * Deletes then inserts; callers that need strictness should reject on non-empty
 * `rejected` before calling, or surface it to the client.
 */
export async function replaceLinks(
  ownerType: LinkOwnerType,
  ownerId: string,
  inputs: ExternalLinkInput[],
): Promise<{ links: ExternalLink[]; rejected: ExternalLinkValidation[] }> {
  const { valid, rejected } = partitionLinks(inputs);

  const del = await db().from("external_links").delete().eq("owner_type", ownerType).eq("owner_id", ownerId);
  if (del.error) throw AppError.internal(`external_links clear failed: ${del.error.message}`);

  if (valid.length > 0) {
    // OPTIONAL keyless oEmbed enrichment (SPEC §13). Best-effort and gated by
    // env (default off); any failure leaves `enriched=false` (manual fallback).
    const enrichEnabled = bool("EXTERNAL_LINK_OEMBED", false);
    const enrichedFlags = await Promise.all(
      valid.map(async (v) => {
        if (!enrichEnabled) return false;
        const meta = await enrichViaOEmbed(v.provider, v.normalized_url!);
        return meta !== null;
      }),
    );
    const rows = valid.map((v, i) => ({
      owner_type: ownerType,
      owner_id: ownerId,
      provider: v.provider,
      kind: v.kind!,
      url: v.normalized_url!,
      resource_id: v.resource_id,
      enriched: enrichedFlags[i] ?? false,
    }));
    const ins = await db().from("external_links").insert(rows);
    if (ins.error) throw AppError.internal(`external_links insert failed: ${ins.error.message}`);
  }

  return { links: await fetchLinks(ownerType, ownerId), rejected };
}
