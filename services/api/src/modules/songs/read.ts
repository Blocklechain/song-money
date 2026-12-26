/**
 * Read models for the artist-facing song endpoints (GET /songs, GET /songs/:id).
 * Owner-scoped: an artist sees only their own songs. Composes the local DTOs in
 * ./dto.ts from the songs, song_charts, external_links and processing_jobs
 * tables.
 */
import { AppError } from "@songmoney/shared";
import { processingStateProgress, type ProcessingState } from "@songmoney/contracts";
import { db } from "../../db.js";
import { getStorage } from "../../storage/index.js";
import { fetchLinks } from "../external-links/repo.js";
import type { ArtistRow } from "../artist/repo.js";
import type {
  ListSongsQuery,
  ListSongsResponse,
  SongChartSummary,
  SongDetail,
  SongDetailResponse,
  SongSummary,
} from "./dto.js";

const SONG_SUMMARY_COLS =
  "id, title, genre, status, duration_ms, visualizer_mode, visualizer_intensity, published_at, created_at, updated_at";

interface SongRow {
  id: string;
  title: string;
  genre: string | null;
  status: string;
  duration_ms: number | null;
  visualizer_mode: string;
  visualizer_intensity: string;
  visualizer_palette: unknown;
  content_hash: string | null;
  published_at: string | null;
  created_at: string;
  updated_at: string;
}

function toSummary(r: SongRow): SongSummary {
  return {
    song_id: r.id,
    title: r.title,
    genre: r.genre,
    status: r.status as SongSummary["status"],
    duration_ms: r.duration_ms,
    visualizer_mode: r.visualizer_mode as SongSummary["visualizer_mode"],
    visualizer_intensity: r.visualizer_intensity as SongSummary["visualizer_intensity"],
    published_at: r.published_at,
    created_at: r.created_at,
    updated_at: r.updated_at,
  };
}

function encodeCursor(createdAt: string): string {
  return Buffer.from(createdAt, "utf8").toString("base64url");
}
function decodeCursor(cursor: string): string {
  return Buffer.from(cursor, "base64url").toString("utf8");
}

/** GET /songs — the authenticated artist's own songs, newest first. */
export async function listSongs(artist: ArtistRow, query: ListSongsQuery): Promise<ListSongsResponse> {
  let q = db()
    .from("songs")
    .select(SONG_SUMMARY_COLS)
    .eq("artist_id", artist.id)
    .order("created_at", { ascending: false })
    .limit(query.limit + 1);

  if (query.status) q = q.eq("status", query.status);
  if (query.cursor) q = q.lt("created_at", decodeCursor(query.cursor));

  const { data, error } = await q;
  if (error) throw AppError.internal(`songs list failed: ${error.message}`);

  const rows = (data ?? []) as SongRow[];
  const hasMore = rows.length > query.limit;
  const page = hasMore ? rows.slice(0, query.limit) : rows;
  const last = page[page.length - 1];
  return {
    items: page.map(toSummary),
    nextCursor: hasMore && last ? encodeCursor(last.created_at) : null,
  };
}

/** Find a song owned by the artist, or throw 404 (hides others' songs). */
async function requireOwnedSong(artist: ArtistRow, songId: string): Promise<SongRow> {
  const { data, error } = await db()
    .from("songs")
    .select(`artist_id, ${SONG_SUMMARY_COLS}, visualizer_palette, content_hash`)
    .eq("id", songId)
    .maybeSingle();
  if (error) throw AppError.internal(`song read failed: ${error.message}`);
  // 404 (not 403) for a non-existent OR someone else's song — don't leak existence.
  if (!data || (data as { artist_id: string }).artist_id !== artist.id) {
    throw AppError.notFound("Song not found");
  }
  return data as SongRow;
}

async function chartSummaries(songId: string): Promise<SongChartSummary[]> {
  const { data, error } = await db()
    .from("song_charts")
    .select("id, difficulty, chart_version, note_count, max_score, content_hash")
    .eq("song_id", songId)
    .eq("is_current", true)
    .order("difficulty", { ascending: true });
  if (error) throw AppError.internal(`charts read failed: ${error.message}`);
  return (data ?? []).map((r) => ({
    chart_id: r.id as string,
    difficulty: r.difficulty as SongChartSummary["difficulty"],
    chart_version: r.chart_version as number,
    note_count: r.note_count as number,
    max_score: Number(r.max_score),
    content_hash: r.content_hash as string,
  }));
}

async function latestProcessing(songId: string): Promise<SongDetail["processing"]> {
  const { data, error } = await db()
    .from("processing_jobs")
    .select("id, state, attempts, retry_eligible, updated_at")
    .eq("song_id", songId)
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) throw AppError.internal(`processing read failed: ${error.message}`);
  if (!data) return null;
  return {
    job_id: data.id as string,
    state: data.state as ProcessingState,
    step: processingStateProgress(data.state as ProcessingState),
    attempts: data.attempts as number,
    retry_eligible: data.retry_eligible as boolean,
    updated_at: data.updated_at as string,
  };
}

async function artworkUrl(songId: string): Promise<string | null> {
  const { data, error } = await db()
    .from("song_assets")
    .select("storage_key, uploaded")
    .eq("song_id", songId)
    .eq("kind", "artwork")
    .eq("uploaded", true)
    .limit(1)
    .maybeSingle();
  if (error || !data) return null;
  const storage = getStorage();
  const pub = storage.publicUrl(data.storage_key as string);
  if (pub) return pub;
  const signed = await storage.presignGet({ key: data.storage_key as string });
  return signed.url;
}

/** GET /songs/:id — full detail for an owned song. */
export async function getSongDetail(artist: ArtistRow, songId: string): Promise<SongDetailResponse> {
  const row = await requireOwnedSong(artist, songId);
  const [charts, links, processing, artwork] = await Promise.all([
    chartSummaries(songId),
    fetchLinks("song", songId),
    latestProcessing(songId),
    artworkUrl(songId),
  ]);

  const song: SongDetail = {
    ...toSummary(row),
    visualizer_palette: row.visualizer_palette as SongDetail["visualizer_palette"],
    content_hash: row.content_hash,
    artwork_url: artwork,
    charts,
    external_links: links,
    processing,
  };
  return { song };
}
