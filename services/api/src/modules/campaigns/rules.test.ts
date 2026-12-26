/**
 * Phase-6 campaign pure-rule tests (SPEC §11, §23). Server-time status derivation
 * + tracklist/window validation the write paths lean on.
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import { assertTracklistValid, assertWindowValid, effectiveStatus } from "./rules.js";

const T0 = "2026-06-01T00:00:00.000Z";
const T2 = "2026-06-20T00:00:00.000Z";

describe("effectiveStatus", () => {
  it("derives scheduled/active/expired for a published row from the server clock", () => {
    const row = { status: "active", starts_at: T0, ends_at: T2 };
    expect(effectiveStatus(row, new Date("2026-05-01T00:00:00Z"))).toBe("scheduled");
    expect(effectiveStatus(row, new Date("2026-06-10T00:00:00Z"))).toBe("active");
    expect(effectiveStatus(row, new Date("2026-07-01T00:00:00Z"))).toBe("expired");
  });
  it("passes draft/archived through", () => {
    expect(effectiveStatus({ status: "draft", starts_at: T0, ends_at: T2 }, new Date(T0))).toBe("draft");
    expect(effectiveStatus({ status: "archived", starts_at: null, ends_at: null }, new Date(T0))).toBe(
      "archived",
    );
  });
});

describe("assertTracklistValid", () => {
  it("accepts a valid ordered tracklist", () => {
    expect(() =>
      assertTracklistValid([
        { song_id: "a", position: 0 },
        { song_id: "b", position: 1 },
      ]),
    ).not.toThrow();
  });
  it("rejects empty, duplicate positions, and duplicate songs", () => {
    expect(() => assertTracklistValid([])).toThrow(AppError);
    expect(() =>
      assertTracklistValid([
        { song_id: "a", position: 0 },
        { song_id: "b", position: 0 },
      ]),
    ).toThrow(/position/i);
    expect(() =>
      assertTracklistValid([
        { song_id: "a", position: 0 },
        { song_id: "a", position: 1 },
      ]),
    ).toThrow(/song/i);
  });
});

describe("assertWindowValid", () => {
  it("rejects an end before its start", () => {
    expect(() => assertWindowValid(T2, T0)).toThrow(AppError);
    expect(() => assertWindowValid(T0, T2)).not.toThrow();
    expect(() => assertWindowValid(null, null)).not.toThrow();
  });
});
