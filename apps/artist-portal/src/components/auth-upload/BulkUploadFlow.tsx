"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  BatchProcessingStatusResponse,
  BulkUploadResponse,
  ExternalLinksResponse,
  type BatchProcessingStatusResponse as BatchStatusT,
  type BulkUploadItem,
  type VisualizerConfig,
} from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, Input, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi } from "@/lib/session";
import { uploadAsset } from "./upload-client";
import { VisualizerPicker, DEFAULT_VISUALIZER } from "./VisualizerPicker";
import {
  EMPTY_ATTESTATION,
  RightsAttestationFields,
  isAttestationComplete,
  toRightsAttestation,
  type AttestationState,
} from "./RightsAttestationFields";
import { StatusBadge } from "./StatusBadge";
import { batchPercent, detectProvider } from "./logic";

const POLL_MS = 3000;

interface BulkRow {
  key: string;
  file: File;
  title: string;
  /** Optional pasted public Spotify/SoundCloud link to attach as metadata. */
  link: string;
}

function titleFromFile(name: string): string {
  return name.replace(/\.[^.]+$/, "").replace(/[_-]+/g, " ").trim() || name;
}

type Phase = "form" | "working" | "processing";

/**
 * Super-Upload ($19.99 entitlement) / bulk publishing (SPEC §10, §18). Uploads
 * the artist's OWN masters and optionally attaches pasted public
 * Spotify/SoundCloud links as metadata — NEVER pulling audio from streaming
 * (game audio is the master). The loading bar is driven by REAL server batch
 * progress (`GET /processing?batch_id=`), polled until done — no fabricated
 * completion. Bulk uses the SAME pipeline as single uploads.
 */
