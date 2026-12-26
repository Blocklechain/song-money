import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Difficulty } from "@songmoney/contracts";
import { getLeaderboard, getSong } from "@/lib/api";
import { LeaderboardTable } from "@/components/LeaderboardTable";
import { DifficultyTabs } from "@/components/ScopeTabs";
import { StatRow, Stat } from "@/components/Stat";
import { DownloadCta } from "@/components/DownloadCta";
import { formatDifficulty } from "@/lib/format";

export const dynamic = "force-dynamic";

type Params = { songId: string; difficulty: string };

function parseDifficulty(raw: string): Difficulty | null {
  const parsed = Difficulty.safeParse(raw);
  return parsed.success ? parsed.data : null;
}

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { songId, difficulty } = await params;
  const diff = parseDifficulty(difficulty);
  const song = await getSong(songId);
  if (!song || !diff) return { title: "Leaderboard not found" };
  const title = `${song.title} — ${formatDifficulty(diff)} leaderboard`;
  const description = `Top ${formatDifficulty(diff)} scores for “${song.title}” by ${song.artist.display_name} on song.money Rhythm.`;
  return {
    title,
    description,
    alternates: { canonical: `/songs/${songId}/${diff}` },
    openGraph: { title, description, url: `/songs/${songId}/${diff}` },
    twitter: { card: "summary_large_image", title, description },
  };
}

export default async function DifficultyLeaderboardPage({ params }: { params: Promise<Params> }) {
  const { songId, difficulty } = await params;
  const diff = parseDifficulty(difficulty);
  if (!diff) notFound();

  const song = await getSong(songId);
  if (!song) notFound();

  const board = await getLeaderboard({ scope: "difficulty", songId, difficulty: diff, limit: 100 });

  return (
    <div className="container">
      <nav className="breadcrumb" aria-label="Breadcrumb">
        <Link href="/">Rankings</Link>
        <span aria-hidden="true">/</span>
        <Link href="/songs">Songs</Link>
        <span aria-hidden="true">/</span>
        <Link href={`/songs/${songId}`}>{song.title}</Link>
        <span aria-hidden="true">/</span>
        <span>{formatDifficulty(diff)}</span>
      </nav>

      <section className="section" style={{ paddingTop: 8 }}>
        <p className="eyebrow">{formatDifficulty(diff)} chart</p>
        <h1 style={{ fontSize: "clamp(1.8rem,5vw,2.8rem)", margin: "0 0 6px", letterSpacing: "-0.02em" }}>
          {song.title}
        </h1>
        <p className="lede" style={{ marginBottom: 18 }}>
          by <strong>{song.artist.display_name}</strong> ·{" "}
          {board.chart_version != null ? `chart v${board.chart_version}` : "current chart"}
        </p>

        <StatRow>
          <Stat value={formatDifficulty(diff)} label="Difficulty" />
          <Stat value={board.total ?? board.entries.length} label="Ranked scores" />
          <Stat
            value={board.entries[0] ? board.entries[0].score.toLocaleString("en-US") : "—"}
            label="Top score"
          />
        </StatRow>
      </section>

      <section className="section">
        <div className="section__head">
          <h2>{formatDifficulty(diff)} rankings</h2>
          <DifficultyTabs songId={songId} available={song.difficulties} active={diff} />
        </div>
        <LeaderboardTable
          entries={board.entries}
          caption={`Every ranked ${formatDifficulty(diff)} score on this chart (version ${board.chart_version ?? "current"}), highest first.`}
        />
      </section>

      <DownloadCta />
    </div>
  );
}
