import { ImageResponse } from "next/og";
import { getShare } from "@/lib/api";
import { formatAccuracy, formatDifficulty, formatRank, formatScore } from "@/lib/format";
import { config } from "@/lib/config";

export const runtime = "nodejs";
export const alt = "Ranked result — song.money Rhythm";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

/**
 * Per-result social-share card (SPEC §2C "shareable results" + social previews).
 * Rendered on demand for `/r/<id>`; a missing/flagged result falls back to a
 * generic branded card rather than failing.
 */
export default async function ResultOgImage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  let r: Awaited<ReturnType<typeof getShare>> = null;
  try {
    r = await getShare(id);
  } catch {
    r = null;
  }

  const base = {
    width: "100%",
    height: "100%",
    display: "flex",
    flexDirection: "column" as const,
    padding: "72px",
    background: "linear-gradient(135deg, #05060d 0%, #130f2e 55%, #2a0f33 100%)",
    color: "#f1f0ff",
    fontFamily: "sans-serif",
  };

  if (!r) {
    return new ImageResponse(
      (
        <div style={{ ...base, justifyContent: "center" }}>
          <div style={{ fontSize: 40, fontWeight: 800, color: "#b7b4d8" }}>{config.siteName}</div>
          <div style={{ fontSize: 72, fontWeight: 900, marginTop: 16 }}>Ranked result</div>
        </div>
      ),
      size,
    );
  }

  const tag = r.perfect_play ? "PERFECT PLAY" : r.full_combo ? "FULL COMBO" : null;

  return new ImageResponse(
    (
      <div style={base}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 16 }}>
            <div
              style={{
                width: 48,
                height: 48,
                borderRadius: 14,
                background: "linear-gradient(135deg, #8b5cf6, #22d3ee, #ec4899)",
              }}
            />
            <div style={{ fontSize: 28, fontWeight: 800, color: "#b7b4d8" }}>song.money Rhythm</div>
          </div>
          <div
            style={{
              fontSize: 120,
              fontWeight: 900,
              color: r.grade === "S" ? "#fbbf24" : r.grade === "A" ? "#22d3ee" : "#a78bfa",
            }}
          >
            {r.grade}
          </div>
        </div>

        <div style={{ display: "flex", flexDirection: "column", marginTop: "auto" }}>
          <div style={{ fontSize: 36, fontWeight: 700, color: "#b7b4d8" }}>
            {`${r.user_handle} · ${formatDifficulty(r.difficulty)}`}
          </div>
          <div style={{ fontSize: 118, fontWeight: 900, letterSpacing: "-0.03em", lineHeight: 1 }}>
            {formatScore(r.score)}
          </div>
          <div style={{ fontSize: 40, color: "#f1f0ff", marginTop: 14 }}>
            {`${r.song_title} — ${r.artist_name}`}
          </div>
          <div style={{ display: "flex", gap: 28, marginTop: 24, fontSize: 32, color: "#b7b4d8" }}>
            <div>{`${formatAccuracy(r.accuracy)} accuracy`}</div>
            {r.rank != null ? <div>{`${formatRank(r.rank)} on chart`}</div> : null}
            {tag ? <div style={{ color: "#fbbf24", fontWeight: 800 }}>{tag}</div> : null}
          </div>
        </div>
      </div>
    ),
    size,
  );
}
