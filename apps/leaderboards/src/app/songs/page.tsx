import type { Metadata } from "next";
import { listSongs } from "@/lib/api";
import { SongGrid } from "@/components/SongGrid";
import { DownloadCta } from "@/components/DownloadCta";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: "Songs",
  description:
    "Browse every published song.money Rhythm track and jump into its leaderboard — global best times and per-difficulty rankings.",
  alternates: { canonical: "/songs" },
};

export default async function SongsPage() {
  const songs = await listSongs(48);

  return (
    <div className="container">
      <section className="section" style={{ paddingTop: 40 }}>
        <p className="eyebrow">Catalog</p>
        <div className="section__head">
          <h2>All songs</h2>
        </div>
        <p className="lede" style={{ marginBottom: 20 }}>
          Pick a track to see who tops its charts. Each song ranks on Easy, Medium and Hard.
        </p>
        <SongGrid songs={songs.items} />
      </section>
      <DownloadCta />
    </div>
  );
}
