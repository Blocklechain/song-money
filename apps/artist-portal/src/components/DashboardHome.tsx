import Link from "next/link";
import { Card, CardBody } from "@/components/ui";
import { SECTIONS } from "./nav";

/**
 * The dashboard shell: a welcome header and a grid of cards linking to every
 * portal section. Presentational (no session/router dependency) so it renders
 * in the smoke test and during static prerender; the home page supplies the
 * signed-in username.
 */
export function DashboardHome({ username }: { username?: string | null }) {
  return (
    <div className="dash">
      <header className="dash__head">
        <p className="eyebrow">Artist Portal</p>
        <h1 className="dash__title">
          {username ? `Welcome back, @${username}.` : "Welcome to your artist portal."}
        </h1>
        <p className="lede">
          Upload your masters, launch promotional campaigns, and measure real player engagement.
          This console is for artists — gameplay and the public leaderboards live elsewhere.
        </p>
      </header>

      <section aria-label="Portal sections" className="dash__grid">
        {SECTIONS.map((s) => (
          <Link key={s.href} href={s.href} className="dash__card-link">
            <Card>
              <CardBody>
                <div className="dash__card-top">
                  <span className="dash__card-glyph" aria-hidden="true">
                    {s.glyph}
                  </span>
                  <h2 className="dash__card-title">{s.label}</h2>
                </div>
                <p className="dash__card-desc">{s.description}</p>
                <span className="dash__card-cta">Open {s.label} →</span>
              </CardBody>
            </Card>
          </Link>
        ))}
      </section>
    </div>
  );
}
