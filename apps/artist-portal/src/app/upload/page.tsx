"use client";

import "@/components/auth-upload/portal.css";

import Link from "next/link";
import { useEffect, useState } from "react";
import { WalletResponse } from "@songmoney/contracts";
import { Card, CardBody } from "@/components/ui";
import { useApi, useSession } from "@/lib/session";
import { SingleUploadFlow } from "@/components/auth-upload/SingleUploadFlow";
import { BulkUploadFlow } from "@/components/auth-upload/BulkUploadFlow";
import { WalletPanel } from "@/components/auth-upload/WalletPanel";

type Mode = "single" | "bulk";

/**
 * Upload surface (SPEC §2B, §6, §15, §18). A single-track flow and the
 * Super-Upload bulk flow, plus the server-authoritative token wallet. Requires
 * an artist profile first (one account is both player and artist — SPEC §14).
 */
export default function UploadPage() {
  const { user } = useSession();
  const api = useApi();
  const [mode, setMode] = useState<Mode>("single");
  const [hasSuperUpload, setHasSuperUpload] = useState(false);

  useEffect(() => {
    let cancelled = false;
    void api
      .request("/wallet", { method: "GET", schema: WalletResponse })
      .then((w) => {
        if (cancelled) return;
        setHasSuperUpload(w.entitlements.some((e) => e.entitlement === "super_upload" && e.active));
      })
      .catch(() => undefined);
    return () => {
      cancelled = true;
    };
  }, [api]);

  if (user && !user.is_artist) {
    return (
      <div className="upload">
        <header className="page-head">
          <h1 className="page-head__title">Upload a track</h1>
        </header>
        <Card>
          <CardBody>
            <p className="lede">
              Set up your artist profile before uploading. One account is both player and artist.
            </p>
            <Link href="/profile" className="btn btn--primary btn--sm">
              Set up artist profile
            </Link>
          </CardBody>
        </Card>
      </div>
    );
  }

  return (
    <div className="upload">
      <header className="page-head">
        <h1 className="page-head__title">Upload</h1>
        <p className="lede">
          Your uploaded master becomes a playable chart on Easy, Medium and Hard. Audio is always
          your own upload — never pulled from Spotify or SoundCloud.
        </p>
        <div className="tabs" role="tablist" aria-label="Upload mode">
          <button
            type="button"
            role="tab"
            aria-selected={mode === "single"}
            className={`tab ${mode === "single" ? "is-active" : ""}`}
            onClick={() => setMode("single")}
          >
            Single track
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={mode === "bulk"}
            className={`tab ${mode === "bulk" ? "is-active" : ""}`}
            onClick={() => setMode("bulk")}
          >
            Super-Upload (bulk)
          </button>
        </div>
      </header>

      <div className="upload__grid">
        <div className="upload__main">
          {mode === "single" ? <SingleUploadFlow /> : <BulkUploadFlow hasSuperUpload={hasSuperUpload} />}
        </div>
        <aside className="upload__aside">
          <WalletPanel />
        </aside>
      </div>
    </div>
  );
}
