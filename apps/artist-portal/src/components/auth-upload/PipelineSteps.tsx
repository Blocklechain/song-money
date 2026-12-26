"use client";

import type { ProcessingState } from "@songmoney/contracts";
import { Button } from "@/components/ui";
import { PROCESSING_STATE_LABELS, pipelineProgress } from "./logic";

export interface PipelineStepsProps {
  state: ProcessingState;
  step: number | null;
  failureReason?: string | null;
  errorMessage?: string | null;
  retryEligible?: boolean;
  /** Called when the artist retries a failed, retry-eligible job (SPEC §18). */
  onRetry?: () => void;
  retrying?: boolean;
}

/**
 * The auto-charting pipeline indicator (SPEC §6, §18). Reflects the
 * SERVER-reported state only — it never fabricates completion. On a failure it
 * surfaces the honest reason and (when eligible) a retry; a failed job never
 * consumed a token (SPEC §10).
 */
export function PipelineSteps({
  state,
  step,
  failureReason,
  errorMessage,
  retryEligible,
  onRetry,
  retrying,
}: PipelineStepsProps) {
  const p = pipelineProgress(state, step);
  const pct = Math.round(p.fraction * 100);

  return (
    <div className="pipeline">
      <div className="pipeline__head">
        <span className="pipeline__label">{PROCESSING_STATE_LABELS[state]}</span>
        <span className="pipeline__count">
          {p.failed ? "Failed" : p.step === null ? "—" : `Step ${p.step} of ${p.total}`}
        </span>
      </div>
      <div
        className={`pipeline__bar ${p.failed ? "is-failed" : p.published ? "is-done" : ""}`}
        role="progressbar"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={pct}
        aria-label="Processing progress"
      >
        <span className="pipeline__fill" style={{ width: `${pct}%` }} />
      </div>

      {p.failed && (
        <div className="pipeline__error" role="alert">
          <p>
            Processing failed{failureReason ? ` — ${failureReason}` : ""}. No upload token was
            consumed.
          </p>
          {errorMessage && <p className="pipeline__detail">{errorMessage}</p>}
          {retryEligible && onRetry && (
            <Button variant="subtle" size="sm" onClick={onRetry} loading={retrying}>
              Retry processing
            </Button>
          )}
        </div>
      )}

      {p.readyToPublish && (
        <p className="pipeline__ready">Auto-charting complete. This track is ready to publish.</p>
      )}
    </div>
  );
}
