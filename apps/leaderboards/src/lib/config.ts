/**
 * Runtime configuration for the public leaderboards website (SPEC §2C).
 *
 * Everything is env-driven. With nothing configured the site runs against
 * bundled DEV FIXTURES — a clearly-labelled dev adapter (SPEC §24), surfaced in
 * the UI by {@link FixturesBanner} and logged once on boot. It is never a silent
 * substitute for production data: switching to a live API is an explicit opt-in.
 */

function envFlag(value: string | undefined): boolean | undefined {
  if (value == null || value.trim() === "") return undefined;
  const v = value.trim().toLowerCase();
  if (v === "1" || v === "true" || v === "yes" || v === "on") return true;
  if (v === "0" || v === "false" || v === "no" || v === "off") return false;
  return undefined;
}

const fixturesFlag = envFlag(process.env.LEADERBOARDS_FIXTURES);

function stripTrailingSlash(url: string): string {
  return url.replace(/\/+$/, "");
}

export const config = {
  /** Base URL of the services/api read endpoints (server-side only). */
  apiBaseUrl: stripTrailingSlash(
    process.env.LEADERBOARDS_API_BASE_URL ?? process.env.API_BASE_URL ?? "http://localhost:8787",
  ),

  /**
   * Serve bundled fixtures instead of calling the live API. Defaults to `true`
   * when unset so the site builds and renders with no backend; a live deploy
   * sets `LEADERBOARDS_FIXTURES=0`.
   */
  useFixtures: fixturesFlag ?? true,

  /** Public canonical origin of this website (for canonical URLs / OG / sitemap). */
  siteUrl: stripTrailingSlash(process.env.LEADERBOARDS_SITE_URL ?? "http://localhost:3002"),

  /** Where the "Download the game" CTA points (SPEC §2C). */
  gameDownloadUrl: process.env.NEXT_PUBLIC_GAME_DOWNLOAD_URL ?? "https://song.money/play",

  /** Brand name shown in the nav / titles. */
  siteName: process.env.NEXT_PUBLIC_SITE_NAME ?? "song.money Rhythm",
} as const;

/** How long (seconds) a fetched page is cached before revalidation (SPEC §20). */
export const REVALIDATE_SECONDS = 30;
