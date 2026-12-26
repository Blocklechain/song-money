import { config } from "@/lib/config";

/** The recurring "download / play the game" call to action (SPEC §2C). */
export function DownloadCta({ compact = false }: { compact?: boolean }) {
  if (compact) {
    return (
      <a className="btn btn--primary" href={config.gameDownloadUrl}>
        Play free →
      </a>
    );
  }
  return (
    <section className="section">
      <div
        className="panel"
        style={{
          padding: "28px",
          display: "flex",
          gap: 18,
          flexWrap: "wrap",
          alignItems: "center",
          justifyContent: "space-between",
        }}
      >
        <div>
          <p className="eyebrow">Climb the board</p>
          <h2 style={{ margin: "0 0 6px", fontSize: "1.4rem" }}>Think you can top this?</h2>
          <p className="lede" style={{ margin: 0 }}>
            Download song.money Rhythm, play any track, and your best runs land here.
          </p>
        </div>
        <a className="btn btn--primary" href={config.gameDownloadUrl}>
          Download the game →
        </a>
      </div>
    </section>
  );
}
