/**
 * Honest loading / empty / error states (SPEC §16, §24). The dashboard NEVER
 * fabricates numbers: while a request is in flight it shows a skeleton; a failed
 * request shows the real error + a retry; genuinely empty data shows "zero",
 * never a placeholder figure.
 */
import type { ReactNode } from "react";
import { Button } from "@/components/ui";
import { ApiError, NetworkError } from "@/lib/api";

/** A shimmering skeleton block sized by the caller. */
export function Skeleton({ height = 72, label }: { height?: number; label?: string }) {
  return (
    <div className="sm-skeleton" style={{ height }} role="status" aria-live="polite">
      <span className="sm-sr">{label ?? "Loading…"}</span>
    </div>
  );
}

/** A labelled empty state — used when the server honestly returned no activity. */
export function EmptyState({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="sm-state">
      <span className="sm-state__title">{title}</span>
      {children && <span>{children}</span>}
    </div>
  );
}

/** Turn any thrown value into a human, non-fabricated message. */
export function describeError(err: unknown): string {
  if (err instanceof ApiError) {
    if (err.isUnauthorized) return "Your session expired. Sign in again to view analytics.";
    return err.message || `The analytics API returned an error (${err.status}).`;
  }
  if (err instanceof NetworkError) return "Could not reach the analytics API. Check your connection and retry.";
  if (err instanceof Error) return err.message;
  return "Something went wrong loading analytics.";
}

/** An error state carrying the server's real message and a retry action. */
export function ErrorState({
  error,
  onRetry,
  title = "Couldn't load this data",
}: {
  error: unknown;
  onRetry?: () => void;
  title?: string;
}) {
  return (
    <div className="sm-state" role="alert">
      <span className="sm-state__title">{title}</span>
      <span>{describeError(error)}</span>
      {onRetry && (
        <Button variant="subtle" size="sm" onClick={onRetry}>
          Retry
        </Button>
      )}
    </div>
  );
}
