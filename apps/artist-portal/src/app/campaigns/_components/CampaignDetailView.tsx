"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { DEFAULT_VISUALIZER_PALETTE, type CampaignDetail } from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, DataTable, Input, useLoadingBar, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import type { CampaignsGateway } from "./gateway";
import { useGateway } from "./useGateway";
import { StatusChip } from "./StatusChip";
import { VisualizerPreview } from "./VisualizerPreview";
import { CampaignLeaderboardPanel } from "./CampaignLeaderboardPanel";
import { GOAL_KIND_OPTIONS, formatDateTime, formatWindow, isReadOnlyStatus, isoToLocal, localToIso, timeRemaining, validateWindow } from "./format";
import styles from "./campaigns.module.css";

const GOAL_LABEL = new Map(GOAL_KIND_OPTIONS.map((o) => [o.value, o.label]));

/**
 * Read view + lifecycle controls for one campaign (SPEC §11). The effective
 * status, featured flag and countdown are SERVER-derived (from
 * `CampaignDetail.effective_status` / `.server_time`); this screen only reflects
 * them. The owner can reschedule / publish / archive and request featuring; once
 * the server reports the campaign expired or archived it is read-only history.
 */
export function CampaignDetailView({
  campaignId,
  gateway: gatewayOverride,
}: {
  campaignId: string;
  gateway?: CampaignsGateway;
}) {
  const gateway = useGateway(gatewayOverride);
  const toast = useToast();
  const loading = useLoadingBar();

  const [detail, setDetail] = useState<CampaignDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [startsLocal, setStartsLocal] = useState("");
  const [endsLocal, setEndsLocal] = useState("");
  const [busy, setBusy] = useState(false);
  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => {
    let cancelled = false;
    gateway
      .getCampaign(campaignId)
      .then((d) => {
        if (cancelled) return;
        setDetail(d);
        setStartsLocal(isoToLocal(d.campaign.starts_at));
        setEndsLocal(isoToLocal(d.campaign.ends_at));
      })
      .catch((err: unknown) => {
        if (!cancelled) setError(err instanceof Error ? err.message : "Could not load the campaign.");
      });
    return () => {
      cancelled = true;
    };
  }, [gateway, campaignId, reloadKey]);

  if (error) {
    return (
      <div className={styles.page}>
        <div className={styles.notice}>{error}</div>
        <Link href="/campaigns" className="btn btn--ghost">
          ← Back to campaigns
        </Link>
      </div>
    );
  }
  if (!detail) {
    return <p className={styles.muted}>Loading campaign…</p>;
  }

  const { campaign, effective_status, server_time, songs, goals, featured_request } = detail;
  const readOnly = isReadOnlyStatus(effective_status);
  const remaining = timeRemaining(campaign.ends_at, server_time);
  const windowError = validateWindow(localToIso(startsLocal), localToIso(endsLocal));
  const palette = campaign.visualizer.palette ?? DEFAULT_VISUALIZER_PALETTE;

  async function run(action: () => Promise<unknown>, okMessage: string) {
    setBusy(true);
    try {
      await loading.track(action());
      toast.show(okMessage, { tone: "success" });
      setReloadKey((k) => k + 1);
    } catch (err) {
      const msg = err instanceof ApiError || err instanceof Error ? err.message : "Action failed.";
      toast.show(msg, { tone: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className={styles.page}>
      <div className={styles.header}>
        <div>
          <p className="eyebrow">
            <Link href="/campaigns">← Campaigns</Link>
          </p>
          <h1 className={styles.title}>{campaign.title}</h1>
          <div className={styles.row}>
            <StatusChip status={effective_status} />
            {campaign.featured && <span className={styles.featuredTag}>Featured</span>}
            <span className={styles.muted}>{formatWindow(campaign.starts_at, campaign.ends_at)}</span>
            {remaining && <span className={styles.muted}>· {remaining}</span>}
          </div>
        </div>
      </div>

      {campaign.description && (
        <Card>
          <CardBody>
            <p style={{ margin: 0 }}>{campaign.description}</p>
          </CardBody>
        </Card>
      )}

      <Card>
        <CardHeader title="Tracklist" subtitle={`${songs.length} track${songs.length === 1 ? "" : "s"}`} />
        <CardBody>
          <DataTable
            rows={[...songs].sort((a, b) => a.position - b.position)}
            rowKey={(s) => s.song_id}
            empty="No tracks on this campaign."
            columns={[
              { key: "pos", header: "#", render: (s) => s.position + 1 },
              { key: "song", header: "Song", render: (s) => <code>{s.song_id}</code> },
              {
                key: "free",
                header: "Free unlock",
                render: (s) => (s.free_unlock ? "Yes" : "—"),
              },
              {
                key: "viz",
                header: "Override",
                optional: true,
                render: (s) => (s.visualizer_override ? "Custom" : "Inherit"),
              },
            ]}
          />
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Visualizer" subtitle={`Default mode: ${campaign.visualizer.mode ?? "bars"}`} />
        <CardBody>
          <VisualizerPreview palette={palette} mode={campaign.visualizer.mode ?? "bars"} />
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Goals" subtitle="Cosmetic, noncompetitive rewards (SPEC §11)." />
        <CardBody>
          {goals.length === 0 ? (
            <p className={styles.muted}>No goals on this campaign.</p>
          ) : (
            <ul>
              {goals.map((g) => (
                <li key={g.id}>
                  {GOAL_LABEL.get(g.kind) ?? g.kind}
                  {g.reward_badge ? ` — badge: ${g.reward_badge}` : ""}
                </li>
              ))}
            </ul>
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Free-unlock window" />
        <CardBody>
          <p className={styles.muted}>
            {formatDateTime(campaign.free_unlock_window.starts_at, "Opens with campaign")} →{" "}
            {formatDateTime(campaign.free_unlock_window.ends_at, "Closes with campaign")}
          </p>
        </CardBody>
      </Card>

      <Card>
        <CardHeader
          title="Featured placement"
          subtitle="Admin-curated — you can request it; only an approval makes a campaign featured."
        />
        <CardBody>
          {featured_request ? (
            <p className={styles.muted}>
              Request status: <strong>{featured_request.status}</strong>
              {featured_request.decision_note ? ` — ${featured_request.decision_note}` : ""}
            </p>
          ) : (
            <Button
              type="button"
              variant="subtle"
              disabled={busy || readOnly}
              onClick={() => void run(() => gateway.requestFeatured(campaign.id, null), "Featured placement requested.")}
            >
              Request featured placement
            </Button>
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Schedule & lifecycle" subtitle="The server activates and expires this campaign by its own clock." />
        <CardBody>
          {readOnly ? (
            <p className={styles.notice}>
              This campaign is {effective_status} and is now read-only history (SPEC §11).
            </p>
          ) : (
            <>
              <div className={styles.grid2}>
                <Input label="Starts" type="datetime-local" value={startsLocal} onChange={(e) => setStartsLocal(e.target.value)} />
                <Input
                  label="Ends"
                  type="datetime-local"
                  value={endsLocal}
                  onChange={(e) => setEndsLocal(e.target.value)}
                  error={windowError ?? undefined}
                />
              </div>
              <div className={styles.actions}>
                <Button
                  type="button"
                  disabled={busy || !!windowError}
                  onClick={() =>
                    void run(
                      () =>
                        gateway.updateSchedule(campaign.id, {
                          starts_at: localToIso(startsLocal),
                          ends_at: localToIso(endsLocal),
                          publish_mode: "publish",
                        }),
                      "Schedule updated and published.",
                    )
                  }
                >
                  Save & publish
                </Button>
                <Button
                  type="button"
                  variant="subtle"
                  disabled={busy || !!windowError}
                  onClick={() =>
                    void run(
                      () =>
                        gateway.updateSchedule(campaign.id, {
                          starts_at: localToIso(startsLocal),
                          ends_at: localToIso(endsLocal),
                          publish_mode: "draft",
                        }),
                      "Saved as draft.",
                    )
                  }
                >
                  Save as draft
                </Button>
                <Button
                  type="button"
                  variant="danger"
                  disabled={busy}
                  onClick={() => void run(() => gateway.updateSchedule(campaign.id, { archive: true }), "Campaign archived.")}
                >
                  Archive
                </Button>
              </div>
            </>
          )}
        </CardBody>
      </Card>

      <CampaignLeaderboardPanel published={effective_status !== "draft"} />
    </div>
  );
}
