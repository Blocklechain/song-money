/**
 * Catalog data access (SPEC §8, §17, §20). Every DB and storage read behind the
 * catalog endpoints lives here, behind the `CatalogStore` seam so `service.ts`
 * holds only orchestration and `query.ts` holds only pure logic. The default
 * implementation (`supabaseCatalogStore`) uses the service-role client, which
 * BYPASSES RLS, so this layer re-enforces the public gate itself: it reads only
 * `status = 'published'` songs whose artist is not suspended — matching the
 * `songs_public_read` / `artist_profiles_public_read` RLS policies (SPEC §15).
 *
 * Reads are batched one-query-per-related-table over the candidate set (SPEC
 * §20). The candidate scan is capped (`CANDIDATE_CAP`); engagement-ordered
 * sorts rank the whole candidate set in memory. For a large published catalog
 * this wants a precomputed per-song engagement aggregate (materialized view /
 * table refreshed by the Phase-4 gameplay subsystem) — see README rootLevelNeeds.
 */
import { AppError } from "@songmoney/shared";
import type { CatalogQuery, Difficulty, DifficultyAvailability, ExternalLink } from "@songmoney/contracts";
import { db } from "../../db.js";
import { getStorage } from "../../storage/index.js";
import { fetchLinks } from "../external-links/repo.js";
import { aggregateEngagement, emptyEngagement, type EngagementStats } from "./popularity.js";
import type { EnrichedSong } from "./query.js";

/** Max published songs scanned for a single list request (SPEC §20 bound). */
export const CANDIDATE_CAP = 1000;
/** Max gameplay/score rows read per engagement aggregation (safety bound). */
export const ENGAGEMENT_ROW_CAP = 20_000;

const DIFFICULTY_ORDER: Record<Difficulty, number> = { easy: 0, medium: 1, hard: 2 };

/** A preview-clip reference returned by the store (URL already resolved). */
export interface PreviewRef {
  url: string;
  contentType: string;
  expiresAt: string | null;
}

/**
 * The catalog's data port. `service.ts` depends only on this interface, so
 * tests inject an in-memory fake and exercise the full visibility / search /
 * filter / sort / unlock-status behaviour without a database.
 */
export interface CatalogStore {
  /** Published, non-suspended candidates (hard column filters pre-applied). */
  listCandidates(userId: string | null, query: CatalogQuery, now: number): Promise<EnrichedSong[]>;
  /** One song by id regardless of status (the caller gates on `isPublic`). */
  getSong(userId: string | null, songId: string, now: number): Promise<EnrichedSong | null>;
  /** A song's public discovery links (SPEC §13). */
  links(songId: string): Promise<ExternalLink[]>;
  /** Resolve a public/CDN or signed URL for a derived asset key (null if none). */
  resolveAssetUrl(key: string | null): Promise<string | null>;
  /** Resolve a streamable preview reference for a preview asset key. */
  previewRef(key: string): Promise<PreviewRef>;
}

// --- Supabase-backed implementation -----------------------------------------

interface RawArtist {
  user_id: string;
  display_name: string;
  suspended: boolean;
}

interface RawSongRow {
  id: string;
  title: string;
  genre: string | null;
  artist_id: string;
  status: string;
  duration_ms: number | null;
  visualizer_mode: string;
  visualizer_intensity: string;
  visualizer_palette: unknown;
  content_hash: string | null;
  published_at: string | null;
  created_at: string;
  artist_profiles: RawArtist | RawArtist[] | null;
}

const SONG_SELECT =
  "id, title, genre, artist_id, status, duration_ms, visualizer_mode, visualizer_intensity, " +
  "visualizer_palette, content_hash, published_at, created_at, " +
  "artist_profiles!inner(user_id, display_name, suspended)";

function artistOf(row: RawSongRow): RawArtist {
  const ap = Array.isArray(row.artist_profiles) ? row.artist_profiles[0] : row.artist_profiles;
  return ap ?? { user_id: "", display_name: "Unknown Artist", suspended: false };
}

