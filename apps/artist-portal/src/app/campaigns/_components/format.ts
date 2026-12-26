/**
 * PORTAL CAMPAIGNS — pure, framework-free helpers (SPEC §11).
 *
 * These are presentation + client-side-validation helpers only. They NEVER
 * compute authoritative campaign state: the effective status, `featured` flag,
 * participation totals and leaderboard rankings are all SERVER-derived (SPEC
 * §16). `campaignStatusFromServerTime` is imported from `@songmoney/contracts`
 * (the one mirrored derivation shared by server, game and portal) and is used
 * ONLY to label a summary the server already stamped — see `displayStatus`.
 *
 * Kept side-effect-free so the maker/console render tests can assert them
 * directly without a DOM.
 */
import type { CampaignStatus } from "@songmoney/contracts";

/** Human label for each lifecycle/effective status (SPEC §11 status chips). */
export const STATUS_LABEL: Record<CampaignStatus, string> = {
  draft: "Draft",
  scheduled: "Scheduled",
  active: "Active",
  expired: "Expired",
  archived: "Archived",
};

/** Chip tone per status (maps to the module CSS `chip--*` classes). */
export type ChipTone = "neutral" | "info" | "success" | "warn";
export const STATUS_TONE: Record<CampaignStatus, ChipTone> = {
  draft: "neutral",
  scheduled: "info",
  active: "success",
  expired: "warn",
  archived: "neutral",
};

/** A campaign whose server-derived window is terminal / not editable. */
export function isReadOnlyStatus(status: CampaignStatus): boolean {
  return status === "expired" || status === "archived";
}

/**
 * Mirror of the server's `assertWindowValid` (campaigns/rules.ts): the end must
 * not precede the start. Returns a user-facing message or `null` when valid, so
 * the maker/console can block publish BEFORE a round-trip. The server re-checks
 * — this never grants validity, it only fails fast (SPEC §16).
 */
export function validateWindow(startsAt: string | null, endsAt: string | null): string | null {
  if (startsAt && Number.isNaN(Date.parse(startsAt))) return "Start date is not a valid date.";
  if (endsAt && Number.isNaN(Date.parse(endsAt))) return "End date is not a valid date.";
  if (startsAt && endsAt && Date.parse(endsAt) < Date.parse(startsAt)) {
    return "Campaign end must not precede its start.";
  }
  return null;
}

/**
 * Convert a browser `<input type="datetime-local">` value (local wall-clock, no
 * zone) to an offset-bearing ISO string accepted by the contract `IsoTimestamp`
 * (`z.string().datetime({ offset: true })`). Empty input → `null` (the contract
 * treats a null bound as "open").
 */
export function localToIso(local: string): string | null {
  if (!local) return null;
  const ms = Date.parse(local);
  if (Number.isNaN(ms)) return null;
  return new Date(ms).toISOString();
}

/** Inverse of {@link localToIso} for pre-filling a datetime-local input. */
export function isoToLocal(iso: string | null): string {
  if (!iso) return "";
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) return "";
  const d = new Date(ms);
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(
    d.getMinutes(),
  )}`;
}

/** Friendly absolute date-time for display (empty bound → "open"). */
export function formatDateTime(iso: string | null, openLabel = "Open"): string {
  if (!iso) return openLabel;
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) return openLabel;
  return new Date(ms).toLocaleString(undefined, {
    year: "numeric",
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

/** Compact "starts → ends" window summary for list rows / detail headers. */
export function formatWindow(startsAt: string | null, endsAt: string | null): string {
  return `${formatDateTime(startsAt, "Starts with launch")} → ${formatDateTime(endsAt, "No end")}`;
}

/**
 * Human "time remaining" relative to a SERVER-provided `now` (SPEC §11: the
 * countdown is derived from the server clock passed in `CampaignDetail.server_time`,
 * never the device clock). Returns `null` when there is no future end.
 */
export function timeRemaining(endsAt: string | null, serverNowIso: string): string | null {
  if (!endsAt) return null;
  const end = Date.parse(endsAt);
  const now = Date.parse(serverNowIso);
  if (Number.isNaN(end) || Number.isNaN(now) || end <= now) return null;
  let secs = Math.floor((end - now) / 1000);
  const days = Math.floor(secs / 86400);
  secs -= days * 86400;
  const hours = Math.floor(secs / 3600);
  secs -= hours * 3600;
  const mins = Math.floor(secs / 60);
  if (days > 0) return `${days}d ${hours}h remaining`;
  if (hours > 0) return `${hours}h ${mins}m remaining`;
  return `${mins}m remaining`;
}

/**
 * The entitlement/cost summary shown BEFORE publish (SPEC §11 "shows token/
 * entitlement cost before publish"). Launching a campaign charges the artist
 * NOTHING: the promoted songs already consumed their upload tokens when they
 * reached `published` (SPEC §10). The meaningful "cost" a campaign carries is
 * the free-unlock exposure — flagged tracks are free for players to unlock
 * during the window (source `free_campaign`), so the artist forgoes those unlock
 * tokens. This is derived locally for display only; the server is authoritative.
 */
export interface CampaignCostSummary {
  /** Upload/unlock tokens charged to the artist to launch (always 0). */
  tokenCharge: number;
  trackCount: number;
  freeUnlockCount: number;
  note: string;
}

export function computeCampaignCost(input: {
  trackCount: number;
  freeUnlockCount: number;
}): CampaignCostSummary {
  const { trackCount, freeUnlockCount } = input;
  const note =
    freeUnlockCount > 0
      ? `${freeUnlockCount} of ${trackCount} track${trackCount === 1 ? "" : "s"} will be free to unlock during the window — players unlock these without spending unlock tokens.`
      : "No free-unlock tracks — players unlock these songs normally.";
  return { tokenCharge: 0, trackCount, freeUnlockCount, note };
}

/** The ten visualizer modes in catalog order (SPEC §7), with display labels. */
export const VISUALIZER_MODE_OPTIONS: ReadonlyArray<{ value: string; label: string }> = [
  { value: "bars", label: "1 · Bars (default)" },
  { value: "waveform", label: "2 · Waveform" },
  { value: "radial", label: "3 · Radial" },
  { value: "particles", label: "4 · Particles" },
  { value: "tunnel", label: "5 · Tunnel" },
  { value: "starfield", label: "6 · Starfield" },
  { value: "liquid", label: "7 · Liquid" },
  { value: "pulsegrid", label: "8 · Pulse Grid" },
  { value: "terrain", label: "9 · Terrain" },
  { value: "nebula", label: "10 · Nebula" },
];

export const VISUALIZER_INTENSITY_OPTIONS: ReadonlyArray<{ value: string; label: string }> = [
  { value: "subtle", label: "Subtle (reduced effects)" },
  { value: "standard", label: "Standard" },
  { value: "intense", label: "Intense" },
];

/** Campaign goal kinds (SPEC §11) with artist-facing labels. */
export const GOAL_KIND_OPTIONS: ReadonlyArray<{ value: string; label: string }> = [
  { value: "complete_all", label: "Complete all three difficulties of any track" },
  { value: "complete_every_track", label: "Complete every track in the campaign" },
  { value: "s_grade_any", label: "Earn an S grade on any track" },
  { value: "full_combo", label: "Full-combo any track" },
  { value: "finish_on_hard", label: "Finish any track on Hard" },
];
