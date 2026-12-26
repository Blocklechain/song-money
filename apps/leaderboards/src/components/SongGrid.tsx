import Link from "next/link";
import type { CatalogSong } from "@songmoney/contracts";
import { formatDuration } from "@/lib/format";

export function SongGrid({ songs }: { songs: CatalogSong[] }) {
  if (songs.length === 0) {
    return <div className="panel empty">No published songs yet.</div>;
  }
  return (
    <div className="song-grid">
      {songs.map((s) => (
        <Link key={s.song_id} href={`/songs/${s.song_id}`} className="song-card">
          <div className="song-card__art" aria-hidden="true">
            {s.title.charAt(0).toUpperCase()}
          </div>
          <div>
            <div className="song-card__title">{s.title}</div>
            <div className="song-card__artist">{s.artist.display_name}</div>
          </div>
          <div className="song-card__meta">
            <span className="chip chip--violet">{s.popularity.tier}</span>
            <span className="chip">{formatDuration(s.duration_ms)}</span>
            {s.difficulties.length > 0 ? (
              <span className="chip">{s.difficulties.length} charts</span>
            ) : null}
          </div>
        </Link>
      ))}
    </div>
  );
}
