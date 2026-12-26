/**
 * Block-honoring helpers (SPEC §15 — "user blocking" honored in catalog/social
 * reads; App Store Guideline 1.2). Pure functions + a small service wrapper so
 * ANY read path (catalog, leaderboards, future social) can hide content from
 * users the viewer has blocked without re-implementing the rule.
 *
 * Authority: the service-role API already BYPASSES RLS, so these reads
 * re-enforce the block rule in code (the same pattern the catalog store uses to
 * re-apply the published/not-suspended gate). Blocks are server-authoritative
 * state in `public.user_blocks`; clients only reflect the filtered result.
 *
 * Two directions are supported because different surfaces want different
 * semantics (SPEC §15):
 *   - `blockedByViewer`  (one-directional) — hide a blocked ARTIST's songs from
 *     the viewer's catalog. The artist is unaware; the viewer just stops seeing
 *     them.
 *   - `blockRelations`   (either direction) — SOCIAL / leaderboard reads, where
 *     a block hides BOTH parties from each other (neither sees the other's
 *     scores / activity).
 */
import type { ModerationStore } from "./store.js";

/**
 * Drop every item authored by a user in `blockedIds`. Items with no resolvable
 * author id are kept (a null author cannot be blocked). Order is preserved;
 * callers paginate/sort around this.
 */
export function hideBlocked<T>(
  items: readonly T[],
  blockedIds: ReadonlySet<string>,
  getUserId: (item: T) => string | null | undefined,
): T[] {
  if (blockedIds.size === 0) return items.slice();
  return items.filter((item) => {
    const uid = getUserId(item);
    return uid == null || !blockedIds.has(uid);
  });
}

/**
 * The set of user ids the viewer should not see content from, for a given
 * surface. `mutual: false` (default) returns only users the viewer blocked
 * (catalog/artist hiding); `mutual: true` returns both directions (social /
 * leaderboard hiding). An unauthenticated viewer (`null`) blocks nobody.
 */
export async function blockedUserIds(
  store: ModerationStore,
  viewerId: string | null,
  opts: { mutual?: boolean } = {},
): Promise<Set<string>> {
  if (!viewerId) return new Set();
  const ids = opts.mutual
    ? await store.listBlockRelations(viewerId)
    : await store.listBlockedByUser(viewerId);
  return new Set(ids);
}
