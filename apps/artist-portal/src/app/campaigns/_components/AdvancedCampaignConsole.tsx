"use client";

import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import {
  AdvancedCampaignInput,
  type CampaignSongVisualizerOverride,
} from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, Input, Select, Textarea, useLoadingBar, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import type { CampaignsGateway, PortalSong } from "./gateway";
import { useGateway } from "./useGateway";
import { SongPicker } from "./SongPicker";
import { ArtworkField } from "./ArtworkField";
import { VisualizerPicker, EMPTY_VISUALIZER, type VisualizerValue } from "./VisualizerPicker";
import { CampaignLeaderboardPanel } from "./CampaignLeaderboardPanel";
import { GOAL_KIND_OPTIONS, computeCampaignCost, localToIso, validateWindow } from "./format";
import styles from "./campaigns.module.css";

interface GoalDraft {
  key: string;
  kind: string;
  reward_badge: string;
}

/** A visualizer value → partial per-song override (undefined keys inherit). */
function toOverride(v: VisualizerValue): CampaignSongVisualizerOverride | null {
  const out: CampaignSongVisualizerOverride = {};
  if (v.mode) out.mode = v.mode as CampaignSongVisualizerOverride["mode"];
  if (v.intensity) out.intensity = v.intensity as CampaignSongVisualizerOverride["intensity"];
  if (v.palette) out.palette = v.palette;
  return Object.keys(out).length > 0 ? out : null;
}

/**
 * ADVANCED CONSOLE (SPEC §11): the full campaign editor — cover, description,
 * an ordered drag/reorderable tracklist with per-song free-unlock + per-song
 * visualizer overrides, schedule, campaign visualizer defaults, a campaign-level
 * free-unlock window, goals, a featured-placement request, and the read view of
 * the campaign leaderboard. Submits to `POST /campaigns/advanced`; the SERVER
 * derives effective status and only an admin can grant featured (SPEC §16).
 */
