import Link from "next/link";
import type { LeaderboardEntry } from "@songmoney/contracts";
import { GradeBadge } from "./GradeBadge";
import { formatAccuracy, formatDifficulty, formatScore, medalFor } from "@/lib/format";

/**
 * The ranked table shared by every board (global / per-song / per-difficulty).
 * Pure/synchronous so it is unit-testable (SPEC §23). Only accepted, non-flagged
 * entries ever reach it — flagging is enforced upstream by the API (SPEC §16).
 */
export function LeaderboardTable({
  entries,
  showSong = false,
  caption,
}: {
  entries: LeaderboardEntry[];
  showSong?: boolean;
  caption?: string;
}) {
  if (entries.length === 0) {
    return (
      <div className="panel empty">
        No ranked scores yet. Be the first to set a time on this board.
      </div>
    );
  }

  return (
    <div className="panel" style={{ overflowX: "auto" }}>
      <table className="board">
        {caption ? <caption>{caption}</caption> : null}
        <thead>
          <tr>
            <th scope="col">#</th>
            <th scope="col">Player</th>
            {showSong ? (
              <th scope="col" className="optional">
                Song
              </th>
            ) : null}
            <th scope="col">Grade</th>
            <th scope="col" className="right">
              Score
            </th>
            <th scope="col" className="right optional">
              Accuracy
            </th>
            <th scope="col" className="right optional">
              Max combo
            </th>
          </tr>
        </thead>
        <tbody>
          {entries.map((e) => (
            <tr key={`${e.rank}-${e.user_id}`} className={e.rank <= 3 ? "is-podium" : undefined}>
              <td className="board__rank">
                {medalFor(e.rank)} {e.rank}
              </td>
              <td className="board__player">
                <Link href={`/players/${encodeURIComponent(e.handle)}`}>{e.handle}</Link>
                <div style={{ display: "flex", gap: 5, marginTop: 4 }}>
                  {e.perfect_play ? (
                    <span className="chip chip--amber">Perfect</span>
                  ) : e.full_combo ? (
                    <span className="chip chip--violet">Full combo</span>
                  ) : null}
                </div>
              </td>
              {showSong ? (
                <td className="optional">
                  {e.song_id && e.song_title ? (
                    <Link href={`/songs/${e.song_id}`}>{e.song_title}</Link>
                  ) : (
                    <span className="muted">—</span>
                  )}
                  {e.difficulty ? (
                    <div className="muted">{formatDifficulty(e.difficulty)}</div>
                  ) : null}
                </td>
              ) : null}
              <td>
                <GradeBadge grade={e.grade} />
              </td>
              <td className="board__score">{formatScore(e.score)}</td>
              <td className="board__num optional">{formatAccuracy(e.accuracy)}</td>
              <td className="board__num optional">{e.max_combo.toLocaleString("en-US")}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
