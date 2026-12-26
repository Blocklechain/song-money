/**
 * Session-binding tests (SPEC §23 — song/difficulty + chart-version binding).
 * Pure: no DB. Locks the stale-version rejection central to competitive
 * integrity (a player is never scored against a chart version they did not play).
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import type { RankedSessionStart } from "@songmoney/contracts";
import { bindStart } from "./binding.js";
import type { CurrentChart } from "./store.js";

const USER = "00000000-0000-4000-8000-000000000001";
const SONG = "11111111-1111-4111-8111-111111111111";

const req: RankedSessionStart = { song_id: SONG, difficulty: "hard", chart_version: 3 };
const current: CurrentChart = {
  chart_id: "22222222-2222-4222-8222-222222222222",
  chart_version: 3,
  content_hash: "a".repeat(64),
  note_count: 100,
  max_score: 1_000_000,
};

describe("bindStart (SPEC §16)", () => {
  it("binds to the current chart and pins its id", () => {
    const seed = bindStart(USER, req, current);
    expect(seed).toEqual({ user_id: USER, song_id: SONG, chart_id: current.chart_id, difficulty: "hard" });
  });

  it("404s when there is no published chart", () => {
    expect(() => bindStart(USER, req, null)).toThrow(AppError);
    try {
      bindStart(USER, req, null);
    } catch (e) {
      expect((e as AppError).code).toBe("not_found");
    }
  });

  it("409s when the client chart version is stale", () => {
    const stale = { ...req, chart_version: 2 };
    try {
      bindStart(USER, stale, current);
      throw new Error("expected conflict");
    } catch (e) {
      expect(e).toBeInstanceOf(AppError);
      expect((e as AppError).code).toBe("conflict");
    }
  });
});
