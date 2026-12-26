import type { MetadataRoute } from "next";
import { config } from "@/lib/config";
import { listSongs, usingFixtures } from "@/lib/api";
import { fixturePlayerHandles, fixtureShareIds } from "@/lib/fixtures";

/**
 * SEO sitemap (SPEC §2C "SEO-indexable"). Lists the stable, indexable surfaces:
 * the global board, the song index, and each song's per-difficulty boards.
 * Build-safe: a failed catalog read degrades to the static routes rather than
 * breaking `next build`. Player + result URLs are enumerable only in fixtures
 * mode; in production they are discovered via internal links (the catalog can be
 * large — SPEC §20 keeps the sitemap cheap).
 */
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const base = config.siteUrl;
  const now = new Date();

  const entries: MetadataRoute.Sitemap = [
    { url: `${base}/`, lastModified: now, changeFrequency: "hourly", priority: 1 },
    { url: `${base}/songs`, lastModified: now, changeFrequency: "daily", priority: 0.8 },
  ];

  try {
    const { items } = await listSongs(50);
    for (const song of items) {
      entries.push({
        url: `${base}/songs/${song.song_id}`,
        lastModified: now,
        changeFrequency: "hourly",
        priority: 0.7,
      });
      for (const difficulty of song.difficulties) {
        entries.push({
          url: `${base}/songs/${song.song_id}/${difficulty}`,
          lastModified: now,
          changeFrequency: "hourly",
          priority: 0.6,
        });
      }
    }
  } catch {
    // Degrade gracefully — the static routes above still ship.
  }

  if (usingFixtures()) {
    for (const handle of fixturePlayerHandles()) {
      entries.push({ url: `${base}/players/${encodeURIComponent(handle)}`, lastModified: now, priority: 0.5 });
    }
    for (const id of fixtureShareIds()) {
      entries.push({ url: `${base}/r/${id}`, lastModified: now, priority: 0.4 });
    }
  }

  return entries;
}
