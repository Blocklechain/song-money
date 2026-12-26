import Link from "next/link";

export default function NotFound() {
  return (
    <div className="placeholder" style={{ padding: "48px 0" }}>
      <p className="eyebrow">404</p>
      <h1 style={{ fontSize: "clamp(1.6rem,5vw,2.4rem)", margin: "0 0 10px" }}>Page not found</h1>
      <p className="lede" style={{ marginBottom: 20 }}>
        That portal page doesn&apos;t exist.
      </p>
      <Link className="btn btn--primary" href="/">
        Back to dashboard
      </Link>
    </div>
  );
}
