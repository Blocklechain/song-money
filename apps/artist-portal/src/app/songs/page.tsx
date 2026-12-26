"use client";

import "@/components/auth-upload/portal.css";

import { SongsManager } from "@/components/auth-upload/SongsManager";

/**
 * Song management (SPEC §2B, §7, §13): list the artist's own catalog, inspect
 * processing/charts, publish ready tracks, and edit public discovery links.
 */
export default function SongsPage() {
  return (
    <div className="songs-page">
      <header className="page-head">
        <h1 className="page-head__title">Your songs</h1>
        <p className="lede">Manage your catalog, publish ready tracks, and edit discovery links.</p>
      </header>
      <SongsManager />
    </div>
  );
}
