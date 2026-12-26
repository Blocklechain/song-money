import type { Metadata, Viewport } from "next";
import "./globals.css";
import { SiteHeader } from "@/components/SiteHeader";
import { SiteFooter } from "@/components/SiteFooter";
import { FixturesBanner } from "@/components/FixturesBanner";
import { config } from "@/lib/config";

export const metadata: Metadata = {
  metadataBase: new URL(config.siteUrl),
  title: {
    default: `${config.siteName} — Leaderboards`,
    template: `%s · ${config.siteName}`,
  },
  description:
    "Global, per-song and per-difficulty rankings for song.money Rhythm — the artist-powered mobile rhythm game. Scores are recomputed server-side for competitive integrity.",
  applicationName: config.siteName,
  keywords: ["rhythm game", "leaderboards", "high scores", "song.money", "indie music", "osu", "beat"],
  openGraph: {
    type: "website",
    siteName: config.siteName,
    title: `${config.siteName} — Leaderboards`,
    description: "Compete for high scores on community-powered rhythm charts.",
    url: config.siteUrl,
  },
  twitter: {
    card: "summary_large_image",
    title: `${config.siteName} — Leaderboards`,
    description: "Compete for high scores on community-powered rhythm charts.",
  },
  robots: { index: true, follow: true },
};

export const viewport: Viewport = {
  themeColor: "#05060d",
  width: "device-width",
  initialScale: 1,
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>
        <a href="#main" className="skip-link">
          Skip to content
        </a>
        <FixturesBanner />
        <SiteHeader />
        <main id="main">{children}</main>
        <SiteFooter />
      </body>
    </html>
  );
}
