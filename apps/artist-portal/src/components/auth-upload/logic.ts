/**
 * Pure presentation logic for the auth/upload screens (no React, no network) so
 * it is unit testable. The server remains the sole authority (SPEC §16); none
 * of this computes balances, scores, or progression — it only maps
 * server-returned state to labels and gates destructive UI actions.
 */
import type { ProcessingState, SongStatus } from "@songmoney/contracts";
import { PROCESSING_STATE_ORDER } from "@songmoney/contracts";
import { PROVIDER_HOSTS, type ExternalLinkProvider } from "@songmoney/contracts";

/** Human-readable label for each pipeline state (SPEC §18, 15 steps). */
export const PROCESSING_STATE_LABELS: Record<ProcessingState, string> = {
  upload_initiated: "Upload initiated",
  upload_completed: "Upload completed",
  file_validation: "Validating file",
  rights_attestation_recorded: "Rights attestation recorded",
  metadata_extraction: "Extracting metadata",
  audio_transcoding: "Transcoding audio",
  preview_generation: "Generating preview",
  audio_analysis: "Analyzing audio",
  chart_easy: "Charting — Easy",
  chart_medium: "Charting — Medium",
  chart_hard: "Charting — Hard",
  quality_validation: "Quality validation",
  moderation_eligibility: "Moderation review",
  ready_for_publication: "Ready to publish",
  published: "Published",
  failed: "Failed",
};

export interface PipelineProgress {
  step: number | null;
  total: 15;
  /** 0..1 fraction of the happy path complete (0 when failed). */
  fraction: number;
  failed: boolean;
  published: boolean;
  /** Reached `ready_for_publication` (awaiting the artist's publish). */
  readyToPublish: boolean;
}

/** Derive progress-bar state from a server processing state + its step. */
export function pipelineProgress(state: ProcessingState, step: number | null): PipelineProgress {
  const total = 15 as const;
  const failed = state === "failed";
  const published = state === "published";
  const idx = PROCESSING_STATE_ORDER.indexOf(state);
  const resolvedStep = step ?? (idx === -1 ? null : idx + 1);
  const fraction = failed || resolvedStep === null ? 0 : Math.min(1, resolvedStep / total);
  return {
    step: resolvedStep,
    total,
    fraction,
    failed,
    published,
    readyToPublish: state === "ready_for_publication",
  };
}

/** A song status is one the artist can publish from (ready, not yet published). */
export function isPublishable(status: SongStatus): boolean {
  return status === "ready";
}

/** Short tone for a song status badge. */
export function statusTone(status: SongStatus): "info" | "success" | "error" | "muted" {
  switch (status) {
    case "published":
      return "success";
    case "failed":
    case "removed":
      return "error";
    case "ready":
      return "info";
    default:
      return "muted";
  }
}

/**
 * Account-deletion confirmation gate (SPEC §14): the typed value must EXACTLY
 * equal the account username before the destructive call is allowed. This only
 * guards the client button; the server independently re-checks `confirm_username`.
 */
export function canConfirmDeletion(typed: string, username: string): boolean {
  return typed.length > 0 && typed === username;
}

/**
 * Best-effort client hint for which allowlisted provider a pasted URL belongs
 * to (SPEC §13). This is a UX convenience only — the SERVER validator
 * (`POST /external-links/validate`) is authoritative, and a null here never
 * blocks pasting a link (oEmbed/validation is never required to save).
 */
export function detectProvider(url: string): ExternalLinkProvider | null {
  let host: string;
  try {
    host = new URL(url.trim()).hostname.toLowerCase();
  } catch {
    return null;
  }
  for (const provider of Object.keys(PROVIDER_HOSTS) as ExternalLinkProvider[]) {
    if (PROVIDER_HOSTS[provider].some((h) => host === h || host.endsWith(`.${h}`))) {
      return provider;
    }
  }
  return null;
}

/** Overall progress of a bulk/super-upload batch as a 0..100 integer percent. */
export function batchPercent(overallProgress: number): number {
  return Math.round(Math.max(0, Math.min(1, overallProgress)) * 100);
}
