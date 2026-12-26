"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import type { CampaignSummary } from "@songmoney/contracts";
import { Button } from "@/components/ui";
import type { CampaignsGateway } from "./gateway";
import { useGateway } from "./useGateway";
import { StatusChip } from "./StatusChip";
import { formatWindow } from "./format";
import styles from "./campaigns.module.css";

/**
 * The artist's campaigns with SERVER-derived status chips (SPEC §11). The status
 * shown is `effective_status` as the server computed it — this list never
 * derives active/expired itself; it is display only (SPEC §16).
 */
export function CampaignsList({ gateway: gatewayOverride }: { gateway?: CampaignsGateway } = {}) {
  const gateway = useGateway(gatewayOverride);
  const [items, setItems] = useState<CampaignSummary[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    gateway
      .listMyCampaigns()
      .then((res) => {
        if (!cancelled) setItems(res.items);
      })
      .catch((err: unknown) => {
        if (!cancelled) setError(err instanceof Error ? err.message : "Could not load your campaigns.");
      });
    return () => {
      cancelled = true;
    };
  }, [gateway]);

  return (
    <div className={styles.page}>
      <div className={styles.header}>
        <div>
          <p className="eyebrow">Promotion</p>
          <h1 className={styles.title}>Campaigns</h1>
          <p className="lede">
            Promote a single, EP, album or collection. Campaigns activate and expire by server time.
          </p>
        </div>
        <div className={styles.headerActions}>
          <Link href="/campaigns/new" className="btn btn--primary">
            New campaign
          </Link>
          <Link href="/campaigns/advanced" className="btn btn--subtle">
            Advanced console
          </Link>
        </div>
      </div>

      {error ? (
        <div className={styles.notice}>{error}</div>
      ) : items === null ? (
        <p className={styles.muted}>Loading your campaigns…</p>
      ) : items.length === 0 ? (
        <div className={styles.notice}>
          No campaigns yet. Launch your first one with the{" "}
          <Link href="/campaigns/new">Quick maker</Link> or the{" "}
          <Link href="/campaigns/advanced">Advanced console</Link>.
        </div>
      ) : (
        <div className={styles.cardList}>
          {items.map((c) => (
            <Link key={c.id} href={`/campaigns/${c.id}`} className={styles.listRow}>
              <span className={styles.listMain}>
                <span className={styles.listTitle}>
                  {c.title}
                  {c.featured && <span className={styles.featuredTag}> · Featured</span>}
                </span>
                <span className={styles.listSub}>
                  {c.track_count} track{c.track_count === 1 ? "" : "s"} · {formatWindow(c.starts_at, c.ends_at)}
                </span>
              </span>
              <StatusChip status={c.effective_status} />
            </Link>
          ))}
        </div>
      )}

      <div>
        <Button type="button" variant="ghost" size="sm" disabled>
          <span aria-hidden>↻</span> Status reflects the server clock
        </Button>
      </div>
    </div>
  );
}
