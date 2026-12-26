/**
 * Catalog service tests (SPEC §8, §23) over an in-memory `CatalogStore` fake —
 * no DB. Covers published-only visibility (suspended + non-published excluded),
 * per-caller unlock status, cover/preview URL resolution for the returned page,
 * preview issuance (incl. 404s), and detail composition (charts / links /
 * visualizer / popularity).
 */
import { describe, it, expect } from "vitest";
import { CatalogQuery, type ExternalLink } from "@songmoney/contracts";
import type { AppError } from "@songmoney/shared";
import { emptyEngagement, type EngagementStats } from "./popularity.js";
import type { EnrichedSong } from "./query.js";
import type { CatalogStore } from "./store.js";
import type { ModerationStore } from "../moderation/store.js";
import { getCatalogSongDetail, getSongPreview, listCatalog } from "./service.js";

const HASH = "b".repeat(64);

/**
 * Minimal in-memory moderation store for block-honoring (SPEC §15). Only the two
 * block reads the catalog uses are implemented; `blocks[viewer]` is the set of
 * user ids that `viewer` has blocked (one-directional — the catalog direction).
 */
function fakeModeration(blocks: Record<string, string[]> = {}): ModerationStore {
  const notUsed = () => {
    throw new Error("not used by the catalog block gate");
  };
  return {
    listBlockedByUser: async (viewer: string) => blocks[viewer] ?? [],
    listBlockRelations: async (viewer: string) => blocks[viewer] ?? [],
    targetExists: notUsed,
    profileExists: notUsed,
    songExists: notUsed,
    findOpenReport: notUsed,
    insertReport: notUsed,
    insertTakedown: notUsed,
    upsertBlock: notUsed,
    deleteBlock: notUsed,
    listBlocks: notUsed,
  } as unknown as ModerationStore;
}
const NO_BLOCKS = fakeModeration();
let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

function diff(d: "easy" | "medium" | "hard") {
  return { difficulty: d, chart_id: uuid(), chart_version: 1, note_count: 12, max_score: 2000, content_hash: HASH };
}

function song(over: Partial<EnrichedSong> = {}): EnrichedSong {
  const id = over.id ?? uuid();
  return {
    id,
    title: "Track",
    genre: "pop",
    artistId: uuid(),
    artistUserId: uuid(),
    artistName: "Artist",
    artistSuspended: false,
    status: "published",
    durationMs: 180_000,
    visualizerMode: "radial",
    visualizerIntensity: "intense",
    visualizerPalette: { primary: "#7c3aed", secondary: "#06b6d4", accent: "#ec4899", background: "#05060f" },
    contentHash: HASH,
    publishedAt: new Date("2026-01-10T00:00:00Z").toISOString(),
    createdAt: new Date("2026-01-10T00:00:00Z").toISOString(),
    difficulties: [diff("easy"), diff("medium")],
    engagement: emptyEngagement(),
    freeToUnlock: false,
    unlockSource: null,
    coverKey: null,
    previewKey: null,
    previewContentType: null,
    ...over,
  };
}

class FakeCatalogStore implements CatalogStore {
  songs = new Map<string, EnrichedSong>();
  /** `${userId}:${songId}` → unlock source, so unlock status is per-caller. */
  unlocks = new Map<string, EnrichedSong["unlockSource"]>();
  linksBySong = new Map<string, ExternalLink[]>();

  add(s: EnrichedSong): EnrichedSong {
    this.songs.set(s.id, s);
    return s;
  }
  unlock(userId: string, songId: string, source: NonNullable<EnrichedSong["unlockSource"]> = "token") {
    this.unlocks.set(`${userId}:${songId}`, source);
  }

  private withUnlock(s: EnrichedSong, userId: string | null): EnrichedSong {
    const src = userId ? this.unlocks.get(`${userId}:${s.id}`) ?? null : null;
    return { ...s, unlockSource: src };
  }

