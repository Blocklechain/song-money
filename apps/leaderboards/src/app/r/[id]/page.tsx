import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { getShare } from "@/lib/api";
import { GradeBadge } from "@/components/GradeBadge";
import { StatRow, Stat } from "@/components/Stat";
import { DownloadCta } from "@/components/DownloadCta";
import { config } from "@/lib/config";
import { formatAccuracy, formatDifficulty, formatRank, formatScore } from "@/lib/format";

export const dynamic = "force-dynamic";

type Params = { id: string };

function shareSummary(r: NonNullable<Awaited<ReturnType<typeof getShare>>>): string {
  const bits = [
    `${formatScore(r.score)} pts`,
    `${formatAccuracy(r.accuracy)} · Grade ${r.grade}`,
  ];
  if (r.perfect_play) bits.push("Perfect play");
  else if (r.full_combo) bits.push("Full combo");
  if (r.rank != null) bits.push(`${formatRank(r.rank)} place`);
  return bits.join(" · ");
}

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { id } = await params;
  const r = await getShare(id);
  if (!r) return { title: "Result not found", robots: { index: false } };
  const title = `${r.user_handle} — ${formatScore(r.score)} on ${r.song_title}`;
  const description = `${r.user_handle} scored ${shareSummary(r)} on “${r.song_title}” by ${r.artist_name} (${formatDifficulty(r.difficulty)}) in song.money Rhythm.`;
  return {
    title,
    description,
    alternates: { canonical: r.share_path },
    openGraph: {
      title,
      description,
      type: "article",
      url: r.share_path,
    },
    twitter: { card: "summary_large_image", title, description },
  };
}

export default async function ResultSharePage({ params }: { params: Promise<Params> }) {
  const { id } = await params;
  const r = await getShare(id);
  if (!r) notFound();

  return (
    <div className="container">
      <nav className="breadcrumb" aria-label="Breadcrumb">
        <Link href="/">Rankings</Link>
        <span aria-hidden="true">/</span>
        <Link href={`/songs/${r.song_id}`}>{r.song_title}</Link>
        <span aria-hidden="true">/</span>
        <span>Result</span>
      </nav>

      <section className="section" style={{ paddingTop: 8 }}>
        <div className="panel result-card">
          <div>
            <p className="eyebrow">Ranked result · {formatDifficulty(r.difficulty)}</p>
            <h1 style={{ margin: "0 0 4px", fontSize: "clamp(1.5rem,4vw,2.2rem)", letterSpacing: "-0.02em" }}>
              <Link href={`/players/${encodeURIComponent(r.user_handle)}`}>{r.user_handle}</Link> on{" "}
              <Link href={`/songs/${r.song_id}`}>{r.song_title}</Link>
            </h1>
            <p className="lede" style={{ margin: 0 }}>
              by {r.artist_name} · chart v{r.chart_version}
            </p>
          </div>

          <div className="result-top">
            <GradeBadge grade={r.grade} large />
            <div>
              <div className="result-score">{formatScore(r.score)}</div>
              <div className="stat__label">Final score</div>
            </div>
            <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
              {r.perfect_play ? (
                <span className="chip chip--amber">Perfect play</span>
              ) : r.full_combo ? (
                <span className="chip chip--violet">Full combo</span>
              ) : null}
              {r.rank != null ? <span className="chip">{formatRank(r.rank)} on chart</span> : null}
            </div>
          </div>

          <StatRow>
            <Stat value={formatAccuracy(r.accuracy)} label="Accuracy" />
            <Stat value={`Grade ${r.grade}`} label="Grade" />
            <Stat value={r.max_combo.toLocaleString("en-US")} label="Max combo" />
            <Stat value={r.rank != null ? formatRank(r.rank) : "—"} label="Chart rank" />
          </StatRow>

          <div style={{ display: "flex", gap: 12, flexWrap: "wrap" }}>
            <a className="btn btn--primary" href={config.gameDownloadUrl}>
              Beat this score →
            </a>
            <Link className="btn btn--ghost" href={`/songs/${r.song_id}/${r.difficulty}`}>
              View {formatDifficulty(r.difficulty)} leaderboard
            </Link>
          </div>
        </div>
      </section>

      <DownloadCta />
    </div>
  );
}
