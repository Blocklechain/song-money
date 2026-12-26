import { ImageResponse } from "next/og";
import { config } from "@/lib/config";

export const runtime = "nodejs";
export const alt = `${config.siteName} — Leaderboards`;
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

/** Default social-share card for the site (SPEC §2C social previews). */
export default function OgImage() {
  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "center",
          padding: "80px",
          background: "linear-gradient(135deg, #05060d 0%, #130f2e 55%, #2a0f33 100%)",
          color: "#f1f0ff",
          fontFamily: "sans-serif",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 20, marginBottom: 30 }}>
          <div
            style={{
              width: 64,
              height: 64,
              borderRadius: 18,
              background: "linear-gradient(135deg, #8b5cf6, #22d3ee, #ec4899)",
            }}
          />
          <div style={{ fontSize: 34, fontWeight: 800, color: "#b7b4d8" }}>song.money Rhythm</div>
        </div>
        <div style={{ fontSize: 76, fontWeight: 900, lineHeight: 1.05, letterSpacing: "-0.03em" }}>
          Leaderboards
        </div>
        <div style={{ fontSize: 34, color: "#b7b4d8", marginTop: 20, maxWidth: 900 }}>
          Server-verified high scores across every community-powered rhythm chart.
        </div>
      </div>
    ),
    size,
  );
}
