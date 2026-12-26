/**
 * Public catalog reads (SPEC §8). Browses / details / previews PUBLISHED,
 * non-suspended songs with the caller's unlock status, available difficulties,
 * cover/preview URLs, external discovery links and a bounded, non-gameable
 * popularity indicator.
 *
 * This layer is pure orchestration: the `CatalogStore` (store.ts) does all DB /
 * storage IO, and `query.ts` does all filtering / search / sorting / pagination
 * / card assembly. Storage URLs are resolved for the returned page only (never
 * for the whole candidate scan) — SPEC §20.
 */
import { AppError } from "@songmoney/shared";
import type {
  CatalogListResponse,
  CatalogQuery,
  CatalogSongDetail,
  SongPreviewResponse,
  VisualizerMode,
} from "@songmoney/contracts";
import {
  applyFilters,
  decodeOffset,
  isPublic,
  paginate,
  rankSongs,
  toCard,
  type EnrichedSong,
} from "./query.js";
import { emitAnalyticsEvent, emitAnalyticsEvents } from "../analytics/emit.js";
import { supabaseCatalogStore, type CatalogStore } from "./store.js";
import { blockedUserIds, hideBlocked } from "../moderation/blocking.js";
import { supabaseModerationStore, type ModerationStore } from "../moderation/store.js";

/** GET /catalog — a page of published-song cards (search / filter / sort). */
export async function listCatalog(
  userId: string | null,
  query: CatalogQuery,
  store: CatalogStore = supabaseCatalogStore(),
  moderationStore: ModerationStore = supabaseModerationStore(),
): Promise<CatalogListResponse> {
  const now = Date.now();
  const offset = decodeOffset(query.cursor);

  const candidates = await store.listCandidates(userId, query, now);
  // Block honoring (SPEC §15, App Store 1.2): hide songs authored by a user the
  // viewer has blocked (one-directional — the viewer stops seeing them). Applied
  // after the published/not-suspended gate, before filter/rank/paginate so the
  // page + cursor are computed over the already-filtered set.
  const blocked = await blockedUserIds(moderationStore, userId);
  const visible = hideBlocked(candidates, blocked, (e) => e.artistUserId);
  const filtered = applyFilters(visible, query);
  const ranked = rankSongs(filtered, query.sort, now);
  const page = paginate(ranked, offset, query.limit);

  const items = await Promise.all(
    page.items.map(async (e) => {
      const [cover, preview] = await Promise.all([
        store.resolveAssetUrl(e.coverKey),
        store.resolveAssetUrl(e.previewKey),
      ]);
      return toCard(e, now, cover, preview);
    }),
  );

  // Analytics producer (SPEC §12 / PHASE6 §1): one `impression` per returned card
  // (song + artist). Server-recorded fact; batched (one insert, SPEC §20); never
  // throws and never blocks the browse result.
  await emitAnalyticsEvents(
    items.map((card) => ({
      kind: "impression" as const,
      song_id: card.song_id,
      artist_id: card.artist.artist_id,
      campaign_id: null,
      props: {},
    })),
    userId,
  );

  return { items, nextCursor: page.nextCursor };
}

async function requireVisible(
  userId: string | null,
  songId: string,
  store: CatalogStore,
  now: number,
  moderationStore: ModerationStore,
): Promise<EnrichedSong> {
  const song = await store.getSong(userId, songId, now);
  if (!song || !isPublic(song)) throw AppError.notFound("Song not found");
  // Block honoring (SPEC §15): a blocked artist's song is invisible to the viewer.
  const blocked = await blockedUserIds(moderationStore, userId);
  if (song.artistUserId && blocked.has(song.artistUserId)) throw AppError.notFound("Song not found");
  return song;
}

/** GET /catalog/:id — full public detail for a published song. */
export async function getCatalogSongDetail(
  userId: string | null,
  songId: string,
  store: CatalogStore = supabaseCatalogStore(),
  moderationStore: ModerationStore = supabaseModerationStore(),
): Promise<CatalogSongDetail> {
  const now = Date.now();
  const song = await requireVisible(userId, songId, store, now, moderationStore);
  const [cover, preview, links] = await Promise.all([
    store.resolveAssetUrl(song.coverKey),
    store.resolveAssetUrl(song.previewKey),
    store.links(songId),
  ]);

  const card = toCard(song, now, cover, preview);
  // Analytics producer (SPEC §12 / PHASE6 §1): a `page_view` of the song page.
  await emitAnalyticsEvent(
    { kind: "page_view", song_id: songId, artist_id: song.artistId, campaign_id: null, props: {} },
    userId,
  );
  return {
    ...card,
    charts: song.difficulties,
    visualizer: {
      mode: song.visualizerMode as VisualizerMode,
      intensity: song.visualizerIntensity as CatalogSongDetail["visualizer"]["intensity"],
      palette: song.visualizerPalette as CatalogSongDetail["visualizer"]["palette"],
    },
    external_links: links,
    content_hash: song.contentHash,
  };
}

/** GET /catalog/:id/preview — the artist-uploaded preview-clip reference. */
export async function getSongPreview(
  songId: string,
  store: CatalogStore = supabaseCatalogStore(),
  moderationStore: ModerationStore = supabaseModerationStore(),
): Promise<SongPreviewResponse> {
  const now = Date.now();
  // Anonymous surface (userId null) → no viewer → no blocks apply.
  const song = await requireVisible(null, songId, store, now, moderationStore);
  if (!song.previewKey) throw AppError.notFound("Preview not available");

  const ref = await store.previewRef(song.previewKey);
  // Analytics producer (SPEC §12 / PHASE6 §1): a `song_preview` play. Anonymous
  // surface (no auth on this route) → acting user is null.
  await emitAnalyticsEvent(
    { kind: "song_preview", song_id: songId, artist_id: song.artistId, campaign_id: null, props: {} },
    null,
  );
  return {
    song_id: songId,
    preview_url: ref.url,
    content_type: song.previewContentType ?? ref.contentType,
    duration_ms: null,
    expires_at: ref.expiresAt,
  };
}
