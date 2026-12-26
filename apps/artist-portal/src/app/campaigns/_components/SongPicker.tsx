"use client";

import Link from "next/link";
import type { PortalSong } from "./gateway";
import styles from "./campaigns.module.css";

/** Minutes:seconds from a duration in ms (or "—" when unknown). */
function fmtDuration(ms: number | null): string {
  if (ms == null) return "—";
  const total = Math.round(ms / 1000);
  const m = Math.floor(total / 60);
  const s = total % 60;
  return `${m}:${String(s).padStart(2, "0")}`;
}

/**
 * Multi-select list of the artist's PUBLISHED songs for a campaign tracklist
 * (SPEC §11). Selection order is preserved and surfaced as the 1-based track
 * position — the server assigns positions from this order. A campaign may only
 * promote owned+published songs (server-enforced), so only those are listed.
 */
export function SongPicker({
  songs,
  selectedIds,
  onChange,
}: {
  songs: PortalSong[];
  selectedIds: string[];
  onChange: (ids: string[]) => void;
}) {
  function toggle(id: string) {
    if (selectedIds.includes(id)) {
      onChange(selectedIds.filter((x) => x !== id));
    } else {
      onChange([...selectedIds, id]);
    }
  }

  if (songs.length === 0) {
    return (
      <div className={styles.notice}>
        You have no published songs yet. Publish a track first — then it can join a campaign.{" "}
        <Link href="/upload">Upload a master →</Link>
      </div>
    );
  }

  return (
    <div>
      <div className={styles.songList} role="group" aria-label="Select campaign songs">
        {songs.map((song) => {
          const idx = selectedIds.indexOf(song.song_id);
          const selected = idx >= 0;
          return (
            <label
              key={song.song_id}
              className={`${styles.songRow} ${selected ? styles.songRowSelected : ""}`}
            >
              <input
                type="checkbox"
                checked={selected}
                onChange={() => toggle(song.song_id)}
                aria-label={`Select ${song.title}`}
              />
              <span className={styles.songMeta}>
                <span className={styles.songTitle}>{song.title}</span>
                <span className={styles.songSub}>{fmtDuration(song.duration_ms)}</span>
              </span>
              {selected && <span className={styles.songPos}>Track {idx + 1}</span>}
            </label>
          );
        })}
      </div>
      <p className={styles.stepHint} style={{ marginTop: 8 }}>
        {selectedIds.length} selected · listed in selection order
      </p>
    </div>
  );
}
