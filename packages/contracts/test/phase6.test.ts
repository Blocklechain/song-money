/**
 * Phase-6 campaign + analytics CONTRACT tests (SPEC §11, §12, §23). Locks the
 * pure, shared helpers the server and the portal/game clients both mirror — the
 * server-time status derivation (campaigns auto-activate/expire by server time)
 * and the analytics aggregation fold (so the async job and any client recompute
 * never disagree) — plus the new zod shapes' round-trip defaults.
 */
import { describe, it, expect } from "vitest";
import {
  ANALYTICS_EVENT_KINDS,
  AdvancedCampaignInput,
  AnalyticsEventInput,
  Campaign,
  CampaignStatus,
  EVENT_KIND_TO_METRIC,
  FreeUnlockWindow,
  QuickCampaignInput,
  campaignStatusFromServerTime,
  completionRate,
  foldEventsToAggregate,
  isCampaignPublic,
  isFreeUnlockOpen,
} from "../src/index.js";

const T0 = "2026-06-01T00:00:00.000Z";
const T1 = "2026-06-10T00:00:00.000Z";
const T2 = "2026-06-20T00:00:00.000Z";

describe("campaignStatusFromServerTime (SPEC §11 auto-activate/expire)", () => {
  it("passes draft and archived through unchanged", () => {
    const now = new Date(T1);
    expect(
      campaignStatusFromServerTime({ status: "draft", starts_at: T0, ends_at: T2, now }),
    ).toBe("draft");
    expect(
      campaignStatusFromServerTime({ status: "archived", starts_at: T0, ends_at: T2, now }),
    ).toBe("archived");
  });

  it("derives scheduled → active → expired from the window for published rows", () => {
    const base = { status: "active" as CampaignStatus, starts_at: T0, ends_at: T2 };
    // before the window
    expect(campaignStatusFromServerTime({ ...base, now: new Date("2026-05-01T00:00:00Z") })).toBe(
      "scheduled",
    );
    // inside the window
    expect(campaignStatusFromServerTime({ ...base, now: new Date(T1) })).toBe("active");
    // after the window (end is exclusive)
    expect(campaignStatusFromServerTime({ ...base, now: new Date(T2) })).toBe("expired");
    expect(campaignStatusFromServerTime({ ...base, now: new Date("2026-07-01T00:00:00Z") })).toBe(
      "expired",
    );
  });

  it("is active immediately with no start and never expires with no end", () => {
    const now = new Date(T1);
    expect(
      campaignStatusFromServerTime({ status: "scheduled", starts_at: null, ends_at: null, now }),
    ).toBe("active");
    expect(
      campaignStatusFromServerTime({ status: "active", starts_at: T0, ends_at: null, now }),
    ).toBe("active");
  });

  it("marks only active/expired as public", () => {
    expect(isCampaignPublic("active")).toBe(true);
    expect(isCampaignPublic("expired")).toBe(true);
    expect(isCampaignPublic("draft")).toBe(false);
    expect(isCampaignPublic("scheduled")).toBe(false);
    expect(isCampaignPublic("archived")).toBe(false);
  });
});

describe("isFreeUnlockOpen (SPEC §11 free-unlock window)", () => {
  it("respects the bounds, both nullable", () => {
    const win = FreeUnlockWindow.parse({ starts_at: T0, ends_at: T2 });
    expect(isFreeUnlockOpen(win, new Date("2026-05-01T00:00:00Z"))).toBe(false);
    expect(isFreeUnlockOpen(win, new Date(T1))).toBe(true);
    expect(isFreeUnlockOpen(win, new Date(T2))).toBe(false);
    expect(isFreeUnlockOpen(FreeUnlockWindow.parse({}), new Date(T1))).toBe(true);
  });
});

describe("analytics aggregation fold (SPEC §12, §17 no-drift)", () => {
  it("maps every event kind to a count metric except none left unmapped", () => {
    for (const kind of ANALYTICS_EVENT_KINDS) {
      expect(EVENT_KIND_TO_METRIC[kind]).toBeTruthy();
    }
  });

  it("folds raw events into per-metric per-UTC-day counts", () => {
    const folded = foldEventsToAggregate([
      { event_type: "play_start", occurred_at: "2026-06-01T10:00:00Z" },
      { event_type: "play_start", occurred_at: "2026-06-01T23:59:59Z" },
      { event_type: "play_complete", occurred_at: "2026-06-01T10:05:00Z" },
      { event_type: "play_start", occurred_at: "2026-06-02T00:00:01Z" },
    ]);
    expect(folded.get("gameplay_starts\u00002026-06-01")).toBe(2);
    expect(folded.get("completed_plays\u00002026-06-01")).toBe(1);
    expect(folded.get("gameplay_starts\u00002026-06-02")).toBe(1);
  });

  it("completionRate is bounded and guards divide-by-zero", () => {
    expect(completionRate(0, 0)).toBe(0);
    expect(completionRate(5, 10)).toBe(0.5);
    expect(completionRate(20, 10)).toBe(1); // clamped
  });
});

describe("phase-6 zod shapes round-trip with defaults", () => {
  it("QuickCampaignInput applies defaults", () => {
    const q = QuickCampaignInput.parse({ title: "Summer EP", song_ids: [crypto.randomUUID()] });
    expect(q.publish_mode).toBe("draft");
    expect(q.free_unlock_all).toBe(false);
    expect(q.free_unlock_window).toEqual({ starts_at: null, ends_at: null });
  });

  it("AdvancedCampaignInput requires at least one song", () => {
    expect(() => AdvancedCampaignInput.parse({ title: "x", songs: [] })).toThrow();
  });

  it("AnalyticsEventInput never carries a count and defaults subject ids to null", () => {
    const e = AnalyticsEventInput.parse({ kind: "spotify_link_click" });
    expect(e.song_id).toBeNull();
    expect(e.props).toEqual({});
    expect("value" in e).toBe(false);
    expect("count" in e).toBe(false);
  });

  it("Campaign parses a full record", () => {
    const now = new Date(T1).toISOString();
    const c = Campaign.parse({
      id: crypto.randomUUID(),
      artist_id: crypto.randomUUID(),
      title: "Album Launch",
      visualizer: { mode: null, intensity: null, palette: null },
      free_unlock_window: { starts_at: null, ends_at: null },
      status: "active",
      created_at: now,
      updated_at: now,
    });
    expect(c.featured).toBe(false);
    expect(c.description).toBeNull();
  });
});
