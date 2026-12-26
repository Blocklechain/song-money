/**
 * DEV FIXTURES — a clearly-labelled dev adapter (SPEC §24), NOT a silent mock.
 *
 * A small, internally-consistent competitive dataset shaped exactly like the
 * live `services/api` read responses (the `@songmoney/contracts` DTOs), so the
 * website builds and renders end-to-end with no backend. The fixtures test
 * (`fixtures.test.ts`) parses every object below through the canonical Zod
 * schemas, so a contract drift fails CI rather than shipping fake-but-wrong data.
 *
 * Only ACCEPTED, non-flagged results are present here — flagged/removed scores
 * are hidden from every ranking by the API (SPEC §16, docs/LEADERBOARDS.md), so
 * they never reach this surface.
 */
import type {
  CatalogListResponse,
  CatalogSong,
  Difficulty,
  Grade,
  LeaderboardEntry,
  LeaderboardResponse,
  LeaderboardScope,
  PlayerBestEntry,
  PlayerProfile,
  ShareableResult,
} from "@songmoney/contracts";

const NOW = "2026-12-20T17:30:00.000Z";

/** Deterministic, valid UUID-v4-format id from a stable seed string. */
export function uuidFrom(seed: string): string {
  let h = 0x811c9dc5 >>> 0;
  const bytes: number[] = [];
  for (let i = 0; i < 16; i++) {
    for (let j = 0; j < seed.length; j++) {
      h ^= seed.charCodeAt(j) + i * 131;
      h = Math.imul(h, 0x01000193) >>> 0;
    }
    bytes.push((h >>> ((i % 4) * 8)) & 0xff);
  }
  const hex = bytes.map((b) => b.toString(16).padStart(2, "0")).join("");
  const versioned = `${hex.slice(0, 12)}4${hex.slice(13, 16)}`;
  const variantNibble = ((parseInt(hex[16] ?? "8", 16) & 0x3) | 0x8).toString(16);
  const full = `${versioned}${variantNibble}${hex.slice(17, 32)}`;
  return `${full.slice(0, 8)}-${full.slice(8, 12)}-${full.slice(12, 16)}-${full.slice(16, 20)}-${full.slice(20, 32)}`;
}

function gradeFor(accuracy: number): Grade {
  if (accuracy >= 0.95) return "S";
  if (accuracy >= 0.9) return "A";
  if (accuracy >= 0.8) return "B";
  if (accuracy >= 0.7) return "C";
  return "D";
}

const DIFFICULTIES: Difficulty[] = ["easy", "medium", "hard"];

interface SeedSong {
  key: string;
  title: string;
  artist: string;
  genre: string;
  durationMs: number;
  difficulties: Difficulty[];
  cover: string | null;
}

const SEED_SONGS: SeedSong[] = [
  {
    key: "neon-circuit",
    title: "Neon Circuit",
    artist: "Vesper Nine",
    genre: "Synthwave",
    durationMs: 198_000,
    difficulties: ["easy", "medium", "hard"],
    cover: null,
  },
  {
    key: "glass-horizon",
    title: "Glass Horizon",
    artist: "Aurora Kite",
    genre: "Future Bass",
    durationMs: 221_500,
    difficulties: ["easy", "medium", "hard"],
    cover: null,
  },
  {
    key: "midnight-protocol",
    title: "Midnight Protocol",
    artist: "Lumen Drift",
    genre: "Drum & Bass",
    durationMs: 243_000,
    difficulties: ["easy", "medium", "hard"],
    cover: null,
  },
  {
    key: "paper-lanterns",
    title: "Paper Lanterns",
    artist: "Koa & the Tide",
    genre: "Indie Pop",
    durationMs: 176_000,
    difficulties: ["easy", "medium"],
    cover: null,
  },
];

interface SeedPlayer {
  handle: string;
  tier: PlayerProfile["stats"]["rank_tier"];
  level: number;
  xp: number;
  stars: number;
  skill: number; // 0..1, drives generated accuracy
  joined: string;
}

