import type { Metadata, Viewport } from "next";
import "./globals.css";
import { Providers } from "@/components/Providers";
import { ThemeScript } from "@/lib/theme";
import { config } from "@/lib/config";

export const metadata: Metadata = {
  metadataBase: new URL(config.portalUrl),
  title: {
    default: `${config.siteName} — Artist Portal`,
    template: `%s · ${config.siteName} Artist Portal`,
  },
  description:
    "Upload your music, launch promotional campaigns, and measure player engagement on song.money Rhythm.",
  applicationName: `${config.siteName} Artist Portal`,
  // The portal is an authenticated console, never a public index.
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning>
      <head>
        <ThemeScript />
      </head>
      <body>
        <a href="#main" className="skip-link">
          Skip to content
        </a>
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
