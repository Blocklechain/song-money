import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { getLeaderboard, getSong } from "@/lib/api";
import { LeaderboardTable } from "@/components/LeaderboardTable";
import { DifficultyTabs } from "@/components/ScopeTabs";
import { StatRow, Stat } from "@/components/Stat";
import { DownloadCta } from "@/components/DownloadCta";
import { formatDuration } from "@/lib/format";

export const dynamic = "force-dynamic";

type Params = { songId: string };

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { songId } = await params;
  const song = await getSong(songId);
  if (!song) return { title: "Song not found" };
  const title = `${song.title} — ${song.artist.display_name}`;
  const description = `Leaderboard for “${song.title}” by ${song.artist.display_name} on song.money Rhythm. See the top ranked scores across every difficulty.`;
  return {
    title,
    description,
    alternates: { canonical: `/songs/${songId}` },
    openGraph: { title, description, type: "music.song", url: `/songs/${songId}` },
    twitter: { card: "summary_large_image", title, description },
  };
}

export default async function SongLeaderboardPage({ params }: { params: Promise<Params> }) {
  const { songId } = await params;
  const song = await getSong(songId);
  if (!song) notFound();

  const board = await getLeaderboard({ scope: "song", songId, limit: 50 });

  return (
    <div className="container">
      <nav className="breadcrumb" aria-label="Breadcrumb">
        <Link href="/">Rankings</Link>
        <span aria-hidden="true">/</span>
        <Link href="/songs">Songs</Link>
        <span aria-hidden="true">/</span>
        <span>{song.title}</span>
      </nav>

      <section className="section" style={{ paddingTop: 8 }}>
        <p className="eyebrow">{song.genre ?? "Song"} leaderboard</p>
        <h1 style={{ fontSize: "clamp(1.8rem,5vw,2.8rem)", margin: "0 0 6px", letterSpacing: "-0.02em" }}>
          {song.title}
        </h1>
        <p className="lede" style={{ marginBottom: 18 }}>
          by <strong>{song.artist.display_name}</strong>
        </p>

        <StatRow>
          <Stat value={formatDuration(song.duration_ms)} label="Duration" />
          <Stat value={song.difficulties.length} label="Difficulties" />
          <Stat value={board.total ?? board.entries.length} label="Ranked players" />
          <Stat value={song.popularity.unique_players} label="Unique players" />
        </StatRow>
      </section>

      <section className="section">
        <div className="section__head">
          <h2>Best scores</h2>
          <DifficultyTabs songId={songId} available={song.difficulties} active={null} />
        </div>
        <LeaderboardTable
          entries={board.entries}
          caption="Each player's best score on this song, across all difficulties."
        />
      </section>

      <DownloadCta />
    </div>
  );
}
