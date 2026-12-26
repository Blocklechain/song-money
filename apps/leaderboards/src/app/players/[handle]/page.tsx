import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { getPlayer } from "@/lib/api";
import { PlayerBests } from "@/components/PlayerBests";
import { GradeBadge } from "@/components/GradeBadge";
import { StatRow, Stat } from "@/components/Stat";
import { DownloadCta } from "@/components/DownloadCta";
import { formatAccuracy } from "@/lib/format";

export const dynamic = "force-dynamic";

type Params = { handle: string };

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { handle } = await params;
  const player = await getPlayer(handle);
  if (!player) return { title: "Player not found" };
  const title = `${player.handle} — player profile`;
  const description = `${player.handle} on song.money Rhythm: ${player.stats.rank_tier} tier, level ${player.stats.level}, ${player.stats.full_combos} full combos. See their best ranked scores.`;
  return {
    title,
    description,
    alternates: { canonical: `/players/${encodeURIComponent(player.handle)}` },
    openGraph: { title, description, type: "profile", url: `/players/${encodeURIComponent(player.handle)}` },
    twitter: { card: "summary", title, description },
  };
}

export default async function PlayerProfilePage({ params }: { params: Promise<Params> }) {
  const { handle } = await params;
  const player = await getPlayer(handle);
  if (!player) notFound();

  const { stats } = player;

  return (
    <div className="container">
      <nav className="breadcrumb" aria-label="Breadcrumb">
        <Link href="/">Rankings</Link>
        <span aria-hidden="true">/</span>
        <span>Players</span>
        <span aria-hidden="true">/</span>
        <span>{player.handle}</span>
      </nav>

      <section className="section" style={{ paddingTop: 8 }}>
        <div className="panel profile-head">
          <div className="avatar" aria-hidden="true">
            {player.handle.charAt(0).toUpperCase()}
          </div>
          <div style={{ flex: 1, minWidth: 200 }}>
            <h1 className="profile-head__name">{player.handle}</h1>
            <p style={{ margin: "4px 0 0", color: "var(--text-dim)" }}>
              <span className="tier">{stats.rank_tier}</span> · Level {stats.level} ·{" "}
              {stats.stars.toLocaleString("en-US")} ★
            </p>
          </div>
          {stats.best_grade ? (
            <div style={{ textAlign: "center" }}>
              <GradeBadge grade={stats.best_grade} large />
              <div className="stat__label" style={{ marginTop: 6 }}>
                Best grade
              </div>
            </div>
          ) : null}
        </div>
      </section>

      <section className="section" style={{ paddingTop: 0 }}>
        <StatRow>
          <Stat value={stats.ranked_submissions.toLocaleString("en-US")} label="Ranked scores" />
          <Stat value={stats.full_combos.toLocaleString("en-US")} label="Full combos" />
          <Stat value={stats.perfect_plays.toLocaleString("en-US")} label="Perfect plays" />
          <Stat
            value={stats.avg_accuracy != null ? formatAccuracy(stats.avg_accuracy) : "—"}
            label="Avg accuracy"
          />
          <Stat value={stats.xp.toLocaleString("en-US")} label="XP" />
        </StatRow>
      </section>

      <section className="section">
        <div className="section__head">
          <h2>Best scores</h2>
        </div>
        <PlayerBests bests={player.best_entries} />
      </section>

      <DownloadCta />
    </div>
  );
}
