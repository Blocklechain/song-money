import Link from "next/link";

export default function NotFound() {
  return (
    <div className="container">
      <section className="section" style={{ paddingTop: 72, textAlign: "center" }}>
        <p className="eyebrow">404</p>
        <h1 style={{ fontSize: "clamp(1.8rem,6vw,3rem)", margin: "0 0 10px" }}>Off the chart</h1>
        <p className="lede" style={{ margin: "0 auto 24px" }}>
          That board, song, player or result doesn&apos;t exist — or it may have been removed by
          moderation.
        </p>
        <Link className="btn btn--primary" href="/">
          Back to global rankings
        </Link>
      </section>
    </div>
  );
}
