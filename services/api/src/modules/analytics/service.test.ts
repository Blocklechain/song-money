/**
 * Phase-6 analytics SERVICE tests (SPEC §12, §23) — the per-song / per-campaign
 * breakdown reads wired end to end against a faithful in-memory `AnalyticsStore`
 * fake (no DB, no cloud creds). The fake reproduces the guarantees the real
 * store owns: owner-scoped subject resolution, date-range windowing of the
 * aggregates / play stream, and counts-only outputs (no per-user rows).
 *
 * Covers the task's required behaviours:
 *   - aggregation fold correctness (per-song counts + completion_rate; nested
 *     per-campaign fold);
 *   - difficulty + score distribution + average score from the ACCEPTED score
 *     stream (SPEC §16), flagged plays excluded;
 *   - date-range windowing — only data whose period / timestamp is inside the
 *     requested [from,to] is counted;
 *   - the ownership guard (an artist can read only their OWN analytics) and
 *     no-PII (the acting user id never appears in an artist-facing breakdown).
 */
import { describe, it, expect } from "vitest";
import type {
  AnalyticsMetricKind,
  AnalyticsQuery,
  AnalyticsScope,
  Difficulty,
} from "@songmoney/contracts";
import {
  EVENT_KIND_TO_METRIC,
  type AnalyticsEventKind,
} from "@songmoney/contracts";
import { getCampaignBreakdown, getSongBreakdown, getSummary, getTimeSeries } from "./service.js";
import type {
  AnalyticsStore,
  AggregateRow,
  PlayStatRow,
  ScopeSubject,
  SubjectAggregateRow,
} from "./store.js";

const ARTIST_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ARTIST_B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const SONG_1 = "11111111-1111-4111-8111-111111111111";
const SONG_2 = "22222222-2222-4222-8222-222222222222";
const CAMPAIGN_1 = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
// A real player id — this is PII and must NEVER surface in artist analytics.
const USER_X = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const USER_Y = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";

interface AggSeed {
  scope: AnalyticsScope;
  scope_id: string;
  metric: AnalyticsMetricKind;
  period: string; // YYYY-MM-DD
  value: number;
}
interface PlaySeed {
  song_id: string;
  difficulty: Difficulty;
  score: number;
  created_at: string; // ISO
  flagged: boolean;
  user_id: string; // never exposed
}
interface StartSeed {
  song_id: string | null;
  campaign_id: string | null;
  user_id: string;
  occurred_at: string; // ISO (a play_start)
}
interface EventSeed {
  event_type: AnalyticsEventKind;
  song_id?: string | null;
  campaign_id?: string | null;
  artist_id?: string | null;
  occurred_at: string; // ISO
}

/** Inclusive YYYY-MM-DD window test on a `YYYY-MM-DD` period. */
function inDayRange(period: string, from: string, to: string): boolean {
  return period >= from && period <= to;
}
/** Inclusive window test on an ISO timestamp against a YYYY-MM-DD range. */
function inTsRange(iso: string, from: string, to: string): boolean {
  const day = iso.slice(0, 10);
  return day >= from && day <= to;
}

/**
 * A faithful AnalyticsStore fake. Ownership + range filtering are REAL so the
 * service's owner guard and date windowing are exercised exactly as in prod.
 */
class FakeAnalyticsStore implements AnalyticsStore {
  songArtist = new Map<string, string>(); // song_id → artist_id
  campaignArtist = new Map<string, string>(); // campaign_id → artist_id
  songTitles = new Map<string, string | null>();
  campaignTitles = new Map<string, string | null>();
  campaignTracks = new Map<string, string[]>(); // campaign_id → song_ids
  aggs: AggSeed[] = [];
  plays: PlaySeed[] = [];
  starts: StartSeed[] = [];
  events: EventSeed[] = []; // raw stream (fallback on-the-fly counts)

  seedSong(id: string, artist: string, title: string | null): void {
    this.songArtist.set(id, artist);
    this.songTitles.set(id, title);
  }
  seedCampaign(id: string, artist: string, title: string | null, tracks: string[]): void {
    this.campaignArtist.set(id, artist);
    this.campaignTitles.set(id, title);
    this.campaignTracks.set(id, tracks);
  }

