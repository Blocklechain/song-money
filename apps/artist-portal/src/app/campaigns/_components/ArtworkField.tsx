"use client";

import { useRef, useState } from "react";
import { Button, useLoadingBar, useToast } from "@/components/ui";
import type { CampaignsGateway } from "./gateway";
import styles from "./campaigns.module.css";

/**
 * Optional campaign cover upload. Uses the shared presign → direct-to-R2 PUT
 * flow (SPEC §15/§20) through the gateway and reports the resulting
 * `cover_asset_id`. The cover is OPTIONAL (the contract field is nullable), so
 * an upload failure never blocks publishing — it toasts and lets the artist
 * proceed without a cover.
 */
export function ArtworkField({
  gateway,
  value,
  onChange,
}: {
  gateway: CampaignsGateway;
  value: string | null;
  onChange: (assetId: string | null) => void;
}) {
  const toast = useToast();
  const loading = useLoadingBar();
  const inputRef = useRef<HTMLInputElement>(null);
  const [fileName, setFileName] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function handleFile(file: File | undefined) {
    if (!file) return;
    setBusy(true);
    try {
      const assetId = await loading.track(gateway.presignArtwork(file));
      onChange(assetId);
      setFileName(file.name);
      toast.show("Cover uploaded.", { tone: "success" });
    } catch (err) {
      onChange(null);
      setFileName(null);
      toast.show(err instanceof Error ? err.message : "Cover upload failed.", { tone: "error" });
    } finally {
      setBusy(false);
      if (inputRef.current) inputRef.current.value = "";
    }
  }

  return (
    <div className={styles.row}>
      <input
        ref={inputRef}
        type="file"
        accept="image/*"
        hidden
        onChange={(e) => void handleFile(e.target.files?.[0])}
      />
      <Button type="button" variant="subtle" loading={busy} onClick={() => inputRef.current?.click()}>
        {value ? "Replace cover" : "Upload cover"}
      </Button>
      {value ? (
        <span className={styles.muted}>
          {fileName ?? "Cover attached"} ·{" "}
          <button
            type="button"
            className="btn btn--ghost btn--sm"
            onClick={() => {
              onChange(null);
              setFileName(null);
            }}
          >
            Remove
          </button>
        </span>
      ) : (
        <span className={styles.muted}>Optional — a square cover looks best.</span>
      )}
    </div>
  );
}
