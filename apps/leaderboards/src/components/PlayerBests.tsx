import Link from "next/link";
import type { PlayerBestEntry } from "@songmoney/contracts";
import { GradeBadge } from "./GradeBadge";
import { formatAccuracy, formatDifficulty, formatRank, formatScore } from "@/lib/format";

/** A player's best result per chart (SPEC §2C player profiles). */
export function PlayerBests({ bests }: { bests: PlayerBestEntry[] }) {
  if (bests.length === 0) {
    return <div className="panel empty">No ranked results yet.</div>;
  }
  return (
    <div className="panel" style={{ overflowX: "auto" }}>
      <table className="board">
        <thead>
          <tr>
            <th scope="col">Song</th>
            <th scope="col" className="optional">
              Difficulty
            </th>
            <th scope="col">Grade</th>
            <th scope="col" className="right">
              Score
            </th>
            <th scope="col" className="right optional">
              Accuracy
            </th>
            <th scope="col" className="right">
              Rank
            </th>
          </tr>
        </thead>
        <tbody>
          {bests.map((b) => (
            <tr key={`${b.song_id}-${b.difficulty}`}>
              <td className="board__player">
                <Link href={`/songs/${b.song_id}/${b.difficulty}`}>{b.song_title}</Link>
                {b.full_combo || b.perfect_play ? (
                  <div style={{ marginTop: 4 }}>
                    <span className={`chip ${b.perfect_play ? "chip--amber" : "chip--violet"}`}>
                      {b.perfect_play ? "Perfect" : "Full combo"}
                    </span>
                  </div>
                ) : null}
              </td>
              <td className="optional">{formatDifficulty(b.difficulty)}</td>
              <td>
                <GradeBadge grade={b.grade} />
              </td>
              <td className="board__score">{formatScore(b.score)}</td>
              <td className="board__num optional">{formatAccuracy(b.accuracy)}</td>
              <td className="board__num">{b.rank != null ? formatRank(b.rank) : "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