async function chartsBySong(songIds: string[]): Promise<Map<string, DifficultyAvailability[]>> {
  const out = new Map<string, DifficultyAvailability[]>();
  if (songIds.length === 0) return out;
  const { data, error } = await db()
    .from("song_charts")
    .select("id, song_id, difficulty, chart_version, note_count, max_score, content_hash")
    .in("song_id", songIds)
    .eq("is_current", true);
  if (error) throw AppError.internal(`charts read failed: ${error.message}`);
  for (const r of data ?? []) {
    const list = out.get(r.song_id as string) ?? [];
    list.push({
      difficulty: r.difficulty as Difficulty,
      chart_id: r.id as string,
      chart_version: r.chart_version as number,
      note_count: r.note_count as number,
      max_score: Number(r.max_score),
      content_hash: r.content_hash as string,
    });
    out.set(r.song_id as string, list);
  }
  for (const list of out.values()) list.sort((a, b) => DIFFICULTY_ORDER[a.difficulty] - DIFFICULTY_ORDER[b.difficulty]);
  return out;
}

interface AssetKeys {
  artwork: string | null;
  preview: string | null;
  previewContentType: string | null;
}

async function assetsBySong(songIds: string[]): Promise<Map<string, AssetKeys>> {
  const out = new Map<string, AssetKeys>();
  if (songIds.length === 0) return out;
  const { data, error } = await db()
    .from("song_assets")
    .select("song_id, kind, storage_key, content_type")
    .in("song_id", songIds)
    .in("kind", ["artwork", "preview"])
    .eq("uploaded", true);
  if (error) throw AppError.internal(`assets read failed: ${error.message}`);
  for (const r of data ?? []) {
    const entry = out.get(r.song_id as string) ?? { artwork: null, preview: null, previewContentType: null };
    if (r.kind === "artwork") entry.artwork = r.storage_key as string;
    if (r.kind === "preview") {
      entry.preview = r.storage_key as string;
      entry.previewContentType = (r.content_type as string) ?? null;
    }
    out.set(r.song_id as string, entry);
  }
  return out;
}

async function unlocksBySong(userId: string | null, songIds: string[]): Promise<Map<string, EnrichedSong["unlockSource"]>> {
  const out = new Map<string, EnrichedSong["unlockSource"]>();
  if (!userId || songIds.length === 0) return out;
  const { data, error } = await db()
    .from("player_song_unlocks")
    .select("song_id, source")
    .eq("user_id", userId)
    .in("song_id", songIds);
  if (error) throw AppError.internal(`unlock read failed: ${error.message}`);
  for (const r of data ?? []) out.set(r.song_id as string, r.source as EnrichedSong["unlockSource"]);
  return out;
}

/** Songs covered by an ACTIVE free-unlock campaign window (SPEC §8/§11). */
async function freeUnlockSongs(songIds: string[]): Promise<Set<string>> {
  const out = new Set<string>();
  if (songIds.length === 0) return out;
  const { data, error } = await db()
    .from("campaign_songs")
    .select("song_id, free_unlock, campaigns!inner(status, moderation_hidden)")
    .in("song_id", songIds)
    .eq("free_unlock", true)
    .eq("campaigns.status", "active")
    // Moderation takedown (SPEC §15, migration 0010): a hidden campaign grants no
    // free unlock and must not mark a catalog song free-to-unlock.
    .eq("campaigns.moderation_hidden", false);
  if (error) throw AppError.internal(`free-unlock read failed: ${error.message}`);
  for (const r of data ?? []) out.add(r.song_id as string);
  return out;
}

