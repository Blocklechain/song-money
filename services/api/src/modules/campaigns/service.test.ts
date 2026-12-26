/**
 * CAMPAIGN SERVICE tests (SPEC §11, §23) over an in-memory `CampaignStore` fake
 * — no DB. Covers the ownership + rights guard (a campaign may only list songs
 * the artist owns and published), the create/publish path producing the correct
 * SERVER-derived effective status at explicit boundary times (never Date.now),
 * the schedule patch preserving the tracklist + archive terminality, and the
 * campaign-scoped leaderboard reusing per-song scoring across the tracklist.
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import type { LeaderboardEntry } from "@songmoney/contracts";
import {
  createAdvancedCampaign,
  createQuickCampaign,
  getCampaignDetail,
  getCampaignLeaderboard,
  listPublicCampaigns,
  requestFeaturedPlacement,
  updateCampaignSchedule,
} from "./service.js";
import type { CampaignLeaderboardDeps } from "./leaderboard.js";
import type { CampaignRow, CampaignStore, PublishCampaignInput } from "./store.js";

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ARTIST = uuid(1);
const OTHER_ARTIST = uuid(2);
const SONG_A = uuid(10);
const SONG_B = uuid(11);
const UNOWNED = uuid(12); // owned by someone else / unpublished

const at = (iso: string) => new Date(iso);

interface Fake {
  store: CampaignStore;
  rows: Map<string, CampaignRow>;
  songsByCampaign: Map<string, PublishCampaignInput["songs"]>;
  goalsByCampaign: Map<string, PublishCampaignInput["goals"]>;
}

/** A fake store seeded with the two published songs the artist owns. */
function makeStore(owned: string[] = [SONG_A, SONG_B]): Fake {
  const rows = new Map<string, CampaignRow>();
  const songsByCampaign = new Map<string, PublishCampaignInput["songs"]>();
  const goalsByCampaign = new Map<string, PublishCampaignInput["goals"]>();
  let seq = 100;

  const store: CampaignStore = {
    async listPublicCampaigns() {
      return { rows: [], nextCursor: null };
    },
    async listArtistCampaigns() {
      return { rows: [], nextCursor: null };
    },
    async getCampaign(id) {
      return rows.get(id) ?? null;
    },
    async trackCount(id) {
      return (songsByCampaign.get(id) ?? []).length;
    },
    async getCampaignSongs(id) {
      return (songsByCampaign.get(id) ?? []).map((s) => ({
        campaign_id: id,
        song_id: s.song_id,
        position: s.position,
        free_unlock: s.free_unlock,
        visualizer_override: (s.visualizer_override as never) ?? null,
      }));
    },
    async getCampaignGoals(id) {
      return (goalsByCampaign.get(id) ?? []).map((g, i) => ({
        id: uuid(900 + i),
        campaign_id: id,
        kind: g.kind as never,
        params: g.params,
        reward_badge: g.reward_badge,
      }));
    },
    async getFeaturedRequest(id) {
      const r = rows.get(id);
      const featured = (store as unknown as { _featured?: Set<string> })._featured;
      if (!r || !featured?.has(id)) return null;
      return {
        id: uuid(500),
        campaign_id: id,
        artist_id: r.artist_id,
        status: "pending",
        note: null,
        decision_note: null,
        requested_at: "2026-06-01T00:00:00.000Z",
        decided_at: null,
        decided_by: null,
      };
    },
    async ownedPublishedSongIds(artistId, songIds) {
      if (artistId !== ARTIST) return new Set();
      return new Set(songIds.filter((s) => owned.includes(s)));
    },
    async freeUnlockCandidatesForSong() {
      return [];
    },
    async publishCampaign(input) {
      const id = input.campaign_id ?? uuid(seq++);
      const now = "2026-06-05T00:00:00.000Z";
      const prev = rows.get(id);
      const row: CampaignRow = {
        id,
        artist_id: input.artist_id,
        title: input.title,
        description: input.description,
        cover_asset_id: input.cover_asset_id,
        starts_at: input.starts_at,
        ends_at: input.ends_at,
        visualizer_mode: input.visualizer_mode,
        visualizer_intensity: input.visualizer_intensity,
        visualizer_palette: input.visualizer_palette,
        free_unlock_starts_at: input.free_unlock_starts_at,
        free_unlock_ends_at: input.free_unlock_ends_at,
        featured: prev?.featured ?? false,
        moderation_hidden: prev?.moderation_hidden ?? false,
        status: input.status,
        created_at: prev?.created_at ?? now,
        updated_at: now,
      };
      rows.set(id, row);
      songsByCampaign.set(id, input.songs);
      goalsByCampaign.set(id, input.goals);
      if (input.request_featured) {
        const self = store as unknown as { _featured?: Set<string> };
        self._featured = self._featured ?? new Set();
        self._featured.add(id);
      }
      return row;
    },
    async sweepStatuses() {
      return { updated: 0 };
    },
    async requestFeatured(campaignId, artistId) {
      return {
        id: uuid(501),
        campaign_id: campaignId,
        artist_id: artistId,
        status: "pending",
        note: null,
        decision_note: null,
        requested_at: "2026-06-01T00:00:00.000Z",
        decided_at: null,
        decided_by: null,
      };
    },
  };
  return { store, rows, songsByCampaign, goalsByCampaign };
}

