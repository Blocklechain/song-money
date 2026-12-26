/**
 * Pure catalog query tests (SPEC §8, §23): published-only visibility, search
 * over title + artist, difficulty/genre/free-to-unlock/unlocked filters, every
 * sort order, and opaque offset-cursor pagination. No DB.
 */
import { describe, it, expect } from "vitest";
import { CatalogQuery } from "@songmoney/contracts";
import { emptyEngagement, type EngagementStats } from "./popularity.js";
import {
  applyFilters,
  decodeOffset,
  encodeOffset,
  isPublic,
  matchesSearch,
  paginate,
  rankSongs,
  type EnrichedSong,
} from "./query.js";

const HASH = "a".repeat(64);
let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

function diff(d: "easy" | "medium" | "hard") {
  return { difficulty: d, chart_id: uuid(), chart_version: 1, note_count: 10, max_score: 1000, content_hash: HASH };
}

function song(over: Partial<EnrichedSong> = {}): EnrichedSong {
  const id = over.id ?? uuid();
  return {
    id,
    title: "Song",
    genre: "pop",
    artistId: uuid(),
    artistUserId: uuid(),
    artistName: "Artist",
    artistSuspended: false,
    status: "published",
    durationMs: 120_000,
    visualizerMode: "bars",
    visualizerIntensity: "standard",
    visualizerPalette: {},
    contentHash: HASH,
    publishedAt: new Date("2026-01-01T00:00:00Z").toISOString(),
    createdAt: new Date("2026-01-01T00:00:00Z").toISOString(),
    difficulties: [diff("easy"), diff("medium"), diff("hard")],
    engagement: emptyEngagement(),
    freeToUnlock: false,
    unlockSource: null,
    coverKey: null,
    previewKey: null,
    previewContentType: null,
    ...over,
  };
}

function eng(over: Partial<EngagementStats>): EngagementStats {
  return { ...emptyEngagement(), ...over };
}

function q(over: Partial<Record<string, unknown>> = {}): CatalogQuery {
  return CatalogQuery.parse(over);
}

const NOW = new Date("2026-02-01T00:00:00Z").getTime();

describe("isPublic (visibility gate)", () => {
  it("hides non-published and suspended-artist songs", () => {
    expect(isPublic(song())).toBe(true);
    expect(isPublic(song({ status: "unpublished" }))).toBe(false);
    expect(isPublic(song({ status: "removed" }))).toBe(false);
    expect(isPublic(song({ status: "processing" }))).toBe(false);
    expect(isPublic(song({ artistSuspended: true }))).toBe(false);
  });
});

describe("matchesSearch (title + artist)", () => {
  const s = song({ title: "Midnight Drive", artistName: "Neon Fox" });
  it("matches on title or artist, case-insensitively", () => {
    expect(matchesSearch(s, "midnight")).toBe(true);
    expect(matchesSearch(s, "NEON")).toBe(true);
    expect(matchesSearch(s, "fox")).toBe(true);
    expect(matchesSearch(s, "polka")).toBe(false);
  });
  it("treats empty/undefined as match-all", () => {
    expect(matchesSearch(s, undefined)).toBe(true);
  });
});

describe("applyFilters", () => {
  const pop = song({ title: "Alpha", genre: "pop", difficulties: [diff("easy")] });
  const rock = song({ title: "Beta", genre: "rock", difficulties: [diff("hard")], freeToUnlock: true });
  const hidden = song({ title: "Gamma", status: "processing" });
  const suspended = song({ title: "Delta", artistSuspended: true });
  const unlocked = song({ title: "Epsilon", unlockSource: "token", difficulties: [diff("easy")] });
  const list = [pop, rock, hidden, suspended, unlocked];

  it("drops non-public songs regardless of other filters", () => {
    const out = applyFilters(list, q());
    expect(out.map((s) => s.title).sort()).toEqual(["Alpha", "Beta", "Epsilon"]);
  });
  it("filters by genre", () => {
    expect(applyFilters(list, q({ genre: "rock" })).map((s) => s.title)).toEqual(["Beta"]);
  });
  it("filters by difficulty availability", () => {
    expect(applyFilters(list, q({ difficulty: "hard" })).map((s) => s.title)).toEqual(["Beta"]);
  });
  it("filters by free_to_unlock true/false", () => {
    expect(applyFilters(list, q({ free_to_unlock: "true" })).map((s) => s.title)).toEqual(["Beta"]);
    expect(applyFilters(list, q({ free_to_unlock: "false" })).map((s) => s.title).sort()).toEqual([
      "Alpha",
      "Epsilon",
    ]);
  });
  it("filters by unlocked true/false", () => {
    expect(applyFilters(list, q({ unlocked: "true" })).map((s) => s.title)).toEqual(["Epsilon"]);
    expect(applyFilters(list, q({ unlocked: "false" })).map((s) => s.title).sort()).toEqual(["Alpha", "Beta"]);
  });
  it("filters by artist_id", () => {
    const out = applyFilters(list, q({ artist_id: pop.artistId }));
    expect(out.map((s) => s.title)).toEqual(["Alpha"]);
  });
});

