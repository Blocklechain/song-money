"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import {
  CreateSongResponse,
  ProcessingStatusResponse,
  RetryJobResponse,
  TERMINAL_PROCESSING_STATES,
  type CreateSongRequest,
  type ProcessingStatusResponse as ProcessingStatusResponseT,
  type VisualizerConfig,
} from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, Field, Input, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi } from "@/lib/session";
import { uploadAsset } from "./upload-client";
import { VisualizerPicker, DEFAULT_VISUALIZER } from "./VisualizerPicker";
import { ExternalLinksEditor, toExternalLinkInputs, type LinkRow } from "./ExternalLinksEditor";
import {
  EMPTY_ATTESTATION,
  RightsAttestationFields,
  isAttestationComplete,
  toRightsAttestation,
  type AttestationState,
} from "./RightsAttestationFields";
import { PipelineSteps } from "./PipelineSteps";
import { PublishControls } from "./PublishControls";

const POLL_MS = 2500;

type Phase = "form" | "working" | "processing";

/**
 * Single mastered-track upload → auto-chart → publish (SPEC §6, §15, §18).
 * Audio is ALWAYS the uploaded master (SPEC §13). The rights attestation is
 * mandatory. Processing status is POLLED (the server is authoritative; HTTP
 * never stays open during analysis) and shown honestly — including failures,
 * which never consume a token.
 */