const quickBody = (over: Partial<Parameters<typeof createQuickCampaign>[1]> = {}) => ({
  title: "Neon EP",
  song_ids: [SONG_A, SONG_B],
  cover_asset_id: null,
  starts_at: null,
  ends_at: null,
  visualizer_mode: null,
  visualizer_intensity: null,
  visualizer_palette: null,
  free_unlock_all: false,
  free_unlock_window: { starts_at: null, ends_at: null },
  publish_mode: "draft" as const,
  ...over,
});

describe("createQuickCampaign — ownership + rights guard", () => {
  it("rejects a song the artist does not own/publish (validation_failed, names it)", async () => {
    const { store } = makeStore();
    await expect(
      createQuickCampaign(ARTIST, quickBody({ song_ids: [SONG_A, UNOWNED] }), at("2026-06-05T00:00:00Z"), store),
    ).rejects.toMatchObject({ code: "validation_failed", details: { song_ids: [UNOWNED] } });
  });

  it("rejects ALL songs when the caller is not the owning artist", async () => {
    const { store } = makeStore();
    await expect(
      createQuickCampaign(OTHER_ARTIST, quickBody(), at("2026-06-05T00:00:00Z"), store),
    ).rejects.toBeInstanceOf(AppError);
  });

  it("publishes when every song is owned + published", async () => {
    const { store, songsByCampaign } = makeStore();
    const res = await createQuickCampaign(
      ARTIST,
      quickBody({ free_unlock_all: true }),
      at("2026-06-05T00:00:00Z"),
      store,
    );
    expect(res.campaign.artist_id).toBe(ARTIST);
    // free_unlock_all applied to every selected song
    const stored = songsByCampaign.get(res.campaign.id)!;
    expect(stored.every((s) => s.free_unlock)).toBe(true);
    expect(stored.map((s) => s.position)).toEqual([0, 1]);
  });
});

describe("createQuickCampaign — server-derived effective status at boundaries", () => {
  it("draft mode stores + reports draft", async () => {
    const { store } = makeStore();
    const res = await createQuickCampaign(ARTIST, quickBody({ publish_mode: "draft" }), at("2026-06-05T00:00:00Z"), store);
    expect(res.campaign.status).toBe("draft");
    expect(res.effective_status).toBe("draft");
  });

  it("publish mode stores 'active' but derives 'scheduled' before the window opens", async () => {
    const { store } = makeStore();
    const res = await createQuickCampaign(
      ARTIST,
      quickBody({ publish_mode: "publish", starts_at: "2026-06-10T00:00:00.000Z", ends_at: "2026-06-20T00:00:00.000Z" }),
      at("2026-06-05T00:00:00.000Z"),
      store,
    );
    expect(res.campaign.status).toBe("active"); // stored lifecycle
    expect(res.effective_status).toBe("scheduled"); // derived at the server clock
  });

  it("derives 'active' exactly at starts_at and 'expired' exactly at ends_at", async () => {
    const start = "2026-06-10T00:00:00.000Z";
    const end = "2026-06-20T00:00:00.000Z";
    const body = quickBody({ publish_mode: "publish", starts_at: start, ends_at: end });
    expect((await createQuickCampaign(ARTIST, body, at(start), makeStore().store)).effective_status).toBe("active");
    expect((await createQuickCampaign(ARTIST, body, at(end), makeStore().store)).effective_status).toBe("expired");
  });

  it("rejects a window whose end precedes its start", async () => {
    const { store } = makeStore();
    await expect(
      createQuickCampaign(
        ARTIST,
        quickBody({ publish_mode: "publish", starts_at: "2026-06-20T00:00:00Z", ends_at: "2026-06-10T00:00:00Z" }),
        at("2026-06-05T00:00:00Z"),
        store,
      ),
    ).rejects.toMatchObject({ code: "validation_failed" });
  });
});