  // Intentionally returns EVERY song (no gate) so the test proves the service /
  // pure layer enforces published-only visibility itself.
  async listCandidates(userId: string | null): Promise<EnrichedSong[]> {
    return [...this.songs.values()].map((s) => this.withUnlock(s, userId));
  }
  async getSong(userId: string | null, songId: string): Promise<EnrichedSong | null> {
    const s = this.songs.get(songId);
    return s ? this.withUnlock(s, userId) : null;
  }
  async links(songId: string): Promise<ExternalLink[]> {
    return this.linksBySong.get(songId) ?? [];
  }
  async resolveAssetUrl(key: string | null): Promise<string | null> {
    return key ? `https://cdn.test/${key}` : null;
  }
  async previewRef(key: string) {
    return { url: `https://cdn.test/${key}`, contentType: "audio/mpeg", expiresAt: "2026-02-01T00:00:00.000Z" };
  }
}

function eng(over: Partial<EngagementStats>): EngagementStats {
  return { ...emptyEngagement(), ...over };
}
function q(over: Partial<Record<string, unknown>> = {}): CatalogQuery {
  return CatalogQuery.parse(over);
}
async function expectNotFound(fn: () => Promise<unknown>): Promise<void> {
  try {
    await fn();
    expect.fail("expected a not_found AppError");
  } catch (e) {
    expect((e as AppError).code).toBe("not_found");
  }
}

describe("listCatalog visibility (SPEC §8)", () => {
  it("returns only published, non-suspended songs", async () => {
    const store = new FakeCatalogStore();
    const pub = store.add(song({ title: "Public" }));
    store.add(song({ title: "Draft", status: "processing" }));
    store.add(song({ title: "Pulled", status: "removed" }));
    store.add(song({ title: "Suspended", artistSuspended: true }));

    const res = await listCatalog(null, q(), store);
    expect(res.items.map((i) => i.title)).toEqual(["Public"]);
    expect(res.items[0]!.song_id).toBe(pub.id);
  });

  it("resolves cover + preview URLs for returned cards only", async () => {
    const store = new FakeCatalogStore();
    store.add(song({ coverKey: "art/cover.jpg", previewKey: "prev/clip.mp3" }));
    const res = await listCatalog(null, q(), store);
    expect(res.items[0]!.cover_url).toBe("https://cdn.test/art/cover.jpg");
    expect(res.items[0]!.preview_url).toBe("https://cdn.test/prev/clip.mp3");
  });
});

describe("unlock status is per-caller (SPEC §8/§10)", () => {
  it("reflects the authenticated caller's unlock, anonymous sees locked", async () => {
    const store = new FakeCatalogStore();
    const s = store.add(song());
    const alice = uuid();
    store.unlock(alice, s.id, "token");

    const anon = (await listCatalog(null, q(), store)).items[0]!;
    expect(anon.unlock.unlocked).toBe(false);
    expect(anon.unlock.source).toBeNull();

    const forAlice = (await listCatalog(alice, q(), store, NO_BLOCKS)).items[0]!;
    expect(forAlice.unlock.unlocked).toBe(true);
    expect(forAlice.unlock.source).toBe("token");

    const bob = uuid();
    const forBob = (await listCatalog(bob, q(), store, NO_BLOCKS)).items[0]!;
    expect(forBob.unlock.unlocked).toBe(false);
  });

  it("the `unlocked` filter restricts to the caller's unlocked songs", async () => {
    const store = new FakeCatalogStore();
    const a = store.add(song({ title: "Owned" }));
    store.add(song({ title: "Locked" }));
    const user = uuid();
    store.unlock(user, a.id);

    const res = await listCatalog(user, q({ unlocked: "true" }), store, NO_BLOCKS);
    expect(res.items.map((i) => i.title)).toEqual(["Owned"]);
  });
});

describe("block honoring hides a blocked artist's songs (SPEC §15 / App Store 1.2)", () => {
  it("A's catalog no longer surfaces B's songs after A blocks B; revert-to-confirm", async () => {
    const store = new FakeCatalogStore();
    const artistBUser = uuid();
    const artistCUser = uuid();
    store.add(song({ title: "By B", artistUserId: artistBUser }));
    store.add(song({ title: "By C", artistUserId: artistCUser }));
    const viewerA = uuid();

    // Before the block: A sees both songs.
    const before = await listCatalog(viewerA, q(), store, NO_BLOCKS);
    expect(before.items.map((i) => i.title).sort()).toEqual(["By B", "By C"]);

    // A blocks B → B's song disappears from A's catalog + detail.
    const mod = fakeModeration({ [viewerA]: [artistBUser] });
    const after = await listCatalog(viewerA, q(), store, mod);
    expect(after.items.map((i) => i.title)).toEqual(["By C"]);
    const bSong = [...store.songs.values()].find((s) => s.title === "By B")!;
    await expectNotFound(() => getCatalogSongDetail(viewerA, bSong.id, store, mod));

    // Revert-to-confirm: with the block removed, B's song returns.
    const reverted = await listCatalog(viewerA, q(), store, NO_BLOCKS);
    expect(reverted.items.map((i) => i.title).sort()).toEqual(["By B", "By C"]);

    // Another viewer (no block) is unaffected the whole time.
    const other = await listCatalog(uuid(), q(), store, NO_BLOCKS);
    expect(other.items.map((i) => i.title).sort()).toEqual(["By B", "By C"]);
  });
});