const SEED_PLAYERS: SeedPlayer[] = [
  { handle: "aria_tempo", tier: "legend", level: 72, xp: 184_300, stars: 612, skill: 0.985, joined: "2026-02-11T09:00:00.000Z" },
  { handle: "pulsewave", tier: "virtuoso", level: 61, xp: 151_200, stars: 540, skill: 0.965, joined: "2026-03-02T12:30:00.000Z" },
  { handle: "nova_kick", tier: "harmonic", level: 54, xp: 121_900, stars: 471, skill: 0.942, joined: "2026-04-19T18:45:00.000Z" },
  { handle: "echofox", tier: "resonance", level: 47, xp: 98_400, stars: 388, skill: 0.918, joined: "2026-05-23T07:15:00.000Z" },
  { handle: "bitcrush", tier: "tempo", level: 39, xp: 71_800, stars: 301, skill: 0.883, joined: "2026-06-30T21:05:00.000Z" },
  { handle: "lo_fi_luna", tier: "rhythm", level: 31, xp: 48_250, stars: 226, skill: 0.842, joined: "2026-08-14T15:20:00.000Z" },
  { handle: "sixteenth", tier: "pulse", level: 22, xp: 27_600, stars: 148, skill: 0.788, joined: "2026-09-27T11:40:00.000Z" },
  { handle: "first_timer", tier: "rookie", level: 6, xp: 4_120, stars: 33, skill: 0.712, joined: "2026-11-30T19:55:00.000Z" },
];

const MAX_SCORE = 1_000_000;

interface ChartResult {
  player: SeedPlayer;
  song: SeedSong;
  difficulty: Difficulty;
  submissionId: string;
  score: number;
  accuracy: number;
  maxCombo: number;
  fullCombo: boolean;
  perfectPlay: boolean;
  achievedAt: string;
}

/** Deterministically synthesise one player's result on one chart. */
function makeResult(player: SeedPlayer, song: SeedSong, difficulty: Difficulty, dayOffset: number): ChartResult {
  const diffPenalty = difficulty === "hard" ? 0.05 : difficulty === "medium" ? 0.02 : 0;
  const accuracy = Math.min(1, Math.max(0.6, player.skill - diffPenalty));
  const comboComponent = Math.min(1, accuracy * accuracy + 0.02);
  const score = Math.round(MAX_SCORE * (0.9 * accuracy + 0.1 * comboComponent));
  const noteCount = difficulty === "hard" ? 540 : difficulty === "medium" ? 360 : 210;
  const fullCombo = accuracy >= 0.95;
  const perfectPlay = accuracy >= 0.999;
  const maxCombo = fullCombo ? noteCount : Math.round(noteCount * Math.min(0.98, accuracy));
  const day = (dayOffset % 27) + 1;
  const achievedAt = `2026-12-${day.toString().padStart(2, "0")}T14:${(dayOffset % 60).toString().padStart(2, "0")}:00.000Z`;
  return {
    player,
    song,
    difficulty,
    submissionId: uuidFrom(`sub:${player.handle}:${song.key}:${difficulty}`),
    score,
    accuracy,
    maxCombo,
    fullCombo,
    perfectPlay,
    achievedAt,
  };
}

/** Every (player, song, difficulty) result in the fixture universe. */
const ALL_RESULTS: ChartResult[] = (() => {
  const out: ChartResult[] = [];
  let n = 0;
  for (const song of SEED_SONGS) {
    for (const difficulty of song.difficulties) {
      for (const player of SEED_PLAYERS) {
        // A couple of players skip the hardest charts, for realism.
        if (difficulty === "hard" && (player.handle === "first_timer" || player.handle === "sixteenth")) continue;
        out.push(makeResult(player, song, difficulty, n++));
      }
    }
  }
  return out;
})();