describe("updateCampaignSchedule — ownership, preservation, archive terminality", () => {
  async function seedCampaign(fake: Fake) {
    return createAdvancedCampaign(
      ARTIST,
      {
        title: "Neon EP",
        description: "d",
        cover_asset_id: null,
        starts_at: null,
        ends_at: null,
        songs: [
          { song_id: SONG_A, position: 0, free_unlock: false, visualizer_override: null },
          { song_id: SONG_B, position: 1, free_unlock: true, visualizer_override: null },
        ],
        visualizer: { mode: null, intensity: null, palette: null },
        free_unlock_window: { starts_at: null, ends_at: null },
        goals: [{ kind: "full_combo", params: {}, reward_badge: "fc" }],
        request_featured: false,
        featured_request_note: null,
        publish_mode: "publish",
      },
      at("2026-06-05T00:00:00Z"),
      fake.store,
    );
  }

  it("preserves the tracklist + goals when only the schedule changes", async () => {
    const fake = makeStore();
    const created = await seedCampaign(fake);
    await updateCampaignSchedule(
      ARTIST,
      created.campaign.id,
      { ends_at: "2026-07-01T00:00:00.000Z" },
      at("2026-06-06T00:00:00Z"),
      fake.store,
    );
    expect(fake.songsByCampaign.get(created.campaign.id)!.map((s) => s.song_id)).toEqual([SONG_A, SONG_B]);
    expect(fake.goalsByCampaign.get(created.campaign.id)!).toHaveLength(1);
    expect(fake.rows.get(created.campaign.id)!.ends_at).toBe("2026-07-01T00:00:00.000Z");
  });

  it("refuses to edit another artist's campaign (404, no leak)", async () => {
    const fake = makeStore();
    const created = await seedCampaign(fake);
    await expect(
      updateCampaignSchedule(OTHER_ARTIST, created.campaign.id, { archive: true }, at("2026-06-06T00:00:00Z"), fake.store),
    ).rejects.toMatchObject({ code: "not_found" });
  });

  it("archives, then refuses any further change (read-only history)", async () => {
    const fake = makeStore();
    const created = await seedCampaign(fake);
    const archived = await updateCampaignSchedule(
      ARTIST,
      created.campaign.id,
      { archive: true },
      at("2026-06-06T00:00:00Z"),
      fake.store,
    );
    expect(archived.campaign.status).toBe("archived");
    expect(archived.effective_status).toBe("archived");
    await expect(
      updateCampaignSchedule(ARTIST, created.campaign.id, { publish_mode: "publish" }, at("2026-06-07T00:00:00Z"), fake.store),
    ).rejects.toMatchObject({ code: "conflict" });
  });
});

describe("requestFeaturedPlacement — ownership", () => {
  it("files a request for an owned campaign", async () => {
    const fake = makeStore();
    const created = await createQuickCampaign(ARTIST, quickBody(), at("2026-06-05T00:00:00Z"), fake.store);
    const req = await requestFeaturedPlacement(ARTIST, created.campaign.id, "please feature", fake.store);
    expect(req.status).toBe("pending");
    expect(req.campaign_id).toBe(created.campaign.id);
  });
  it("404s for a campaign the caller does not own", async () => {
    const fake = makeStore();
    const created = await createQuickCampaign(ARTIST, quickBody(), at("2026-06-05T00:00:00Z"), fake.store);
    await expect(requestFeaturedPlacement(OTHER_ARTIST, created.campaign.id, null, fake.store)).rejects.toMatchObject({
      code: "not_found",
    });
  });
});

