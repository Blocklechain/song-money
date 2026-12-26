import Link from "next/link";
import { config } from "@/lib/config";

export function SiteHeader() {
  return (
    <header className="site-header">
      <div className="container site-header__inner">
        <Link href="/" className="brand" aria-label={`${config.siteName} leaderboards home`}>
          <span className="brand__mark" aria-hidden="true" />
          <span>
            song.money <span className="brand__sub">Rhythm</span>
          </span>
        </Link>
        <nav className="site-nav" aria-label="Primary">
          <Link href="/">Rankings</Link>
          <Link href="/songs" className="optional">
            Songs
          </Link>
          <a className="btn btn--primary" href={config.gameDownloadUrl}>
            Play free
          </a>
        </nav>
      </div>
    </header>
  );
}
