import { AnalyticsDashboard } from "./AnalyticsDashboard";

export const metadata = { title: "Analytics" };

/**
 * /analytics — the artist analytics dashboard (SPEC §12). The route is a thin
 * server component; the dashboard itself is a client component because it reads
 * the signed-in session's bearer-bound API client and renders interactive
 * charts. All figures are server aggregates (SPEC §16).
 */
export default function AnalyticsPage() {
  return <AnalyticsDashboard />;
}
