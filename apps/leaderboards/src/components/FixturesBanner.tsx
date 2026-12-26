import { usingFixtures } from "@/lib/api";

/**
 * A visible, honest label that the page is rendering bundled DEV FIXTURES and
 * not live competitive data (SPEC §24 — a labelled dev adapter, never a silent
 * mock). Renders nothing when a live API is configured.
 */
export function FixturesBanner() {
  if (!usingFixtures()) return null;
  return (
    <div className="fixtures-banner" role="status">
      <strong>Demo data</strong> — this site is running on bundled dev fixtures, not live
      rankings. Set <code>LEADERBOARDS_FIXTURES=0</code> + an API URL for production.
    </div>
  );
}
