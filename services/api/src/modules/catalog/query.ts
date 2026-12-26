/**
 * PURE catalog query logic (SPEC §8): the published-only visibility gate,
 * text search over title + artist, difficulty/genre/campaign/free-to-unlock/
 * unlocked filters, the engagement-aware sort orders (`trending`,
 * `most_played`, `popularity`) and the recency / alphabetical orders, plus
 * offset-cursor pagination.
 *
 * No IO lives here: the `CatalogStore` (store.ts) does every DB / storage read
 * and hands this layer an enriched, in-memory representation. That keeps the
 * search/filter/sort/visibility rules unit-testable without a database and lets
 * `service.ts` resolve storage URLs for the final page only.
 */
import { AppError } from "@songmoney/shared";
import type {
  CatalogQuery,
  CatalogSong,
  CatalogSort,
  DifficultyAvailability,
  UnlockSource,
  VisualizerMode,
} from "@songmoney/contracts";
import {
  deriveSignals,
  popularityIndicator,
  trendingScore,
  type EngagementStats,
} from "./popularity.js";

/**
 * One published-song candidate, fully enriched by the store but WITHOUT
 * resolved storage URLs (those are issued per-page by the service). The
 * `status` and `artistSuspended` flags are carried so the visibility gate is
 * enforced (and tested) here, not only in the DB query.
 */
export interface EnrichedSong {
  id: string;
  title: string;
  genre: string | null;
  artistId: string;
  /** The author's account id (`artist_profiles.user_id`) — the key for block-honoring (SPEC §15). */
  artistUserId: string | null;
  artistName: string;
  artistSuspended: boolean;
  status: string;
  durationMs: number | null;
  visualizerMode: string;
  visualizerIntensity: string;
  visualizerPalette: unknown;
  contentHash: string | null;
  publishedAt: string | null;
  createdAt: string;
  difficulties: DifficultyAvailability[];
  engagement: EngagementStats;
  /** True while an active free-unlock campaign covers this song (SPEC §8/§11). */
  freeToUnlock: boolean;
  /** The caller's unlock source for this song, or null (anonymous / locked). */
  unlockSource: UnlockSource | null;
  coverKey: string | null;
  previewKey: string | null;
  /** Content type of the preview asset, when known (SPEC §8 preview). */
  previewContentType: string | null;
}

const DAY_MS = 86_400_000;

export function ageDays(publishedAt: string | null, now: number): number {
  if (!publishedAt) return 0;
  const ms = now - new Date(publishedAt).getTime();
  return Number.isFinite(ms) ? Math.max(0, ms / DAY_MS) : 0;
}

/** The hard public gate: only published, non-suspended songs are ever visible. */
export function isPublic(e: EnrichedSong): boolean {
  return e.status === "published" && !e.artistSuspended;
}

/** Case-insensitive free-text match over title + artist display name (SPEC §8). */
export function matchesSearch(e: EnrichedSong, q: string | undefined): boolean {
  if (!q) return true;
  const needle = q.trim().toLowerCase();
  if (needle.length === 0) return true;
  return e.title.toLowerCase().includes(needle) || e.artistName.toLowerCase().includes(needle);
}

/** Apply the visibility gate + every requested filter (SPEC §8). */
export function applyFilters(list: EnrichedSong[], query: CatalogQuery): EnrichedSong[] {
  return list.filter((e) => {
    if (!isPublic(e)) return false;
    if (query.genre && e.genre !== query.genre) return false;
    if (query.artist_id && e.artistId !== query.artist_id) return false;
    if (query.difficulty && !e.difficulties.some((d) => d.difficulty === query.difficulty)) return false;
    if (!matchesSearch(e, query.q)) return false;
    if (query.free_to_unlock !== undefined && e.freeToUnlock !== query.free_to_unlock) return false;
    if (query.unlocked !== undefined && (e.unlockSource !== null) !== query.unlocked) return false;
    return true;
  });
}

/** Composite popularity indicator for a song at `now` (recency fallback built in). */
export function popularityFor(e: EnrichedSong, now: number) {
  return popularityIndicator(deriveSignals(e.engagement, ageDays(e.publishedAt, now)));
}

function publishedMs(e: EnrichedSong): number {
  const t = new Date(e.publishedAt ?? e.createdAt).getTime();
  return Number.isFinite(t) ? t : 0;
}

