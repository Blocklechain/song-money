"use client";

/**
 * Per-song and per-campaign breakdown tables (SPEC §12 per-song / per-campaign
 * breakdowns). Every figure is a server aggregate from the breakdown endpoints;
 * the table itself is the accessible tabular view. Honest states throughout:
 * loading → skeleton, failure → the real error + retry, no rows → an empty note.
 *
 * NOTE: `GET /analytics/songs` and `GET /analytics/campaigns` are server SEAMS
 * owned by the analytics-API agent and may be unimplemented in the working tree;
 * when they error, the ErrorState shows the server's own message (it does not
 * fabricate rows). See the build report's rootLevelNeeds.
 */
import type {
  CampaignAnalyticsBreakdownResponse,
  SongAnalyticsBreakdownResponse,
  SongAnalyticsBreakdown,
  CampaignAnalyticsBreakdown,
} from "@songmoney/contracts";
import { Card, CardBody, CardHeader, DataTable, type Column } from "@/components/ui";
import { formatFull, formatRate } from "../metrics";
import { DifficultyStrip } from "./DifficultyStrip";
import { ErrorState, Skeleton } from "./States";

function num(v: number) {
  return <span style={{ fontVariantNumeric: "tabular-nums" }}>{formatFull(v)}</span>;
}
function rate(v: number) {
  return <span style={{ fontVariantNumeric: "tabular-nums" }}>{formatRate(v)}</span>;
}

const SONG_COLUMNS: Column<SongAnalyticsBreakdown>[] = [
  { key: "title", header: "Song", render: (r) => r.title ?? r.song_id.slice(0, 8) },
  { key: "starts", header: "Starts", align: "right", render: (r) => num(r.gameplay_starts) },
  { key: "completed", header: "Completed", align: "right", render: (r) => num(r.completed_plays) },
  { key: "completion", header: "Completion", align: "right", render: (r) => rate(r.completion_rate) },
  { key: "unlocks", header: "Unlocks", align: "right", optional: true, render: (r) => num(r.unlocks) },
  { key: "unique", header: "Unique", align: "right", optional: true, render: (r) => num(r.unique_listeners) },
  { key: "avg", header: "Avg score", align: "right", optional: true, render: (r) => num(r.average_score) },
  { key: "difficulty", header: "Difficulty", render: (r) => <DifficultyStrip dist={r.difficulty_distribution} /> },
];

const CAMPAIGN_COLUMNS: Column<CampaignAnalyticsBreakdown>[] = [
  { key: "title", header: "Campaign", render: (r) => r.title ?? r.campaign_id.slice(0, 8) },
  { key: "impr", header: "Impressions", align: "right", optional: true, render: (r) => num(r.impressions) },
  { key: "pv", header: "Page views", align: "right", optional: true, render: (r) => num(r.page_views) },
  { key: "unique", header: "Unique", align: "right", render: (r) => num(r.unique_listeners) },
  { key: "starts", header: "Starts", align: "right", render: (r) => num(r.gameplay_starts) },
  { key: "completed", header: "Completed", align: "right", render: (r) => num(r.completed_plays) },
  { key: "completion", header: "Completion", align: "right", render: (r) => rate(r.completion_rate) },
  { key: "unlocks", header: "Unlocks", align: "right", optional: true, render: (r) => num(r.unlocks) },
  { key: "part", header: "Participation", align: "right", render: (r) => num(r.participation) },
  { key: "sp", header: "Spotify", align: "right", optional: true, render: (r) => num(r.spotify_link_clicks) },
  { key: "sc", header: "SoundCloud", align: "right", optional: true, render: (r) => num(r.soundcloud_link_clicks) },
];

export function SongBreakdownTable({
  data,
  loading,
  error,
  onRetry,
}: {
  data: SongAnalyticsBreakdownResponse | null;
  loading: boolean;
  error: unknown;
  onRetry?: () => void;
}) {
  return (
    <Card>
      <CardHeader title="Per-song breakdown" subtitle="Completion and difficulty by track (server aggregates)." />
      <CardBody>
        {error ? (
          <ErrorState error={error} onRetry={onRetry} title="Per-song breakdown unavailable" />
        ) : loading || !data ? (
          <Skeleton height={160} label="Loading per-song breakdown" />
        ) : (
          <DataTable
            columns={SONG_COLUMNS}
            rows={data.songs}
            rowKey={(r) => r.song_id}
            caption="Per-song engagement over the selected range"
            empty="No song activity recorded in this range yet."
          />
        )}
      </CardBody>
    </Card>
  );
}

export function CampaignBreakdownTable({
  data,
  loading,
  error,
  onRetry,
}: {
  data: CampaignAnalyticsBreakdownResponse | null;
  loading: boolean;
  error: unknown;
  onRetry?: () => void;
}) {
  return (
    <Card>
      <CardHeader title="Per-campaign breakdown" subtitle="Reach and conversion by campaign (server aggregates)." />
      <CardBody>
        {error ? (
          <ErrorState error={error} onRetry={onRetry} title="Per-campaign breakdown unavailable" />
        ) : loading || !data ? (
          <Skeleton height={160} label="Loading per-campaign breakdown" />
        ) : (
          <>
            <DataTable
              columns={CAMPAIGN_COLUMNS}
              rows={data.campaigns}
              rowKey={(r) => r.campaign_id}
              caption="Per-campaign engagement over the selected range"
              empty="No campaign activity recorded in this range yet."
            />
            <p className="sm-caveat">
              Spotify / SoundCloud figures are on-platform link clicks — not streams, follows, or purchases.
            </p>
          </>
        )}
      </CardBody>
    </Card>
  );
}