function songId(song: SeedSong): string {
  return uuidFrom(`song:${song.key}`);
}
function artistId(song: SeedSong): string {
  return uuidFrom(`artist:${song.artist}`);
}
function userId(player: SeedPlayer): string {
  return uuidFrom(`user:${player.handle}`);
}

function toEntry(result: ChartResult, rank: number, withSongContext: boolean): LeaderboardEntry {
  return {
    rank,
    user_id: userId(result.player),
    handle: result.player.handle,
    score: result.score,
    accuracy: result.accuracy,
    grade: gradeFor(result.accuracy),
    max_combo: result.maxCombo,
    full_combo: result.fullCombo,
    perfect_play: result.perfectPlay,
    achieved_at: result.achievedAt,
    song_id: withSongContext ? songId(result.song) : null,
    song_title: withSongContext ? result.song.title : null,
    difficulty: withSongContext ? result.difficulty : null,
  };
}

function bestPerUser(results: ChartResult[]): ChartResult[] {
  const best = new Map<string, ChartResult>();
  for (const r of results) {
    const key = r.player.handle;
    const prev = best.get(key);
    if (!prev || r.score > prev.score) best.set(key, r);
  }
  return [...best.values()].sort((a, b) => b.score - a.score);
}

// ── Catalog ────────────────────────────────────────────────────────────────

function toCatalogSong(song: SeedSong): CatalogSong {
  const plays = ALL_RESULTS.filter((r) => r.song.key === song.key);
  const uniquePlayers = new Set(plays.map((r) => r.player.handle)).size;
  const score = Math.min(100, 40 + uniquePlayers * 7);
  const tier = score >= 85 ? "hot" : score >= 70 ? "popular" : score >= 55 ? "rising" : "new";
  return {
    song_id: songId(song),
    title: song.title,
    artist: { artist_id: artistId(song), display_name: song.artist },
    genre: song.genre,
    duration_ms: song.durationMs,
    cover_url: song.cover,
    preview_url: null,
    difficulties: song.difficulties,
    popularity: { tier, score, unique_players: uniquePlayers },
    unlock: { unlocked: false, source: null, free_to_unlock: false },
    visualizer_mode: "bars",
    published_at: "2026-10-05T00:00:00.000Z",
  };
}

export const FIXTURE_CATALOG: CatalogListResponse = {
  items: SEED_SONGS.map(toCatalogSong),
  nextCursor: null,
};

export function fixtureSongById(id: string): CatalogSong | null {
  return FIXTURE_CATALOG.items.find((s) => s.song_id === id) ?? null;
}

// ── Leaderboards ─────────────────────────────────────────────────────────────

export function fixtureLeaderboard(opts: {
  scope: LeaderboardScope;
  songId?: string | null;
  difficulty?: Difficulty | null;
  limit?: number;
}): LeaderboardResponse {
  const limit = opts.limit ?? 50;
  let pool = ALL_RESULTS;
  let resolvedSongId: string | null = null;
  let resolvedDifficulty: Difficulty | null = null;
  let chartVersion: number | null = null;

  if (opts.scope === "song" || opts.scope === "difficulty") {
    resolvedSongId = opts.songId ?? null;
    pool = pool.filter((r) => songId(r.song) === opts.songId);
  }
  if (opts.scope === "difficulty") {
    resolvedDifficulty = opts.difficulty ?? null;
    pool = pool.filter((r) => r.difficulty === opts.difficulty);
    chartVersion = pool.length > 0 ? 1 : null;
  }

  const ranked =
    opts.scope === "difficulty"
      ? pool.slice().sort((a, b) => b.score - a.score)
      : bestPerUser(pool);

  const withContext = opts.scope !== "difficulty";
  const entries = ranked.slice(0, limit).map((r, i) => toEntry(r, i + 1, withContext));

  return {
    scope: opts.scope,
    song_id: resolvedSongId,
    difficulty: resolvedDifficulty,
    chart_version: chartVersion,
    entries,
    next_cursor: null,
    total: ranked.length,
  };
}