async function engagementBySong(songIds: string[], now: number): Promise<Map<string, EngagementStats>> {
  if (songIds.length === 0) return new Map();
  const [sessions, submissions] = await Promise.all([
    db().from("gameplay_sessions").select("song_id, user_id, started_at").in("song_id", songIds).limit(ENGAGEMENT_ROW_CAP),
    db().from("score_submissions").select("song_id").in("song_id", songIds).limit(ENGAGEMENT_ROW_CAP),
  ]);
  if (sessions.error) throw AppError.internal(`sessions read failed: ${sessions.error.message}`);
  if (submissions.error) throw AppError.internal(`submissions read failed: ${submissions.error.message}`);
  return aggregateEngagement(
    songIds,
    (sessions.data ?? []) as { song_id: string; user_id: string; started_at: string }[],
    (submissions.data ?? []) as { song_id: string }[],
    now,
  );
}

async function enrich(
  rows: RawSongRow[],
  userId: string | null,
  now: number,
): Promise<EnrichedSong[]> {
  const songIds = rows.map((r) => r.id);
  const [charts, assets, unlocks, free, engagement] = await Promise.all([
    chartsBySong(songIds),
    assetsBySong(songIds),
    unlocksBySong(userId, songIds),
    freeUnlockSongs(songIds),
    engagementBySong(songIds, now),
  ]);
  return rows.map((row) => {
    const a = assets.get(row.id) ?? { artwork: null, preview: null, previewContentType: null };
    const artist = artistOf(row);
    return {
      id: row.id,
      title: row.title,
      genre: row.genre,
      artistId: row.artist_id,
      artistUserId: artist.user_id || null,
      artistName: artist.display_name,
      artistSuspended: artist.suspended,
      status: row.status,
      durationMs: row.duration_ms,
      visualizerMode: row.visualizer_mode,
      visualizerIntensity: row.visualizer_intensity,
      visualizerPalette: row.visualizer_palette,
      contentHash: row.content_hash,
      publishedAt: row.published_at,
      createdAt: row.created_at,
      difficulties: charts.get(row.id) ?? [],
      engagement: engagement.get(row.id) ?? emptyEngagement(),
      freeToUnlock: free.has(row.id),
      unlockSource: unlocks.get(row.id) ?? null,
      coverKey: a.artwork,
      previewKey: a.preview,
      previewContentType: a.previewContentType,
    };
  });
}

export function supabaseCatalogStore(): CatalogStore {
  return {
    async listCandidates(userId, query, now) {
      let q = db()
        .from("songs")
        .select(SONG_SELECT)
        .eq("status", "published")
        .eq("artist_profiles.suspended", false)
        .order("published_at", { ascending: false, nullsFirst: false })
        .limit(CANDIDATE_CAP);
      if (query.genre) q = q.eq("genre", query.genre);
      if (query.artist_id) q = q.eq("artist_id", query.artist_id);
      const { data, error } = await q;
      if (error) throw AppError.internal(`catalog list failed: ${error.message}`);
      return enrich((data ?? []) as unknown as RawSongRow[], userId, now);
    },

    async getSong(userId, songId, now) {
      const { data, error } = await db().from("songs").select(SONG_SELECT).eq("id", songId).maybeSingle();
      if (error) throw AppError.internal(`song read failed: ${error.message}`);
      if (!data) return null;
      const [enriched] = await enrich([data as unknown as RawSongRow], userId, now);
      return enriched ?? null;
    },

    links(songId) {
      return fetchLinks("song", songId);
    },

    async resolveAssetUrl(key) {
      if (!key) return null;
      const storage = getStorage();
      const pub = storage.publicUrl(key);
      if (pub) return pub;
      const signed = await storage.presignGet({ key });
      return signed.url;
    },

    async previewRef(key) {
      const storage = getStorage();
      const pub = storage.publicUrl(key);
      if (pub) return { url: pub, contentType: "audio/mpeg", expiresAt: null };
      const signed = await storage.presignGet({ key });
      return { url: signed.url, contentType: "audio/mpeg", expiresAt: signed.expiresAt ?? null };
    },
  };
}
