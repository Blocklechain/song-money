import type { SongStatus } from "@songmoney/contracts";
import { statusTone } from "./logic";

const LABELS: Record<SongStatus, string> = {
  processing: "Processing",
  ready: "Ready",
  published: "Published",
  failed: "Failed",
  unpublished: "Unpublished",
  removed: "Removed",
};

/** A small status pill for a song's lifecycle state (presentational). */
export function StatusBadge({ status }: { status: SongStatus }) {
  const tone = statusTone(status);
  return (
    <span className={`status-badge status-badge--${tone}`} data-tone={tone}>
      {LABELS[status]}
    </span>
  );
}