// ── Player profiles ──────────────────────────────────────────────────────────

export function fixturePlayer(handle: string): PlayerProfile | null {
  const player = SEED_PLAYERS.find((p) => p.handle.toLowerCase() === handle.toLowerCase());
  if (!player) return null;

  const mine = ALL_RESULTS.filter((r) => r.player.handle === player.handle);
  const bests: PlayerBestEntry[] = bestPerUser(mine)
    .map((r) => {
      const board = fixtureLeaderboard({ scope: "difficulty", songId: songId(r.song), difficulty: r.difficulty });
      const rank = board.entries.find((e) => e.user_id === userId(player))?.rank ?? null;
      return {
        song_id: songId(r.song),
        song_title: r.song.title,
        difficulty: r.difficulty,
        chart_version: 1,
        score: r.score,
        accuracy: r.accuracy,
        grade: gradeFor(r.accuracy),
        max_combo: r.maxCombo,
        full_combo: r.fullCombo,
        perfect_play: r.perfectPlay,
        rank,
        achieved_at: r.achievedAt,
      } satisfies PlayerBestEntry;
    })
    .sort((a, b) => b.score - a.score);

  const avgAccuracy = mine.length > 0 ? mine.reduce((s, r) => s + r.accuracy, 0) / mine.length : null;
  const bestGrade = mine.length > 0 ? gradeFor(Math.max(...mine.map((r) => r.accuracy))) : null;

  return {
    user_id: userId(player),
    handle: player.handle,
    joined_at: player.joined,
    stats: {
      total_plays: mine.length + 4,
      ranked_submissions: mine.length,
      full_combos: mine.filter((r) => r.fullCombo).length,
      perfect_plays: mine.filter((r) => r.perfectPlay).length,
      best_grade: bestGrade,
      avg_accuracy: avgAccuracy,
      rank_tier: player.tier,
      level: player.level,
      xp: player.xp,
      stars: player.stars,
    },
    best_entries: bests,
  };
}

// ── Shareable results ────────────────────────────────────────────────────────

const RESULT_INDEX = new Map<string, ChartResult>(ALL_RESULTS.map((r) => [r.submissionId, r]));

/** The list of shareable submission ids (for the sitemap). */
export function fixtureShareIds(): string[] {
  // Cap to the strongest handful — the ones worth sharing socially.
  return ALL_RESULTS.slice()
    .sort((a, b) => b.score - a.score)
    .slice(0, 12)
    .map((r) => r.submissionId);
}

export function fixtureShare(submissionId: string): ShareableResult | null {
  const r = RESULT_INDEX.get(submissionId);
  if (!r) return null;
  const board = fixtureLeaderboard({ scope: "difficulty", songId: songId(r.song), difficulty: r.difficulty });
  const rank = board.entries.find((e) => e.user_id === userId(r.player))?.rank ?? null;
  return {
    submission_id: r.submissionId,
    song_id: songId(r.song),
    song_title: r.song.title,
    artist_name: r.song.artist,
    difficulty: r.difficulty,
    chart_version: 1,
    user_handle: r.player.handle,
    score: r.score,
    accuracy: r.accuracy,
    grade: gradeFor(r.accuracy),
    max_combo: r.maxCombo,
    full_combo: r.fullCombo,
    perfect_play: r.perfectPlay,
    rank,
    achieved_at: r.achievedAt,
    share_path: `/r/${r.submissionId}`,
  };
}

/** Song ids (for the sitemap / song index). */
export function fixtureSongIds(): string[] {
  return FIXTURE_CATALOG.items.map((s) => s.song_id);
}

/** Player handles (for the sitemap). */
export function fixturePlayerHandles(): string[] {
  return SEED_PLAYERS.map((p) => p.handle);
}