/**
 * Deterministic comparator for a sort order. Every comparator ends on a stable
 * id tiebreak so pagination over equal keys never drops or repeats a row.
 */
export function comparatorFor(sort: CatalogSort, now: number): (a: EnrichedSong, b: EnrichedSong) => number {
  const byId = (a: EnrichedSong, b: EnrichedSong) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  const byNewest = (a: EnrichedSong, b: EnrichedSong) => publishedMs(b) - publishedMs(a);

  switch (sort) {
    case "newest":
      return (a, b) => byNewest(a, b) || byId(a, b);
    case "title":
      return (a, b) =>
        a.title.toLowerCase().localeCompare(b.title.toLowerCase()) || byNewest(a, b) || byId(a, b);
    case "artist":
      return (a, b) =>
        a.artistName.toLowerCase().localeCompare(b.artistName.toLowerCase()) ||
        a.title.toLowerCase().localeCompare(b.title.toLowerCase()) ||
        byId(a, b);
    case "most_played":
      return (a, b) =>
        b.engagement.completedPlays - a.engagement.completedPlays ||
        b.engagement.uniquePlayers - a.engagement.uniquePlayers ||
        byNewest(a, b) ||
        byId(a, b);
    case "popularity":
      return (a, b) =>
        popularityFor(b, now).score - popularityFor(a, now).score ||
        b.engagement.uniquePlayers - a.engagement.uniquePlayers ||
        byNewest(a, b) ||
        byId(a, b);
    case "trending":
    default:
      return (a, b) =>
        trendingScore(b.engagement, ageDays(b.publishedAt, now)) -
          trendingScore(a.engagement, ageDays(a.publishedAt, now)) ||
        b.engagement.uniquePlayers - a.engagement.uniquePlayers ||
        byNewest(a, b) ||
        byId(a, b);
  }
}

export function rankSongs(list: EnrichedSong[], sort: CatalogSort, now: number): EnrichedSong[] {
  return [...list].sort(comparatorFor(sort, now));
}

// --- Offset cursor (opaque) --------------------------------------------------
// Engagement sorts rank across the whole candidate set, so a keyset cursor on a
// single column is not possible; we page by a signed, opaque offset instead.

export function encodeOffset(offset: number): string {
  return Buffer.from(`o:${offset}`, "utf8").toString("base64url");
}

export function decodeOffset(cursor: string | undefined): number {
  if (!cursor) return 0;
  let raw: string;
  try {
    raw = Buffer.from(cursor, "base64url").toString("utf8");
  } catch {
    throw AppError.badRequest("Invalid cursor");
  }
  const m = /^o:(\d+)$/.exec(raw);
  if (!m) throw AppError.badRequest("Invalid cursor");
  const n = Number.parseInt(m[1]!, 10);
  if (!Number.isSafeInteger(n) || n < 0) throw AppError.badRequest("Invalid cursor");
  return n;
}

export interface Page<T> {
  items: T[];
  nextCursor: string | null;
}

export function paginate<T>(list: T[], offset: number, limit: number): Page<T> {
  const items = list.slice(offset, offset + limit);
  const nextOffset = offset + items.length;
  return { items, nextCursor: nextOffset < list.length ? encodeOffset(nextOffset) : null };
}

// --- Card / unlock assembly --------------------------------------------------

export function toUnlockStatus(e: EnrichedSong): CatalogSong["unlock"] {
  return {
    unlocked: e.unlockSource !== null,
    source: e.unlockSource,
    free_to_unlock: e.freeToUnlock,
  };
}

/** Build a public catalog card from an enriched song + resolved asset URLs. */
export function toCard(
  e: EnrichedSong,
  now: number,
  coverUrl: string | null,
  previewUrl: string | null,
): CatalogSong {
  return {
    song_id: e.id,
    title: e.title,
    artist: { artist_id: e.artistId, display_name: e.artistName },
    genre: e.genre,
    duration_ms: e.durationMs,
    cover_url: coverUrl,
    preview_url: previewUrl,
    difficulties: e.difficulties.map((d) => d.difficulty),
    popularity: popularityFor(e, now),
    unlock: toUnlockStatus(e),
    visualizer_mode: e.visualizerMode as VisualizerMode,
    published_at: e.publishedAt,
  };
}