describe("getCampaignLeaderboard — scoped to the campaign's songs, scoring reused", () => {
  function entry(user: number, song: string, score: number): LeaderboardEntry {
    return {
      rank: 1,
      user_id: uuid(user),
      handle: `p${user}`,
      score,
      accuracy: 0.9,
      grade: "A",
      max_combo: 100,
      full_combo: false,
      perfect_play: false,
      achieved_at: "2026-06-06T00:00:00.000Z",
      song_id: song,
      song_title: song === SONG_A ? "A" : "B",
      difficulty: "hard",
    };
  }

  it("keeps each player's best across the tracklist and ranks desc", async () => {
    const fake = makeStore();
    const created = await createQuickCampaign(
      ARTIST,
      quickBody({ publish_mode: "publish" }),
      at("2026-06-05T00:00:00Z"),
      fake.store,
    );
    const deps: CampaignLeaderboardDeps = {
      async songBoard(songId) {
        if (songId === SONG_A) return [entry(1, SONG_A, 500_000), entry(2, SONG_A, 900_000)];
        return [entry(1, SONG_B, 800_000), entry(3, SONG_B, 400_000)];
      },
    };
    const board = await getCampaignLeaderboard(
      created.campaign.id,
      ARTIST,
      50,
      null,
      at("2026-06-05T00:00:00Z"),
      fake.store,
      deps,
    );
    // player1 best = 800k (song B), player2 = 900k, player3 = 400k → 900,800,400
    expect(board.entries.map((e) => [e.user_id, e.score, e.rank])).toEqual([
      [uuid(2), 900_000, 1],
      [uuid(1), 800_000, 2],
      [uuid(3), 400_000, 3],
    ]);
    expect(board.total).toBe(3);
  });

  it("404s a non-public campaign to a non-owner", async () => {
    const fake = makeStore();
    const created = await createQuickCampaign(ARTIST, quickBody({ publish_mode: "draft" }), at("2026-06-05T00:00:00Z"), fake.store);
    await expect(
      getCampaignLeaderboard(created.campaign.id, OTHER_ARTIST, 50, null, at("2026-06-05T00:00:00Z"), fake.store, {
        async songBoard() {
          return [];
        },
      }),
    ).rejects.toMatchObject({ code: "not_found" });
  });
});

describe("public discovery uses EFFECTIVE server-time status — no scheduled-campaign leak (SPEC §11)", () => {
  // A campaign PUBLISHED with a future starts_at: its stored lifecycle is 'active'
  // (publish_mode=publish), but effectively it is 'scheduled' until the window
  // opens. Correctness must come from the server clock, NOT the stored column (the
  // sweep may not have run). Build a store whose coarse pre-filter returns the row
  // exactly as the real store's `where status in ('active','expired')` would.
  const CAMP = uuid(700);
  const NOW = at("2026-06-05T00:00:00.000Z"); // before the window opens
  function scheduledRow(): CampaignRow {
    return {
      id: CAMP,
      artist_id: ARTIST,
      title: "Future Drop",
      description: null,
      cover_asset_id: null,
      starts_at: "2026-06-10T00:00:00.000Z", // future vs NOW
      ends_at: "2026-06-20T00:00:00.000Z",
      visualizer_mode: null,
      visualizer_intensity: null,
      visualizer_palette: null,
      free_unlock_starts_at: null,
      free_unlock_ends_at: null,
      featured: false,
      moderation_hidden: false,
      status: "active", // stored lifecycle (publish); NOT yet swept to 'scheduled'
      created_at: "2026-06-01T00:00:00.000Z",
      updated_at: "2026-06-01T00:00:00.000Z",
    };
  }
  let swept = 0;
  function store(): CampaignStore {
    const row = scheduledRow();
    const base = makeStore().store;
    return {
      ...base,
      async listPublicCampaigns() {
        // Coarse pre-filter includes stored-'active' rows (like the real store).
        return { rows: [row], nextCursor: null };
      },
      async getCampaign(id) {
        return id === CAMP ? row : null;
      },
      async trackCount() {
        return 2;
      },
      async sweepStatuses() {
        swept += 1;
        return { updated: 0 };
      },
    };
  }

  it("does NOT return a future-start campaign from public discovery", async () => {
    swept = 0;
    const res = await listPublicCampaigns(50, null, NOW, store());
    expect(res.items).toHaveLength(0); // effectively 'scheduled' → excluded
    expect(swept).toBeGreaterThan(0); // lazy sweep piggy-backed (optimization)
  });

  it("404s a scheduled campaign to a non-owner", async () => {
    await expect(getCampaignDetail(CAMP, OTHER_ARTIST, NOW, store())).rejects.toMatchObject({
      code: "not_found",
    });
  });

  it("shows a scheduled campaign to its OWNER as 'scheduled'", async () => {
    const detail = await getCampaignDetail(CAMP, ARTIST, NOW, store());
    expect(detail.effective_status).toBe("scheduled");
    expect(detail.campaign.id).toBe(CAMP);
  });

  it("DOES return the same campaign once its window has opened (effective 'active')", async () => {
    const res = await listPublicCampaigns(50, null, at("2026-06-12T00:00:00.000Z"), store());
    expect(res.items.map((i) => i.id)).toEqual([CAMP]);
    expect(res.items[0]!.effective_status).toBe("active");
  });
});

