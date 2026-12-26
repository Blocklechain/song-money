import { describe, expect, it } from "vitest";
import {
  CatalogListResponse,
  LeaderboardResponse,
  PlayerProfile,
  ShareableResult,
  Uuid,
} from "@songmoney/contracts";
import {
  FIXTURE_CATALOG,
  fixtureLeaderboard,
  fixturePlayer,
  fixturePlayerHandles,
  fixtureShare,
  fixtureShareIds,
  fixtureSongIds,
  uuidFrom,
} from "./fixtures";

describe("fixtures conform to the canonical contracts", () => {
  it("uuidFrom produces valid, deterministic, distinct UUIDs", () => {
    expect(() => Uuid.parse(uuidFrom("a"))).not.toThrow();
    expect(uuidFrom("a")).toBe(uuidFrom("a"));
    expect(uuidFrom("a")).not.toBe(uuidFrom("b"));
  });

  it("catalog parses as CatalogListResponse", () => {
    expect(() => CatalogListResponse.parse(FIXTURE_CATALOG)).not.toThrow();
    expect(FIXTURE_CATALOG.items.length).toBeGreaterThan(0);
  });

  it("every leaderboard scope parses and is ranked densely, highest first", () => {
    const songId = fixtureSongIds()[0]!;
    const boards = [
      fixtureLeaderboard({ scope: "global" }),
      fixtureLeaderboard({ scope: "song", songId }),
      fixtureLeaderboard({ scope: "difficulty", songId, difficulty: "hard" }),
    ];
    for (const board of boards) {
      expect(() => LeaderboardResponse.parse(board)).not.toThrow();
      board.entries.forEach((e, i) => {
        expect(e.rank).toBe(i + 1);
        if (i > 0) expect(e.score).toBeLessThanOrEqual(board.entries[i - 1]!.score);
      });
    }
  });

  it("global/song entries carry song context; difficulty board pins a version", () => {
    const global = fixtureLeaderboard({ scope: "global" });
    expect(global.entries[0]!.song_title).not.toBeNull();
    const songId = fixtureSongIds()[0]!;
    const diff = fixtureLeaderboard({ scope: "difficulty", songId, difficulty: "hard" });
    expect(diff.chart_version).toBe(1);
  });

  it("player profiles parse and expose best entries", () => {
    const handle = fixturePlayerHandles()[0]!;
    const profile = fixturePlayer(handle);
    expect(profile).not.toBeNull();
    expect(() => PlayerProfile.parse(profile)).not.toThrow();
    expect(profile!.best_entries.length).toBeGreaterThan(0);
    expect(fixturePlayer("does-not-exist")).toBeNull();
  });

  it("shareable results parse and round-trip their share path", () => {
    const id = fixtureShareIds()[0]!;
    const share = fixtureShare(id);
    expect(share).not.toBeNull();
    expect(() => ShareableResult.parse(share)).not.toThrow();
    expect(share!.share_path).toBe(`/r/${id}`);
    expect(fixtureShare("missing")).toBeNull();
  });
});
