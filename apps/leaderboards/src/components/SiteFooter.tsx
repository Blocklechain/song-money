import Link from "next/link";
import { config } from "@/lib/config";

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="container site-footer__inner">
        <div>
          <strong>song.money Rhythm</strong> — competitive leaderboards.
          <br />
          Scores are recomputed server-side from gameplay for competitive integrity.
        </div>
        <div style={{ display: "flex", gap: 18, flexWrap: "wrap" }}>
          <Link href="/">Rankings</Link>
          <Link href="/songs">Songs</Link>
          <a href={config.gameDownloadUrl}>Download the game</a>
        </div>
      </div>
    </footer>
  );
}