describe("sort + pagination over the store", () => {
  it("sorts by most_played and pages with a cursor", async () => {
    const store = new FakeCatalogStore();
    store.add(song({ title: "A", engagement: eng({ completedPlays: 10 }) }));
    store.add(song({ title: "B", engagement: eng({ completedPlays: 300 }) }));
    store.add(song({ title: "C", engagement: eng({ completedPlays: 100 }) }));

    const p1 = await listCatalog(null, q({ sort: "most_played", limit: 2 }), store);
    expect(p1.items.map((i) => i.title)).toEqual(["B", "C"]);
    expect(p1.nextCursor).not.toBeNull();

    const p2 = await listCatalog(null, q({ sort: "most_played", limit: 2, cursor: p1.nextCursor! }), store);
    expect(p2.items.map((i) => i.title)).toEqual(["A"]);
    expect(p2.nextCursor).toBeNull();
  });
});

describe("getCatalogSongDetail (SPEC §8)", () => {
  it("composes charts, visualizer, links, popularity + unlock", async () => {
    const store = new FakeCatalogStore();
    const s = store.add(song({ coverKey: "a.jpg", engagement: eng({ uniquePlayers: 10, recentPlays: 10, completedPlays: 8, totalPlays: 10, completionRate: 0.8 }) }));
    const links: ExternalLink[] = [{ provider: "spotify", kind: "artist", url: "https://open.spotify.com/artist/x", resource_id: "x", enriched: false }];
    store.linksBySong.set(s.id, links);
    const user = uuid();
    store.unlock(user, s.id, "free_campaign");

    const detail = await getCatalogSongDetail(user, s.id, store, NO_BLOCKS);
    expect(detail.charts.map((c) => c.difficulty)).toEqual(["easy", "medium"]);
    expect(detail.visualizer.mode).toBe("radial");
    expect(detail.external_links).toEqual(links);
    expect(detail.content_hash).toBe(HASH);
    expect(detail.unlock.source).toBe("free_campaign");
    expect(detail.popularity.unique_players).toBe(10);
  });

  it("404s an unknown, unpublished or suspended song", async () => {
    const store = new FakeCatalogStore();
    const draft = store.add(song({ status: "processing" }));
    const susp = store.add(song({ artistSuspended: true }));
    await expectNotFound(() => getCatalogSongDetail(null, uuid(), store));
    await expectNotFound(() => getCatalogSongDetail(null, draft.id, store));
    await expectNotFound(() => getCatalogSongDetail(null, susp.id, store));
  });
});

describe("getSongPreview (SPEC §8/§13)", () => {
  it("issues a preview URL for a published song with a preview asset", async () => {
    const store = new FakeCatalogStore();
    const s = store.add(song({ previewKey: "prev/clip.ogg", previewContentType: "audio/ogg" }));
    const res = await getSongPreview(s.id, store);
    expect(res.preview_url).toBe("https://cdn.test/prev/clip.ogg");
    expect(res.content_type).toBe("audio/ogg");
    expect(res.expires_at).toBe("2026-02-01T00:00:00.000Z");
  });

  it("404s when there is no preview asset or the song is not public", async () => {
    const store = new FakeCatalogStore();
    const noPrev = store.add(song({ previewKey: null }));
    const draft = store.add(song({ status: "processing", previewKey: "p.mp3" }));
    await expectNotFound(() => getSongPreview(noPrev.id, store));
    await expectNotFound(() => getSongPreview(draft.id, store));
  });
});
