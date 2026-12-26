/**
 * Block-honoring tests (SPEC §23 — "user blocking" honored in catalog/social
 * reads). Pure unit tests over an in-memory `ModerationStore` fake. Proves the
 * one-directional (catalog) and mutual (social) semantics and the pure filter.
 *   cd services/api && npx vitest run src/modules/moderation
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import type { ModerationStore, BlockRow } from "./store.js";
import { hideBlocked, blockedUserIds } from "./blocking.js";

let seq = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;

/** Minimal fake exposing only the block-read methods the helpers use. */
class BlockStore {
  blocks: BlockRow[] = [];
  block(a: string, b: string) {
    this.blocks.push({ id: uuid(), blocker_id: a, blocked_id: b, created_at: new Date().toISOString() });
  }
  async listBlockedByUser(blockerId: string): Promise<string[]> {
    return this.blocks.filter((x) => x.blocker_id === blockerId).map((x) => x.blocked_id);
  }
  async listBlockRelations(userId: string): Promise<string[]> {
    const s = new Set<string>();
    for (const x of this.blocks) {
      if (x.blocker_id === userId) s.add(x.blocked_id);
      else if (x.blocked_id === userId) s.add(x.blocker_id);
    }
    return [...s];
  }
}
const asStore = (b: BlockStore) => b as unknown as ModerationStore;

test("hideBlocked drops items authored by a blocked user, keeps null authors", async () => {
  const blocked = uuid();
  const ok = uuid();
  const items = [
    { id: "a", author: ok },
    { id: "b", author: blocked },
    { id: "c", author: null },
    { id: "d", author: ok },
  ];
  const out = hideBlocked(items, new Set([blocked]), (i) => i.author);
  assert.deepEqual(out.map((i) => i.id), ["a", "c", "d"]);
});

test("hideBlocked with an empty blocklist returns a copy unchanged", async () => {
  const items = [{ id: "a", author: uuid() }];
  const out = hideBlocked(items, new Set(), (i) => i.author);
  assert.deepEqual(out, items);
  assert.notEqual(out, items, "returns a new array");
});

test("blockedUserIds: unauthenticated viewer blocks nobody", async () => {
  const store = new BlockStore();
  store.block(uuid(), uuid());
  const ids = await blockedUserIds(asStore(store), null);
  assert.equal(ids.size, 0);
});

test("blockedUserIds one-directional (catalog): only users the viewer blocked", async () => {
  const store = new BlockStore();
  const viewer = uuid();
  const artistBlocked = uuid();
  const blockedMe = uuid();
  store.block(viewer, artistBlocked); // viewer blocked an artist
  store.block(blockedMe, viewer); // someone else blocked the viewer

  const ids = await blockedUserIds(asStore(store), viewer); // mutual: false
  assert.deepEqual([...ids], [artistBlocked], "catalog hides only what the viewer blocked");
});

test("blockedUserIds mutual (social): both directions hidden", async () => {
  const store = new BlockStore();
  const viewer = uuid();
  const iBlocked = uuid();
  const blockedMe = uuid();
  store.block(viewer, iBlocked);
  store.block(blockedMe, viewer);

  const ids = await blockedUserIds(asStore(store), viewer, { mutual: true });
  assert.equal(ids.size, 2);
  assert.ok(ids.has(iBlocked) && ids.has(blockedMe), "leaderboard hides both parties");
});

test("end-to-end: a viewer's catalog hides a blocked artist's songs", async () => {
  const store = new BlockStore();
  const viewer = uuid();
  const blockedArtist = uuid();
  const okArtist = uuid();
  store.block(viewer, blockedArtist);

  const songs = [
    { id: "s1", artistUserId: okArtist },
    { id: "s2", artistUserId: blockedArtist },
    { id: "s3", artistUserId: okArtist },
  ];
  const ids = await blockedUserIds(asStore(store), viewer);
  const visible = hideBlocked(songs, ids, (s) => s.artistUserId);
  assert.deepEqual(visible.map((s) => s.id), ["s1", "s3"]);
});
