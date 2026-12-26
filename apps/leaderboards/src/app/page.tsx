import type { Metadata } from "next";
import Link from "next/link";
import { getLeaderboard, listSongs } from "@/lib/api";
import { LeaderboardTable } from "@/components/LeaderboardTable";
import { SongGrid } from "@/components/SongGrid";
import { GlobalScopeTabs } from "@/components/ScopeTabs";
import { DownloadCta } from "@/components/DownloadCta";
import { config } from "@/lib/config";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Global rankings",
  description:
    "The top players across every song.money Rhythm chart. Server-verified high scores, updated as new runs land.",
  alternates: { canonical: "/" },
};

export default async function HomePage() {
  const [board, songs] = await Promise.all([
    getLeaderboard({ scope: "global", limit: 50 }),
    listSongs(8),
  ]);

  return (
    <div className="container">
      <section className="hero">
        <p className="eyebrow">song.money Rhythm · Global leaderboard</p>
        <h1>The world&apos;s best rhythm runs, verified.</h1>
        <p>
          Every ranked score here is recomputed on the server from the actual gameplay, replayed
          against the published chart — so the number you see is the number that was earned.
        </p>
        <div className="hero__cta">
          <a className="btn btn--primary" href={config.gameDownloadUrl}>
            Download &amp; compete
          </a>
          <Link className="btn btn--ghost" href="/songs">
            Browse songs
          </Link>
        </div>
      </section>

      <section className="section">
        <div className="section__head">
          <h2>Top players</h2>
          <GlobalScopeTabs active="global" />
        </div>
        <LeaderboardTable
          entries={board.entries}
          showSong
          caption="Best single-chart score per player, across all songs and difficulties."
        />
      </section>

      <section className="section">
        <div className="section__head">
          <h2>Popular songs</h2>
          <Link href="/songs">All songs →</Link>
        </div>
        <SongGrid songs={songs.items} />
      </section>

      <DownloadCta />
    </div>
  );
}
