import type { CampaignStatus } from "@songmoney/contracts";
import { STATUS_LABEL, STATUS_TONE } from "./format";
import styles from "./campaigns.module.css";

/**
 * A status chip rendered from a SERVER-derived campaign status (SPEC §11/§16).
 * Display only — the status is computed by the server and passed through; the
 * client never decides whether a campaign is active/expired here.
 */
export function StatusChip({ status }: { status: CampaignStatus }) {
  return (
    <span className={`${styles.chip} ${styles[`chip--${STATUS_TONE[status]}`]}`} data-status={status}>
      {STATUS_LABEL[status]}
    </span>
  );
}