export function BulkUploadFlow({ hasSuperUpload }: { hasSuperUpload: boolean }) {
  const api = useApi();
  const toast = useToast();

  const [phase, setPhase] = useState<Phase>("form");
  const [rows, setRows] = useState<BulkRow[]>([]);
  const [visualizer, setVisualizer] = useState<VisualizerConfig>(DEFAULT_VISUALIZER);
  const [attestation, setAttestation] = useState<AttestationState>(EMPTY_ATTESTATION);
  const [error, setError] = useState<string | null>(null);

  const [batchId, setBatchId] = useState<string | null>(null);
  const [batch, setBatch] = useState<BatchStatusT | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const rights = toRightsAttestation(attestation);
  const canSubmit = rows.length > 0 && isAttestationComplete(attestation);

  const addFiles = useCallback((files: FileList | null) => {
    if (!files) return;
    const next: BulkRow[] = Array.from(files).map((file, i) => ({
      key: `${Date.now()}-${i}-${file.name}`,
      file,
      title: titleFromFile(file.name),
      link: "",
    }));
    setRows((prev) => [...prev, ...next]);
  }, []);

  const patchRow = useCallback((key: string, patch: Partial<BulkRow>) => {
    setRows((prev) => prev.map((r) => (r.key === key ? { ...r, ...patch } : r)));
  }, []);

  const removeRow = useCallback((key: string) => {
    setRows((prev) => prev.filter((r) => r.key !== key));
  }, []);

  // Poll overall batch progress until every job is terminal.
  useEffect(() => {
    if (phase !== "processing" || !batchId) return;
    let cancelled = false;
    const tick = async () => {
      try {
        const next = await api.request("/processing", {
          method: "GET",
          query: { batch_id: batchId },
          schema: BatchProcessingStatusResponse,
        });
        if (cancelled) return;
        setBatch(next);
        if (next.in_progress > 0) timer.current = setTimeout(tick, POLL_MS);
      } catch {
        if (!cancelled) timer.current = setTimeout(tick, POLL_MS * 2);
      }
    };
    void tick();
    return () => {
      cancelled = true;
      if (timer.current) clearTimeout(timer.current);
    };
  }, [phase, batchId, api]);

  const onSubmit = useCallback(async () => {
    if (!rights || rows.length === 0) {
      setError("Add at least one master and complete the rights attestation.");
      return;
    }
    setError(null);
    setPhase("working");
    try {
      // Upload every master; keep the pasted link alongside for post-create attach.
      const prepared: Array<{ item: BulkUploadItem; link: string }> = [];
      for (const row of rows) {
        const { assetId } = await uploadAsset(api, "master", row.file);
        prepared.push({ item: { title: row.title.trim() || row.file.name, master_asset_id: assetId }, link: row.link.trim() });
      }

      const result = await api.request("/songs/bulk", {
        method: "POST",
        body: {
          items: prepared.map((p) => p.item),
          shared_visualizer: visualizer,
          rights,
        },
        schema: BulkUploadResponse,
      });

      // Attach pasted public links as metadata to each created song (SPEC §13).
      await Promise.all(
        result.jobs.map(async (job, i) => {
          const url = prepared[i]?.link ?? "";
          const provider = url ? detectProvider(url) : null;
          if (!provider) return;
          await api
            .request(`/songs/${job.song_id}/external-links`, {
              method: "POST",
              body: { links: [{ provider, url }] },
              schema: ExternalLinksResponse,
            })
            .catch(() => undefined); // metadata is optional; never block the batch
        }),
      );

      setBatchId(result.batch_id);
      setPhase("processing");
      toast.show(`Super-Upload started — ${result.accepted_count} tracks queued.`, { tone: "success" });
    } catch (err) {
      setPhase("form");
      const msg = err instanceof ApiError ? err.message : err instanceof Error ? err.message : "Bulk upload failed.";
      setError(msg);
      toast.show(msg, { tone: "error" });
    }
  }, [api, rights, rows, visualizer, toast]);

  if (!hasSuperUpload) {
    return (
      <Card>
        <CardHeader title="Super-Upload" subtitle="Publish your whole catalog in one workflow." />
        <CardBody>
          <p className="lede">
            Super-Upload is a one-time <span className="money">$19.99</span> entitlement that unlocks
            bulk publishing. Purchase it in the song.money iOS app — it is an Apple In-App Purchase
            and cannot be bought here. (You still spend one upload token per published track.)
          </p>
        </CardBody>
      </Card>
    );
  }

  if (phase === "processing" && batchId) {
    const pct = batch ? batchPercent(batch.overall_progress) : 0;
    return (
      <Card>
        <CardHeader title="Super-Upload in progress" subtitle="Real server batch progress" />
        <CardBody>
          <div
            className="bulk-progress"
            role="progressbar"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={pct}
            aria-label="Batch progress"
          >
            <span className="bulk-progress__fill" style={{ width: `${pct}%` }} />
          </div>
          <p className="bulk-progress__caption" aria-live="polite">
            {pct}% — {batch?.published ?? 0} published, {batch?.failed ?? 0} failed,{" "}
            {batch?.in_progress ?? 0} in progress of {batch?.total ?? rows.length}.
          </p>
          <ul className="bulk-list">
            {(batch?.jobs ?? []).map((j) => (
              <li key={j.job_id} className="bulk-list__item">
                <span>{j.title}</span>
                <StatusBadge status={j.status} />
              </li>
            ))}
          </ul>
        </CardBody>
      </Card>
    );
  }

  return (
    <Card>
      <CardHeader title="Super-Upload" subtitle="Upload many masters with shared settings." />
      <CardBody>
        <input
          type="file"
          accept="audio/*"
          multiple
          aria-label="Add master audio files"
          onChange={(e) => addFiles(e.target.files)}
        />

        {rows.length > 0 && (
          <ul className="bulk-rows">
            {rows.map((row) => (
              <li key={row.key} className="bulk-rows__item">
                <Input
                  aria-label={`Title for ${row.file.name}`}
                  value={row.title}
                  onChange={(e) => patchRow(row.key, { title: e.target.value })}
                  maxLength={200}
                />
                <Input
                  aria-label={`Public link for ${row.file.name}`}
                  placeholder="Optional Spotify / SoundCloud link"
                  value={row.link}
                  onChange={(e) => patchRow(row.key, { link: e.target.value })}
                />
                <Button variant="subtle" size="sm" onClick={() => removeRow(row.key)}>
                  Remove
                </Button>
              </li>
            ))}
          </ul>
        )}

        <VisualizerPicker value={visualizer} onChange={setVisualizer} />
        <RightsAttestationFields value={attestation} onChange={setAttestation} />

        {error && (
          <p className="field__error" role="alert">
            {error}
          </p>
        )}
        <Button block loading={phase === "working"} disabled={!canSubmit} onClick={onSubmit}>
          Upload {rows.length || ""} track{rows.length === 1 ? "" : "s"} &amp; auto-chart
        </Button>
      </CardBody>
    </Card>
  );
}