describe("moderation takedown hides a campaign from all non-admin reads (SPEC §15)", () => {
  const CAMP = uuid(720);
  const NOW = at("2026-06-15T00:00:00.000Z"); // inside the window → effectively active
  function activeRow(hidden: boolean): CampaignRow {
    return {
      id: CAMP,
      artist_id: ARTIST,
      title: "Taken Down",
      description: null,
      cover_asset_id: null,
      starts_at: "2026-06-10T00:00:00.000Z",
      ends_at: "2026-06-20T00:00:00.000Z",
      visualizer_mode: null,
      visualizer_intensity: null,
      visualizer_palette: null,
      free_unlock_starts_at: null,
      free_unlock_ends_at: null,
      featured: false,
      moderation_hidden: hidden,
      status: "active",
      created_at: "2026-06-01T00:00:00.000Z",
      updated_at: "2026-06-01T00:00:00.000Z",
    };
  }
  // Model the real store's query-level filter: a hidden row is not returned by
  // the public list, and getCampaign resolves null for it (the `.eq(moderation_hidden,false)`).
  function store(hidden: boolean): CampaignStore {
    const base = makeStore().store;
    const row = activeRow(hidden);
    return {
      ...base,
      async listPublicCampaigns() {
        return { rows: hidden ? [] : [row], nextCursor: null };
      },
      async getCampaign(id) {
        if (id !== CAMP) return null;
        return hidden ? null : row;
      },
      async trackCount() {
        return 1;
      },
      async getCampaignSongs() {
        return [];
      },
      async getCampaignGoals() {
        return [];
      },
      async sweepStatuses() {
        return { updated: 0 };
      },
    };
  }

  it("is excluded from public discovery when hidden", async () => {
    const res = await listPublicCampaigns(50, null, NOW, store(true));
    expect(res.items).toHaveLength(0);
  });

  it("404s the detail even to its OWNER when hidden", async () => {
    await expect(getCampaignDetail(CAMP, ARTIST, NOW, store(true))).rejects.toMatchObject({
      code: "not_found",
    });
  });

  it("404s the campaign leaderboard when hidden", async () => {
    await expect(
      getCampaignLeaderboard(CAMP, ARTIST, 50, null, NOW, store(true)),
    ).rejects.toMatchObject({ code: "not_found" });
  });

  // Revert-to-confirm: the SAME campaign, not hidden, is visible again.
  it("is visible again once restored (moderation_hidden = false)", async () => {
    const res = await listPublicCampaigns(50, null, NOW, store(false));
    expect(res.items.map((i) => i.id)).toEqual([CAMP]);
    const detail = await getCampaignDetail(CAMP, ARTIST, NOW, store(false));
    expect(detail.campaign.id).toBe(CAMP);
  });
});