export function SingleUploadFlow() {
  const api = useApi();
  const toast = useToast();

  const [phase, setPhase] = useState<Phase>("form");
  const [title, setTitle] = useState("");
  const [genre, setGenre] = useState("");
  const [master, setMaster] = useState<File | null>(null);
  const [artwork, setArtwork] = useState<File | null>(null);
  const [visualizer, setVisualizer] = useState<VisualizerConfig>(DEFAULT_VISUALIZER);
  const [links, setLinks] = useState<LinkRow[]>([]);
  const [attestation, setAttestation] = useState<AttestationState>(EMPTY_ATTESTATION);
  const [formError, setFormError] = useState<string | null>(null);

  const [songId, setSongId] = useState<string | null>(null);
  const [jobId, setJobId] = useState<string | null>(null);
  const [status, setStatus] = useState<ProcessingStatusResponseT | null>(null);
  const [retrying, setRetrying] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const rights = toRightsAttestation(attestation);
  const canSubmit = title.trim().length > 0 && !!master && isAttestationComplete(attestation);

  // Poll job status while processing until a terminal state.
  useEffect(() => {
    if (phase !== "processing" || !jobId) return;
    let cancelled = false;
    const tick = async () => {
      try {
        const next = await api.request(`/processing/${jobId}`, {
          method: "GET",
          schema: ProcessingStatusResponse,
        });
        if (cancelled) return;
        setStatus(next);
        if (!TERMINAL_PROCESSING_STATES.includes(next.state)) {
          timer.current = setTimeout(tick, POLL_MS);
        }
      } catch {
        if (!cancelled) timer.current = setTimeout(tick, POLL_MS * 2);
      }
    };
    void tick();
    return () => {
      cancelled = true;
      if (timer.current) clearTimeout(timer.current);
    };
  }, [phase, jobId, api]);

  const reset = useCallback(() => {
    setPhase("form");
    setTitle("");
    setGenre("");
    setMaster(null);
    setArtwork(null);
    setVisualizer(DEFAULT_VISUALIZER);
    setLinks([]);
    setAttestation(EMPTY_ATTESTATION);
    setSongId(null);
    setJobId(null);
    setStatus(null);
  }, []);

  const onSubmit = useCallback(
    async (e: FormEvent) => {
      e.preventDefault();
      setFormError(null);
      if (!master || !rights) {
        setFormError("Add a master file and complete the rights attestation.");
        return;
      }
      setPhase("working");
      try {
        const { assetId: masterAssetId } = await uploadAsset(api, "master", master);
        let artworkAssetId: string | undefined;
        if (artwork) artworkAssetId = (await uploadAsset(api, "artwork", artwork)).assetId;

        const body: CreateSongRequest = {
          title: title.trim(),
          master_asset_id: masterAssetId,
          artwork_asset_id: artworkAssetId,
          genre: genre.trim() || undefined,
          visualizer,
          external_links: toExternalLinkInputs(links),
          rights,
        };
        const created = await api.request("/songs", {
          method: "POST",
          body,
          schema: CreateSongResponse,
        });
        setSongId(created.song_id);
        setJobId(created.job_id);
        setPhase("processing");
        toast.show("Upload received — auto-charting started.", { tone: "success" });
      } catch (err) {
        setPhase("form");
        const msg =
          err instanceof ApiError ? err.message : err instanceof Error ? err.message : "Upload failed.";
        setFormError(msg);
        toast.show(msg, { tone: "error" });
      }
    },
    [api, master, artwork, title, genre, visualizer, links, rights, toast],
  );

  const onRetry = useCallback(async () => {
    if (!jobId) return;
    setRetrying(true);
    try {
      await api.request(`/processing/${jobId}/retry`, { method: "POST", schema: RetryJobResponse });
      toast.show("Retry queued.", { tone: "info" });
      setStatus(null);
      setPhase("processing"); // re-arm polling
    } catch (err) {
      toast.show(err instanceof ApiError ? err.message : "Retry failed.", { tone: "error" });
    } finally {
      setRetrying(false);
    }
  }, [api, jobId, toast]);

  if (phase === "processing" && songId) {
    const published = status?.state === "published";
    return (
      <Card>
        <CardHeader title={title || "Your track"} subtitle="Auto-charting in progress" />
        <CardBody>
          {status ? (
            <PipelineSteps
              state={status.state}
              step={status.step}
              failureReason={status.failure_reason}
              errorMessage={status.error_message}
              retryEligible={status.retry_eligible}
              onRetry={onRetry}
              retrying={retrying}
            />
          ) : (
            <p className="lede">Starting the pipeline…</p>
          )}

          {status?.state === "ready_for_publication" && (
            <div className="upload__publish">
              <PublishControls songId={songId} onPublished={() => toast.show("Live!", { tone: "success" })} />
            </div>
          )}

          {published && (
            <p className="auth-success" role="status">
              Published and live in the catalog.
            </p>
          )}

          <div className="upload__again">
            <Button variant="ghost" size="sm" onClick={reset}>
              Upload another track
            </Button>
          </div>
        </CardBody>
      </Card>
    );
  }

  return (
    <Card>
      <CardHeader title="Upload a track" subtitle="Your mastered audio becomes a playable chart." />
      <CardBody>
        <form onSubmit={onSubmit} className="upload-form" noValidate>
          <Input
            label="Title"
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            maxLength={200}
            required
          />
          <Input
            label="Genre (optional)"
            value={genre}
            onChange={(e) => setGenre(e.target.value)}
            maxLength={60}
          />
          <Field label="Master audio" required hint="Your own mastered recording (wav/mp3/flac). Never a streaming rip.">
            <input
              type="file"
              accept="audio/*"
              aria-label="Master audio file"
              onChange={(e) => setMaster(e.target.files?.[0] ?? null)}
            />
          </Field>
          <Field label="Artwork (optional)">
            <input
              type="file"
              accept="image/*"
              aria-label="Artwork image file"
              onChange={(e) => setArtwork(e.target.files?.[0] ?? null)}
            />
          </Field>

          <VisualizerPicker value={visualizer} onChange={setVisualizer} />

          <Field label="Discovery links (optional)" hint="Public Spotify / SoundCloud URLs — promotion only, never audio.">
            <ExternalLinksEditor rows={links} onChange={setLinks} />
          </Field>

          <RightsAttestationFields value={attestation} onChange={setAttestation} />

          {formError && (
            <p className="field__error" role="alert">
              {formError}
            </p>
          )}
          <Button type="submit" block loading={phase === "working"} disabled={!canSubmit}>
            Upload &amp; start auto-charting
          </Button>
        </form>
      </CardBody>
    </Card>
  );
}