  async resolveScopeArtist(scope: AnalyticsScope, scopeId: string): Promise<string | null> {
    if (scope === "artist") return scopeId;
    if (scope === "song") return this.songArtist.get(scopeId) ?? null;
    return this.campaignArtist.get(scopeId) ?? null;
  }

  async readAggregates(
    _scope: AnalyticsScope,
    _scopeId: string,
    _metrics: AnalyticsMetricKind[] | null,
    _from: string,
    _to: string,
  ): Promise<AggregateRow[]> {
    return []; // summary/timeseries path — not under test here
  }
  async uniqueListeners(scope: AnalyticsScope, scopeId: string, from: string, to: string): Promise<number> {
    const col = scope === "song" ? "song_id" : scope === "campaign" ? "campaign_id" : "artist_id";
    const users = new Set<string>();
    for (const s of this.starts) {
      if ((s as unknown as Record<string, unknown>)[col] === scopeId && inTsRange(s.occurred_at, from, to)) users.add(s.user_id);
    }
    return users.size;
  }
  async runAggregation(): Promise<{ aggregated: number }> {
    return { aggregated: 0 };
  }
  async rawCounts(
    scope: AnalyticsScope,
    scopeId: string,
    metrics: AnalyticsMetricKind[] | null,
    from: string,
    to: string,
  ): Promise<AggregateRow[]> {
    const col = scope === "song" ? "song_id" : scope === "campaign" ? "campaign_id" : "artist_id";
    const want = metrics && metrics.length ? new Set(metrics) : null;
    const counts = new Map<string, number>();
    for (const e of this.events) {
      if ((e as unknown as Record<string, unknown>)[col] !== scopeId) continue;
      if (!inTsRange(e.occurred_at, from, to)) continue;
      const metric = EVENT_KIND_TO_METRIC[e.event_type];
      if (!metric || (want && !want.has(metric))) continue;
      const key = `${metric}\u0000${e.occurred_at.slice(0, 10)}`;
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    return [...counts.entries()].map(([key, value]) => {
      const [metric, period] = key.split("\u0000");
      return { metric: metric as AnalyticsMetricKind, period: period!, value };
    });
  }

  async scopeSongs(scope: AnalyticsScope, scopeId: string): Promise<ScopeSubject[]> {
    let ids: string[];
    if (scope === "song") ids = [scopeId];
    else if (scope === "artist")
      ids = [...this.songArtist.entries()].filter(([, a]) => a === scopeId).map(([s]) => s);
    else ids = this.campaignTracks.get(scopeId) ?? [];
    return ids.map((id) => ({ id, title: this.songTitles.get(id) ?? null }));
  }

  async scopeCampaigns(scope: AnalyticsScope, scopeId: string): Promise<ScopeSubject[]> {
    const ids =
      scope === "campaign"
        ? [scopeId]
        : [...this.campaignArtist.entries()].filter(([, a]) => a === scopeId).map(([c]) => c);
    return ids.map((id) => ({ id, title: this.campaignTitles.get(id) ?? null }));
  }

  async campaignSongIds(campaignId: string): Promise<string[]> {
    return this.campaignTracks.get(campaignId) ?? [];
  }

  async readSongAggregates(songIds: string[], from: string, to: string): Promise<SubjectAggregateRow[]> {
    return this.aggs
      .filter((a) => a.scope === "song" && songIds.includes(a.scope_id) && inDayRange(a.period, from, to))
      .map((a) => ({ subject_id: a.scope_id, metric: a.metric, value: a.value }));
  }
  async readCampaignAggregates(ids: string[], from: string, to: string): Promise<SubjectAggregateRow[]> {
    return this.aggs
      .filter((a) => a.scope === "campaign" && ids.includes(a.scope_id) && inDayRange(a.period, from, to))
      .map((a) => ({ subject_id: a.scope_id, metric: a.metric, value: a.value }));
  }

  async songUniqueListeners(songIds: string[], from: string, to: string): Promise<Map<string, number>> {
    return this.uniqueBy("song_id", songIds, from, to);
  }
  async campaignUniqueListeners(ids: string[], from: string, to: string): Promise<Map<string, number>> {
    return this.uniqueBy("campaign_id", ids, from, to);
  }
  private uniqueBy(col: "song_id" | "campaign_id", ids: string[], from: string, to: string): Map<string, number> {
    const seen = new Map<string, Set<string>>();
    for (const s of this.starts) {
      const subject = s[col];
      if (!subject || !ids.includes(subject) || !inTsRange(s.occurred_at, from, to)) continue;
      let set = seen.get(subject);
      if (!set) seen.set(subject, (set = new Set()));
      set.add(s.user_id);
    }
    const out = new Map<string, number>();
    for (const [k, v] of seen) out.set(k, v.size);
    return out;
  }

  async songPlayStats(songIds: string[], from: string, to: string): Promise<PlayStatRow[]> {
    // Faithful to prod: flagged plays excluded, range windowed, NO user id returned.
    return this.plays
      .filter((p) => songIds.includes(p.song_id) && !p.flagged && inTsRange(p.created_at, from, to))
      .map((p) => ({ song_id: p.song_id, difficulty: p.difficulty, score: p.score }));
  }
}

const RANGE = { from: "2026-06-01", to: "2026-06-30", granularity: "day" as const };
function songQuery(scope: AnalyticsScope, scopeId: string): AnalyticsQuery {
  return { scope, scope_id: scopeId, range: RANGE };
}

describe("getSongBreakdown — aggregation fold + distributions (SPEC §12)", () => {
  function seeded(): FakeAnalyticsStore {
    const s = new FakeAnalyticsStore();
    s.seedSong(SONG_1, ARTIST_A, "First");
    s.seedSong(SONG_2, ARTIST_A, "Second");
    // SONG_1 aggregates (in range).
    s.aggs.push(
      { scope: "song", scope_id: SONG_1, metric: "gameplay_starts", period: "2026-06-10", value: 8 },
      { scope: "song", scope_id: SONG_1, metric: "gameplay_starts", period: "2026-06-11", value: 2 },
      { scope: "song", scope_id: SONG_1, metric: "completed_plays", period: "2026-06-10", value: 5 },
      { scope: "song", scope_id: SONG_1, metric: "unlocks", period: "2026-06-10", value: 3 },
      // OUT OF RANGE — must be excluded by windowing.
      { scope: "song", scope_id: SONG_1, metric: "gameplay_starts", period: "2026-07-01", value: 999 },
    );
    // SONG_1 accepted plays (+ one flagged, excluded) + one out-of-range.
    s.plays.push(
      { song_id: SONG_1, difficulty: "hard", score: 900_000, created_at: "2026-06-10T10:00:00Z", flagged: false, user_id: USER_X },
      { song_id: SONG_1, difficulty: "hard", score: 850_000, created_at: "2026-06-11T10:00:00Z", flagged: false, user_id: USER_Y },
      { song_id: SONG_1, difficulty: "easy", score: 300_000, created_at: "2026-06-11T11:00:00Z", flagged: false, user_id: USER_X },
      { song_id: SONG_1, difficulty: "hard", score: 10, created_at: "2026-06-11T12:00:00Z", flagged: true, user_id: USER_X },
      { song_id: SONG_1, difficulty: "hard", score: 1, created_at: "2026-07-05T12:00:00Z", flagged: false, user_id: USER_X },
    );
    // play_start events → unique listeners (two distinct users in range).
    s.starts.push(
      { song_id: SONG_1, campaign_id: null, user_id: USER_X, occurred_at: "2026-06-10T09:00:00Z" },
      { song_id: SONG_1, campaign_id: null, user_id: USER_X, occurred_at: "2026-06-10T09:05:00Z" },
      { song_id: SONG_1, campaign_id: null, user_id: USER_Y, occurred_at: "2026-06-11T09:00:00Z" },
      { song_id: SONG_1, campaign_id: null, user_id: USER_Y, occurred_at: "2026-07-02T09:00:00Z" }, // out of range
    );
    return s;
  }

  it("folds per-song counts, derives completion_rate, and windows the range", async () => {
    const store = seeded();
    const res = await getSongBreakdown(ARTIST_A, songQuery("artist", ARTIST_A), new Date("2026-07-10T00:00:00Z"), store);
    expect(res.songs).toHaveLength(2);
    const one = res.songs.find((r) => r.song_id === SONG_1)!;
    expect(one.gameplay_starts).toBe(10); // 8 + 2 (the 999 in July is excluded)
    expect(one.completed_plays).toBe(5);
    expect(one.unlocks).toBe(3);
    expect(one.completion_rate).toBe(0.5); // 5 / 10
    expect(one.unique_listeners).toBe(2); // USER_X + USER_Y in range (July start excluded)
    // Empty song still appears with zeroes.
    const two = res.songs.find((r) => r.song_id === SONG_2)!;
    expect(two.gameplay_starts).toBe(0);
    expect(two.completion_rate).toBe(0);
  });

  it("derives difficulty + score distributions + average from ACCEPTED plays only", async () => {
    const store = seeded();
    const res = await getSongBreakdown(ARTIST_A, songQuery("song", SONG_1), new Date(), store);
    const one = res.songs[0]!;
    // Flagged + out-of-range plays excluded → 2 hard, 1 easy.
    expect(one.difficulty_distribution).toEqual({ easy: 1, medium: 0, hard: 2 });
    // Average of 900k, 850k, 300k = 683,333 (rounded).
    expect(one.average_score).toBe(Math.round((900_000 + 850_000 + 300_000) / 3));
    // Score bands: 300k → band 1 (200k–399k); 850k,900k → band 4 (800k–999k).
    const bandCounts = Object.fromEntries(one.score_distribution.map((b) => [b.bucket, b.count]));
    expect(bandCounts["200,000–399,999"]).toBe(1);
    expect(bandCounts["800,000–999,999"]).toBe(2);
  });

  it("never leaks a player id into an artist-facing breakdown (no PII — SPEC §12)", async () => {
    const store = seeded();
    const res = await getSongBreakdown(ARTIST_A, songQuery("song", SONG_1), new Date(), store);
    const serialized = JSON.stringify(res);
    expect(serialized).not.toContain(USER_X);
    expect(serialized).not.toContain(USER_Y);
  });
});

describe("getSongBreakdown / getCampaignBreakdown — ownership guard (SPEC §12)", () => {
  it("forbids reading another artist's song analytics", async () => {
    const store = new FakeAnalyticsStore();
    store.seedSong(SONG_1, ARTIST_A, "First");
    await expect(getSongBreakdown(ARTIST_B, songQuery("song", SONG_1), new Date(), store)).rejects.toMatchObject({
      code: "forbidden",
    });
  });

  it("404s a missing subject", async () => {
    const store = new FakeAnalyticsStore();
    await expect(getSongBreakdown(ARTIST_A, songQuery("song", SONG_1), new Date(), store)).rejects.toMatchObject({
      code: "not_found",
    });
  });

  it("forbids reading another artist's campaign analytics", async () => {
    const store = new FakeAnalyticsStore();
    store.seedCampaign(CAMPAIGN_1, ARTIST_A, "Promo", []);
    await expect(
      getCampaignBreakdown(ARTIST_B, songQuery("campaign", CAMPAIGN_1), new Date(), store),
    ).rejects.toMatchObject({ code: "forbidden" });
  });
});

describe("getCampaignBreakdown — campaign fold + nested per-song (SPEC §12)", () => {
  it("folds campaign-level counts and nests the tracklist's per-song breakdown", async () => {
    const store = new FakeAnalyticsStore();
    store.seedSong(SONG_1, ARTIST_A, "First");
    store.seedSong(SONG_2, ARTIST_A, "Second");
    store.seedCampaign(CAMPAIGN_1, ARTIST_A, "Summer Promo", [SONG_1, SONG_2]);
    store.aggs.push(
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "impressions", period: "2026-06-05", value: 40 },
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "page_views", period: "2026-06-05", value: 12 },
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "gameplay_starts", period: "2026-06-05", value: 20 },
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "completed_plays", period: "2026-06-05", value: 15 },
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "campaign_participation", period: "2026-06-05", value: 7 },
      { scope: "campaign", scope_id: CAMPAIGN_1, metric: "spotify_link_clicks", period: "2026-06-05", value: 4 },
      { scope: "song", scope_id: SONG_1, metric: "gameplay_starts", period: "2026-06-05", value: 12 },
      { scope: "song", scope_id: SONG_1, metric: "completed_plays", period: "2026-06-05", value: 9 },
    );
    store.starts.push({ song_id: null, campaign_id: CAMPAIGN_1, user_id: USER_X, occurred_at: "2026-06-05T09:00:00Z" });

    const res = await getCampaignBreakdown(ARTIST_A, songQuery("campaign", CAMPAIGN_1), new Date(), store);
    expect(res.campaigns).toHaveLength(1);
    const c = res.campaigns[0]!;
    expect(c.title).toBe("Summer Promo");
    expect(c.impressions).toBe(40);
    expect(c.page_views).toBe(12);
    expect(c.gameplay_starts).toBe(20);
    expect(c.completed_plays).toBe(15);
    expect(c.completion_rate).toBe(0.75); // 15 / 20
    expect(c.participation).toBe(7);
    expect(c.spotify_link_clicks).toBe(4);
    expect(c.unique_listeners).toBe(1);
    // Nested per-song breakdown of the tracklist (ordered).
    expect(c.songs).toHaveLength(2);
    expect(c.songs[0]!.song_id).toBe(SONG_1);
    expect(c.songs[0]!.gameplay_starts).toBe(12);
    expect(c.songs[0]!.completed_plays).toBe(9);
  });
});

