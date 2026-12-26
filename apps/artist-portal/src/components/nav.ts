/**
 * The portal's section map — the single source of truth for the sidebar nav
 * ({@link AppShell}) and the dashboard shell ({@link DashboardHome}).
 *
 * Each section is a disjoint route folder owned by exactly one Phase-6 build
 * agent. The scaffold ships placeholder pages; the owning agent fills them in.
 */
export interface PortalSection {
  href: string;
  label: string;
  description: string;
  /** Short glyph for the nav (no icon dependency in the scaffold). */
  glyph: string;
  /** Which Phase-6 build agent owns this route folder. */
  owner: "auth/upload" | "campaigns" | "analytics";
}

export const SECTIONS: readonly PortalSection[] = [
  {
    href: "/upload",
    label: "Upload",
    description: "Upload a mastered track + artwork, attest your rights, and watch auto-charting (SPEC §2B, §6, §15).",
    glyph: "↑",
    owner: "auth/upload",
  },
  {
    href: "/songs",
    label: "Songs",
    description: "Manage your published catalog, visualizer + palette, and public Spotify/SoundCloud links (SPEC §7, §13).",
    glyph: "♪",
    owner: "campaigns",
  },
  {
    href: "/campaigns",
    label: "Campaigns",
    description: "Promote a single, EP or album: tracklist, schedule, goals, and campaign leaderboards (SPEC §11).",
    glyph: "◈",
    owner: "campaigns",
  },
  {
    href: "/analytics",
    label: "Analytics",
    description: "Server-recorded engagement: plays, completion, unlocks, link-outs, per-song & per-campaign (SPEC §12).",
    glyph: "▤",
    owner: "analytics",
  },
  {
    href: "/profile",
    label: "Profile",
    description: "Your artist profile, account settings, passkeys, and account deletion (SPEC §14).",
    glyph: "◎",
    owner: "auth/upload",
  },
  {
    href: "/account",
    label: "Account",
    description:
      "Terms & privacy acceptance, privacy consent, download-your-data export, and account deletion with its grace window (SPEC §14, §15; App Store 5.1.1(v)).",
    glyph: "⚙",
    owner: "auth/upload",
  },
] as const;