describe("rankSongs", () => {
  it("newest orders by published_at desc", () => {
    const a = song({ title: "old", publishedAt: new Date("2026-01-01").toISOString() });
    const b = song({ title: "new", publishedAt: new Date("2026-01-20").toISOString() });
    expect(rankSongs([a, b], "newest", NOW).map((s) => s.title)).toEqual(["new", "old"]);
  });
  it("title orders A→Z, artist orders by artist name", () => {
    const a = song({ title: "Zebra", artistName: "Aaron" });
    const b = song({ title: "Apple", artistName: "Zoe" });
    expect(rankSongs([a, b], "title", NOW).map((s) => s.title)).toEqual(["Apple", "Zebra"]);
    expect(rankSongs([a, b], "artist", NOW).map((s) => s.artistName)).toEqual(["Aaron", "Zoe"]);
  });
  it("most_played orders by completed plays desc", () => {
    const a = song({ title: "few", engagement: eng({ completedPlays: 5 }) });
    const b = song({ title: "many", engagement: eng({ completedPlays: 500 }) });
    expect(rankSongs([a, b], "most_played", NOW).map((s) => s.title)).toEqual(["many", "few"]);
  });
  it("popularity ranks more unique players above fewer", () => {
    const a = song({ title: "quiet", engagement: eng({ uniquePlayers: 2, recentPlays: 2 }) });
    const b = song({ title: "loud", engagement: eng({ uniquePlayers: 5000, recentPlays: 5000, completedPlays: 4000, totalPlays: 5000, completionRate: 0.8 }) });
    expect(rankSongs([a, b], "popularity", NOW).map((s) => s.title)).toEqual(["loud", "quiet"]);
  });
  it("trending favors a recent active song over an old equally-played one", () => {
    const old = song({ title: "old", publishedAt: new Date("2025-06-01").toISOString(), engagement: eng({ uniquePlayers: 100, recentPlays: 0 }) });
    const fresh = song({ title: "fresh", publishedAt: new Date("2026-01-28").toISOString(), engagement: eng({ uniquePlayers: 100, recentPlays: 100 }) });
    expect(rankSongs([old, fresh], "trending", NOW).map((s) => s.title)).toEqual(["fresh", "old"]);
  });
  it("is deterministic / stable on an id tiebreak", () => {
    const a = song({ id: uuid(), title: "same" });
    const b = song({ id: uuid(), title: "same" });
    const first = rankSongs([a, b], "title", NOW).map((s) => s.id);
    const second = rankSongs([b, a], "title", NOW).map((s) => s.id);
    expect(first).toEqual(second);
  });
});

describe("pagination (offset cursor)", () => {
  it("round-trips an offset and rejects a bad cursor", () => {
    expect(decodeOffset(encodeOffset(40))).toBe(40);
    expect(decodeOffset(undefined)).toBe(0);
    expect(() => decodeOffset("!!!not-base64!!!")).toThrow();
    expect(() => decodeOffset(Buffer.from("o:-1", "utf8").toString("base64url"))).toThrow();
    expect(() => decodeOffset(Buffer.from("garbage", "utf8").toString("base64url"))).toThrow();
  });
  it("slices and emits a next cursor only when more remain", () => {
    const list = Array.from({ length: 5 }, (_, i) => i);
    const p1 = paginate(list, 0, 2);
    expect(p1.items).toEqual([0, 1]);
    expect(p1.nextCursor).not.toBeNull();
    const p2 = paginate(list, decodeOffset(p1.nextCursor!), 2);
    expect(p2.items).toEqual([2, 3]);
    const p3 = paginate(list, decodeOffset(p2.nextCursor!), 2);
    expect(p3.items).toEqual([4]);
    expect(p3.nextCursor).toBeNull();
  });
});