export function AdvancedCampaignConsole({ gateway: gatewayOverride }: { gateway?: CampaignsGateway } = {}) {
  const gateway = useGateway(gatewayOverride);
  const router = useRouter();
  const toast = useToast();
  const loading = useLoadingBar();

  const [songs, setSongs] = useState<PortalSong[]>([]);
  const [songsError, setSongsError] = useState<string | null>(null);
  const [loadingSongs, setLoadingSongs] = useState(true);

  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [coverAssetId, setCoverAssetId] = useState<string | null>(null);
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [freeUnlock, setFreeUnlock] = useState<Record<string, boolean>>({});
  const [overrides, setOverrides] = useState<Record<string, VisualizerValue>>({});
  const [expanded, setExpanded] = useState<Record<string, boolean>>({});
  const [startsLocal, setStartsLocal] = useState("");
  const [endsLocal, setEndsLocal] = useState("");
  const [freeStartLocal, setFreeStartLocal] = useState("");
  const [freeEndLocal, setFreeEndLocal] = useState("");
  const [viz, setViz] = useState<VisualizerValue>(EMPTY_VISUALIZER);
  const [goals, setGoals] = useState<GoalDraft[]>([]);
  const [requestFeatured, setRequestFeatured] = useState(false);
  const [featuredNote, setFeaturedNote] = useState("");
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

  const songById = useMemo(() => new Map(songs.map((s) => [s.song_id, s])), [songs]);
  const windowError = validateWindow(localToIso(startsLocal), localToIso(endsLocal));
  const freeWindowError = validateWindow(localToIso(freeStartLocal), localToIso(freeEndLocal));
  const freeUnlockCount = selectedIds.filter((id) => freeUnlock[id]).length;
  const cost = computeCampaignCost({ trackCount: selectedIds.length, freeUnlockCount });

  function move(index: number, dir: -1 | 1) {
    const target = index + dir;
    if (target < 0 || target >= selectedIds.length) return;
    const next = [...selectedIds];
    const a = next[index];
    const b = next[target];
    if (a === undefined || b === undefined) return;
    next[index] = b;
    next[target] = a;
    setSelectedIds(next);
  }

  const canSubmit =
    title.trim().length > 0 && selectedIds.length > 0 && !windowError && !freeWindowError && !submitting;

  async function submit(mode: "draft" | "publish") {
    const raw = {
      title: title.trim(),
      description: description.trim() || null,
      cover_asset_id: coverAssetId,
      starts_at: localToIso(startsLocal),
      ends_at: localToIso(endsLocal),
      songs: selectedIds.map((song_id, i) => ({
        song_id,
        position: i,
        free_unlock: freeUnlock[song_id] ?? false,
        visualizer_override: overrides[song_id] ? toOverride(overrides[song_id]) : null,
      })),
      visualizer: { mode: viz.mode, intensity: viz.intensity, palette: viz.palette },
      free_unlock_window: {
        starts_at: localToIso(freeStartLocal),
        ends_at: localToIso(freeEndLocal),
      },
      goals: goals.map((g) => ({
        kind: g.kind,
        params: {},
        reward_badge: g.reward_badge.trim() || null,
      })),
      request_featured: requestFeatured,
      featured_request_note: featuredNote.trim() || null,
      publish_mode: mode,
    };
    const parsed = AdvancedCampaignInput.safeParse(raw);
    if (!parsed.success) {
      toast.show(parsed.error.issues[0]?.message ?? "Please check the campaign details.", { tone: "error" });
      return;
    }
    setSubmitting(true);
    try {
      const result = await loading.track(gateway.createAdvanced(parsed.data));
      toast.show(mode === "publish" ? "Campaign submitted to publish." : "Draft saved.", { tone: "success" });
      router.push(`/campaigns/${result.campaign.id}`);
    } catch (err) {
      const msg = err instanceof ApiError || err instanceof Error ? err.message : "Could not save the campaign.";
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
          <h1 className={styles.title}>Advanced console</h1>
          <p className="lede">
            Full control over tracklist, visualizers, goals and featuring. Prefer the fast path? Use the{" "}
            <Link href="/campaigns/new">Quick maker</Link>.
          </p>
        </div>
        <div className={styles.headerActions}>
          <Link href="/campaigns" className="btn btn--ghost">
            Cancel
          </Link>
        </div>
      </div>

      <Card>
        <CardHeader title="Details" />
        <CardBody>
          <Input
            label="Campaign title"
            required
            maxLength={200}
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            placeholder="e.g. Neon Dreams — full album"
          />
          <Textarea
            label="Description"
            rows={3}
            maxLength={5000}
            value={description}
            onChange={(e) => setDescription(e.target.value)}
            hint="Shown on the in-game campaign page."
          />
          <ArtworkField gateway={gateway} value={coverAssetId} onChange={setCoverAssetId} />
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Tracklist" subtitle="Pick your published songs, then order them." />
        <CardBody>
          {loadingSongs ? (
            <p className={styles.muted}>Loading your songs…</p>
          ) : songsError ? (
            <div className={styles.notice}>{songsError}</div>
          ) : (
            <SongPicker songs={songs} selectedIds={selectedIds} onChange={setSelectedIds} />
          )}

          {selectedIds.length > 0 && (
            <div className={styles.cardList} style={{ marginTop: 14 }}>
              {selectedIds.map((id, i) => {
                const song = songById.get(id);
                const ov = overrides[id] ?? EMPTY_VISUALIZER;
                return (
                  <div key={id} className={styles.track} draggable aria-roledescription="draggable track">
                    <span className={styles.songPos} style={{ marginLeft: 0 }}>
                      {i + 1}
                    </span>
                    <span className={styles.orderBtns}>
                      <button
                        type="button"
                        className="btn btn--ghost btn--sm"
                        aria-label={`Move ${song?.title ?? "track"} up`}
                        disabled={i === 0}
                        onClick={() => move(i, -1)}
                      >
                        ↑
                      </button>
                      <button
                        type="button"
                        className="btn btn--ghost btn--sm"
                        aria-label={`Move ${song?.title ?? "track"} down`}
                        disabled={i === selectedIds.length - 1}
                        onClick={() => move(i, 1)}
                      >
                        ↓
                      </button>
                    </span>
                    <span className={styles.trackMain}>
                      <span className={styles.songTitle}>{song?.title ?? id}</span>
                      <label className={styles.inlineCheck}>
                        <input
                          type="checkbox"
                          checked={freeUnlock[id] ?? false}
                          onChange={(e) => setFreeUnlock({ ...freeUnlock, [id]: e.target.checked })}
                        />
                        Free to unlock during the window
                      </label>
                    </span>
                    <span className={styles.trackControls}>
                      <button
                        type="button"
                        className="btn btn--ghost btn--sm"
                        aria-expanded={expanded[id] ?? false}
                        onClick={() => setExpanded({ ...expanded, [id]: !(expanded[id] ?? false) })}
                      >
                        Visualizer override
                      </button>
                    </span>
                    {expanded[id] && (
                      <div style={{ flexBasis: "100%" }}>
                        <VisualizerPicker
                          value={ov}
                          onChange={(next) => setOverrides({ ...overrides, [id]: next })}
                          idPrefix={`ov-${id}`}
                          label="Per-song override"
                          hint="Overrides the campaign default for this track only."
                        />
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Schedule & unlock window" subtitle="Server activates/expires by its own clock (SPEC §11)." />
        <CardBody>
          <div className={styles.grid2}>
            <Input label="Starts" type="datetime-local" value={startsLocal} onChange={(e) => setStartsLocal(e.target.value)} />
            <Input
              label="Ends"
              type="datetime-local"
              value={endsLocal}
              onChange={(e) => setEndsLocal(e.target.value)}
              error={windowError ?? undefined}
            />
            <Input label="Free-unlock opens" type="datetime-local" value={freeStartLocal} onChange={(e) => setFreeStartLocal(e.target.value)} hint="Defaults to campaign start." />
            <Input
              label="Free-unlock closes"
              type="datetime-local"
              value={freeEndLocal}
              onChange={(e) => setFreeEndLocal(e.target.value)}
              hint="Defaults to campaign end."
              error={freeWindowError ?? undefined}
            />
          </div>
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Campaign visualizer defaults" />
        <CardBody>
          <VisualizerPicker
            value={viz}
            onChange={setViz}
            idPrefix="adv-viz"
            label="Default visualizer"
            hint="Applied to every track that has no per-song override."
          />
        </CardBody>
      </Card>

      <Card>
        <CardHeader
          title="Goals"
          subtitle="Cosmetic, noncompetitive rewards (SPEC §11) — never pay-to-win."
          actions={
            <Button
              type="button"
              variant="subtle"
              size="sm"
              onClick={() =>
                setGoals([...goals, { key: Math.random().toString(36).slice(2), kind: "complete_every_track", reward_badge: "" }])
              }
            >
              Add goal
            </Button>
          }
        />
        <CardBody>
          {goals.length === 0 ? (
            <p className={styles.muted}>No goals yet. Goals award cosmetic badges on completion.</p>
          ) : (
            <div className={styles.cardList}>
              {goals.map((g, i) => (
                <div key={g.key} className={styles.goalRow}>
                  <Select
                    label="Goal"
                    value={g.kind}
                    onChange={(e) =>
                      setGoals(goals.map((x, j) => (j === i ? { ...x, kind: e.target.value } : x)))
                    }
                  >
                    {GOAL_KIND_OPTIONS.map((o) => (
                      <option key={o.value} value={o.value}>
                        {o.label}
                      </option>
                    ))}
                  </Select>
                  <Input
                    label="Reward badge (optional)"
                    maxLength={64}
                    value={g.reward_badge}
                    onChange={(e) =>
                      setGoals(goals.map((x, j) => (j === i ? { ...x, reward_badge: e.target.value } : x)))
                    }
                  />
                  <button
                    type="button"
                    className="btn btn--ghost btn--sm"
                    aria-label="Remove goal"
                    onClick={() => setGoals(goals.filter((_, j) => j !== i))}
                  >
                    Remove
                  </button>
                </div>
              ))}
            </div>
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Featured placement" subtitle="Admin-curated — approving your request is the only way a campaign becomes featured (SPEC §11)." />
        <CardBody>
          <label className={styles.inlineCheck}>
            <input type="checkbox" checked={requestFeatured} onChange={(e) => setRequestFeatured(e.target.checked)} />
            Request featured placement for this campaign
          </label>
          {requestFeatured && (
            <Textarea
              label="Pitch to the curation team (optional)"
              rows={2}
              maxLength={2000}
              value={featuredNote}
              onChange={(e) => setFeaturedNote(e.target.value)}
            />
          )}
        </CardBody>
      </Card>

      <CampaignLeaderboardPanel published={false} />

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
            <Button type="button" variant="subtle" onClick={() => void submit("draft")} disabled={!canSubmit}>
              Save as draft
            </Button>
          </div>
        </CardBody>
      </Card>
    </div>
  );
}
