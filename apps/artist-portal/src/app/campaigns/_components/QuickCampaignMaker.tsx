"use client";

import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { QuickCampaignInput } from "@songmoney/contracts";
import { Button, Card, CardBody, Input, useLoadingBar, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import type { CampaignsGateway, PortalSong } from "./gateway";
import { useGateway } from "./useGateway";
import { SongPicker } from "./SongPicker";
import { ArtworkField } from "./ArtworkField";
import { VisualizerPicker, EMPTY_VISUALIZER, type VisualizerValue } from "./VisualizerPicker";
import { computeCampaignCost, localToIso, validateWindow } from "./format";
import styles from "./campaigns.module.css";

function Step({
  n,
  title,
  hint,
  children,
}: {
  n: number;
  title: string;
  hint?: string;
  children: React.ReactNode;
}) {
  return (
    <Card>
      <CardBody>
        <div className={styles.step}>
          <div className={styles.stepHead}>
            <span className={styles.stepNum}>{n}</span>
            <h2 className={styles.stepTitle}>{title}</h2>
          </div>
          {hint && <p className={styles.stepHint}>{hint}</p>}
          {children}
        </div>
      </CardBody>
    </Card>
  );
}

/**
 * QUICK CAMPAIGN MAKER (SPEC §11): a fast guided flow — select songs → artwork →
 * title → dates → visualizer + palette → unlock window → publish. Minimal
 * clicks, validates the window before any round-trip, and shows the token /
 * entitlement cost before publish. The SERVER is the sole authority: this only
 * submits a draft/publish intent; effective status, featured and participation
 * are all server-derived (SPEC §16).
 */
export function QuickCampaignMaker({ gateway: gatewayOverride }: { gateway?: CampaignsGateway } = {}) {
  const gateway = useGateway(gatewayOverride);
  const router = useRouter();
  const toast = useToast();
  const loading = useLoadingBar();

  const [songs, setSongs] = useState<PortalSong[]>([]);
  const [songsError, setSongsError] = useState<string | null>(null);
  const [loadingSongs, setLoadingSongs] = useState(true);

  const [title, setTitle] = useState("");
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [coverAssetId, setCoverAssetId] = useState<string | null>(null);
  const [startsLocal, setStartsLocal] = useState("");
  const [endsLocal, setEndsLocal] = useState("");
  const [viz, setViz] = useState<VisualizerValue>(EMPTY_VISUALIZER);
  const [freeUnlockAll, setFreeUnlockAll] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    let cancelled = false;
    gateway
      .listPublishedSongs()
      .then((items) => {
        if (!cancelled) setSongs(items);
      })
      .catch((err: unknown) => {
        if (!cancelled) setSongsError(err instanceof Error ? err.message : "Could not load your songs.");
      })
      .finally(() => {
        if (!cancelled) setLoadingSongs(false);
      });
    return () => {
      cancelled = true;
    };
  }, [gateway]);

  const windowError = validateWindow(localToIso(startsLocal), localToIso(endsLocal));
  const cost = useMemo(
    () =>
      computeCampaignCost({
        trackCount: selectedIds.length,
        freeUnlockCount: freeUnlockAll ? selectedIds.length : 0,
      }),
    [selectedIds.length, freeUnlockAll],
  );

  const canSubmit =
    title.trim().length > 0 && selectedIds.length > 0 && !windowError && !submitting;

  async function submit(mode: "draft" | "publish") {
    const raw = {
      title: title.trim(),
      song_ids: selectedIds,
      cover_asset_id: coverAssetId,
      starts_at: localToIso(startsLocal),
      ends_at: localToIso(endsLocal),
      visualizer_mode: viz.mode,
      visualizer_intensity: viz.intensity,
      visualizer_palette: viz.palette,
      free_unlock_all: freeUnlockAll,
      free_unlock_window: { starts_at: null, ends_at: null },
      publish_mode: mode,
    };
    const parsed = QuickCampaignInput.safeParse(raw);
    if (!parsed.success) {
      toast.show(parsed.error.issues[0]?.message ?? "Please check the campaign details.", { tone: "error" });
      return;
    }
    setSubmitting(true);
    try {
      const result = await loading.track(gateway.createQuick(parsed.data));
      toast.show(
        mode === "publish" ? "Campaign submitted to publish." : "Draft saved.",
        { tone: "success" },
      );
      router.push(`/campaigns/${result.campaign.id}`);
    } catch (err) {
      const msg =
        err instanceof ApiError ? err.message : err instanceof Error ? err.message : "Could not save the campaign.";
      toast.show(msg, { tone: "error" });
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className={styles.page}>
      <div className={styles.header}>
        <div>
          <p className="eyebrow">New campaign</p>
          <h1 className={styles.title}>Quick campaign</h1>
          <p className="lede">Launch a promotion in a few steps. Need full control? Use the{" "}
            <Link href="/campaigns/advanced">Advanced console</Link>.
          </p>
        </div>
        <div className={styles.headerActions}>
          <Link href="/campaigns" className="btn btn--ghost">
            Cancel
          </Link>
        </div>
      </div>

      <div className={styles.steps}>
        <Step n={1} title="Select songs" hint="Only your published tracks can join a campaign.">
          {loadingSongs ? (
            <p className={styles.muted}>Loading your songs…</p>
          ) : songsError ? (
            <div className={styles.notice}>{songsError}</div>
          ) : (
            <SongPicker songs={songs} selectedIds={selectedIds} onChange={setSelectedIds} />
          )}
        </Step>

        <Step n={2} title="Artwork" hint="Optional campaign cover.">
          <ArtworkField gateway={gateway} value={coverAssetId} onChange={setCoverAssetId} />
        </Step>

        <Step n={3} title="Title">
          <Input
            label="Campaign title"
            required
            maxLength={200}
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            placeholder="e.g. Midnight EP launch"
          />
        </Step>

        <Step n={4} title="Schedule" hint="Leave blank to start at launch and run with no end. The server activates and expires by its own clock.">
          <div className={styles.grid2}>
            <Input
              label="Starts"
              type="datetime-local"
              value={startsLocal}
              onChange={(e) => setStartsLocal(e.target.value)}
            />
            <Input
              label="Ends"
              type="datetime-local"
              value={endsLocal}
              onChange={(e) => setEndsLocal(e.target.value)}
              error={windowError ?? undefined}
            />
          </div>
        </Step>

        <Step n={5} title="Visualizer & palette" hint="Preview the look players see on this campaign's tracks.">
          <VisualizerPicker
            value={viz}
            onChange={setViz}
            idPrefix="quick-viz"
            label="Campaign visualizer"
            hint="Applies to every track unless a song sets its own."
          />
        </Step>

        <Step n={6} title="Unlock window" hint="Give players a free-unlock promotion during the campaign.">
          <label className={styles.inlineCheck}>
            <input
              type="checkbox"
              checked={freeUnlockAll}
              onChange={(e) => setFreeUnlockAll(e.target.checked)}
            />
            Make every selected track free to unlock during the campaign
          </label>
        </Step>

        <Card>
          <CardBody>
            <div className={styles.cost}>
              <h2 className={styles.stepTitle}>Cost summary</h2>
              <div className={styles.costRow}>
                <span>Tokens charged to launch</span>
                <span className={styles.costValue} data-testid="token-charge">
                  {cost.tokenCharge}
                </span>
              </div>
              <div className={styles.costRow}>
                <span>Tracks</span>
                <span className={styles.costValue}>{cost.trackCount}</span>
              </div>
              <div className={styles.costRow}>
                <span>Free-to-unlock tracks</span>
                <span className={styles.costValue}>{cost.freeUnlockCount}</span>
              </div>
              <p className={styles.costNote}>{cost.note}</p>
            </div>
            <div className={styles.actions}>
              <Button type="button" onClick={() => void submit("publish")} disabled={!canSubmit} loading={submitting}>
                Publish campaign
              </Button>
              <Button
                type="button"
                variant="subtle"
                onClick={() => void submit("draft")}
                disabled={!canSubmit}
              >
                Save as draft
              </Button>
            </div>
          </CardBody>
        </Card>
      </div>
    </div>
  );
}
