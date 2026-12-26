import type { Grade } from "@songmoney/contracts";

/** A coloured letter-grade badge (SPEC §4 D→S). */
export function GradeBadge({ grade, large = false }: { grade: Grade; large?: boolean }) {
  return (
    <span
      className={`grade grade--${grade}${large ? " grade--lg" : ""}`}
      aria-label={`Grade ${grade}`}
      title={`Grade ${grade}`}
    >
      {grade}
    </span>
  );
}
