import Link from "next/link";
import type { Difficulty } from "@songmoney/contracts";
import { formatDifficulty } from "@/lib/format";

/** Global / per-song scope switch on the home board. */
export function GlobalScopeTabs({ active }: { active: "global" }) {
  return (
    <div className="scope-tabs" role="tablist" aria-label="Leaderboard scope">
      <Link href="/" className="is-active" aria-current={active === "global"}>
        Global
      </Link>
      <Link href="/songs">By song</Link>
    </div>
  );
}

/** Difficulty switch on a per-song page. */
export function DifficultyTabs({
  songId,
  available,
  active,
}: {
  songId: string;
  available: Difficulty[];
  active: Difficulty | null;
}) {
  return (
    <div className="scope-tabs" role="tablist" aria-label="Difficulty">
      <Link
        href={`/songs/${songId}`}
        className={active === null ? "is-active" : undefined}
        aria-current={active === null}
      >
        Best overall
      </Link>
      {available.map((d) => (
        <Link
          key={d}
          href={`/songs/${songId}/${d}`}
          className={active === d ? "is-active" : undefined}
          aria-current={active === d}
        >
          {formatDifficulty(d)}
        </Link>
      ))}
    </div>
  );
}