describe("getSummary / getTimeSeries — correctness WITHOUT an aggregation run (SPEC §12, §20)", () => {
  // Proves the read path does NOT silently return zero when the async roll-up
  // (`aggregate_analytics`) has never run: with EMPTY analytics_aggregates and a
  // seeded raw event stream, headline counts fold on the fly from the raw events.
  function rawOnly(): FakeAnalyticsStore {
    const s = new FakeAnalyticsStore();
    s.seedSong(SONG_1, ARTIST_A, "First");
    // NOTE: s.aggs stays EMPTY → readAggregates returns [] → the service must
    // fall back to rawCounts over s.events.
    s.events.push(
      { event_type: "impression", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-06-10T10:00:00Z" },
      { event_type: "impression", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-06-10T11:00:00Z" },
      { event_type: "unlock", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-06-11T10:00:00Z" },
      { event_type: "play_start", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-06-11T10:00:00Z" },
      { event_type: "play_complete", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-06-11T10:05:00Z" },
      // Out of range — must be excluded.
      { event_type: "impression", song_id: SONG_1, artist_id: ARTIST_A, occurred_at: "2026-07-01T10:00:00Z" },
    );
    return s;
  }

  it("summary folds counts from the raw stream when aggregates are absent", async () => {
    const store = rawOnly();
    const res = await getSummary(songQuery("song", SONG_1), ARTIST_A, new Date("2026-07-10T00:00:00Z"), store);
    expect(res.summary.metrics.impressions).toBe(2);
    expect(res.summary.metrics.unlocks).toBe(1);
    expect(res.summary.metrics.gameplay_starts).toBe(1);
    expect(res.summary.metrics.completed_plays).toBe(1);
    expect(res.summary.metrics.completion_rate).toBe(1); // 1 / 1
  });

  it("time series folds per-day points from the raw stream when aggregates are absent", async () => {
    const store = rawOnly();
    const res = await getTimeSeries(
      {
        scope: "song",
        scope_id: SONG_1,
        range: { from: "2026-06-01", to: "2026-06-30", granularity: "day" },
        metrics: ["impressions"],
      },
      ARTIST_A,
      new Date("2026-07-10T00:00:00Z"),
      store,
    );
    const impressions = res.series.find((x) => x.metric === "impressions")!;
    const nonZero = impressions.points.filter((p) => p.value > 0);
    expect(nonZero).toEqual([{ period: "2026-06-10", value: 2 }]);
  });
});
