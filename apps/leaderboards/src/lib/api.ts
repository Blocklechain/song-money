/**
 * Typed, read-only client for the song.money Rhythm leaderboard API
 * (services/api, SPEC §2C). The website consumes exactly the `@songmoney/contracts`
 * DTOs — every live response is parsed through the canonical Zod schema, so a
 * backend drift surfaces as an error here rather than a broken render.
 *
 * In DEV FIXTURES mode (the default; SPEC §24) each call returns bundled fixture
 * data instead of hitting the network, so the site builds and renders with no
 * API. This is an explicit, labelled adapter — never a silent fallback: when
 * fixtures are OFF and the API fails, the error propagates.
 */
import {
  CatalogListResponse,
  CatalogSong,
  CatalogSongDetail,
  type Difficulty,
  LeaderboardResponse,
  type LeaderboardScope,
  PlayerProfile,
  ShareableResult,
} from "@songmoney/contracts";
import { config, REVALIDATE_SECONDS } from "./config";
import {
  FIXTURE_CATALOG,
  fixtureLeaderboard,
  fixturePlayer,
  fixtureShare,
  fixtureSongById,
} from "./fixtures";

/** Thrown when the API responds 404 so a page can call Next's `notFound()`. */
export class NotFoundError extends Error {
  constructor(message = "not found") {
    super(message);
    this.name = "NotFoundError";
  }
}

export function usingFixtures(): boolean {
  return config.useFixtures;
}

async function apiGet<T>(path: string, schema: { parse: (v: unknown) => T }): Promise<T> {
  const url = `${config.apiBaseUrl}${path}`;
  let res: Response;
  try {
    res = await fetch(url, {
      headers: { accept: "application/json" },
      next: { revalidate: REVALIDATE_SECONDS },
    });
  } catch (cause) {
    throw new Error(`leaderboards API request failed: GET ${url}`, { cause });
  }
  if (res.status === 404) throw new NotFoundError(`404 from GET ${url}`);
  if (!res.ok) throw new Error(`leaderboards API error ${res.status} from GET ${url}`);
  const json: unknown = await res.json();
  return schema.parse(json);
}

function qs(params: Record<string, string | number | undefined | null>): string {
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== null && v !== "") sp.set(k, String(v));
  }
  const s = sp.toString();
  return s ? `?${s}` : "";
}

// ── Leaderboards ─────────────────────────────────────────────────────────────

export interface LeaderboardArgs {
  scope: LeaderboardScope;
  songId?: string | null;
  difficulty?: Difficulty | null;
  chartVersion?: number | null;
  limit?: number;
}

export async function getLeaderboard(args: LeaderboardArgs): Promise<LeaderboardResponse> {
  if (config.useFixtures) {
    return fixtureLeaderboard({
      scope: args.scope,
      songId: args.songId ?? null,
      difficulty: args.difficulty ?? null,
      limit: args.limit,
    });
  }
  const query = qs({
    scope: args.scope,
    song_id: args.songId ?? undefined,
    difficulty: args.difficulty ?? undefined,
    chart_version: args.chartVersion ?? undefined,
    limit: args.limit ?? undefined,
  });
  return apiGet(`/leaderboards${query}`, LeaderboardResponse);
}

// ── Catalog (song context for per-song pages + discovery) ────────────────────

export async function listSongs(limit = 24): Promise<CatalogListResponse> {
  if (config.useFixtures) {
    return { items: FIXTURE_CATALOG.items.slice(0, limit), nextCursor: null };
  }
  return apiGet(`/catalog${qs({ limit, sort: "most_played" })}`, CatalogListResponse);
}

/** One published song's public detail. Returns null if not found. */
export async function getSong(songId: string): Promise<CatalogSong | null> {
  if (config.useFixtures) {
    return fixtureSongById(songId);
  }
  try {
    return await apiGet(`/catalog/${encodeURIComponent(songId)}`, CatalogSongDetail);
  } catch (err) {
    if (err instanceof NotFoundError) return null;
    throw err;
  }
}

// ── Player profiles ──────────────────────────────────────────────────────────

export async function getPlayer(handle: string): Promise<PlayerProfile | null> {
  if (config.useFixtures) {
    return fixturePlayer(handle);
  }
  try {
    return await apiGet(`/leaderboards/players/${encodeURIComponent(handle)}`, PlayerProfile);
  } catch (err) {
    if (err instanceof NotFoundError) return null;
    throw err;
  }
}

// ── Shareable results ────────────────────────────────────────────────────────

export async function getShare(submissionId: string): Promise<ShareableResult | null> {
  if (config.useFixtures) {
    return fixtureShare(submissionId);
  }
  try {
    return await apiGet(`/scores/${encodeURIComponent(submissionId)}/share`, ShareableResult);
  } catch (err) {
    if (err instanceof NotFoundError) return null;
    throw err;
  }
}
