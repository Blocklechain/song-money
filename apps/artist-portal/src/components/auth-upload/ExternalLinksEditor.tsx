"use client";

import { useCallback } from "react";
import type { ExternalLinkInput } from "@songmoney/contracts";
import { Button, Input } from "@/components/ui";
import { detectProvider } from "./logic";

export interface LinkRow {
  url: string;
}

/** Keep only rows whose host maps to an allowlisted provider (SPEC §13). */
export function toExternalLinkInputs(rows: LinkRow[]): ExternalLinkInput[] {
  const out: ExternalLinkInput[] = [];
  for (const row of rows) {
    const url = row.url.trim();
    if (!url) continue;
    const provider = detectProvider(url);
    if (provider) out.push({ provider, url });
  }
  return out;
}

/**
 * Editor for an artist's public Spotify / SoundCloud discovery links (SPEC
 * §13). STRICTLY API-FREE: these are PASTED PUBLIC URLs only — no OAuth, no API
 * keys, and no audio is ever pulled from streaming services (game audio is the
 * uploaded master). The provider is inferred from the allowlisted host; a
 * non-allowlisted host is flagged inline but never crashes the form. Optional
 * keyless oEmbed enrichment happens server-side and is never required to save.
 */
export function ExternalLinksEditor({
  rows,
  onChange,
  max = 10,
}: {
  rows: LinkRow[];
  onChange: (rows: LinkRow[]) => void;
  max?: number;
}) {
  const update = useCallback(
    (index: number, url: string) => {
      const next = rows.slice();
      next[index] = { url };
      onChange(next);
    },
    [rows, onChange],
  );

  const add = useCallback(() => {
    if (rows.length >= max) return;
    onChange([...rows, { url: "" }]);
  }, [rows, onChange, max]);

  const remove = useCallback(
    (index: number) => {
      onChange(rows.filter((_, i) => i !== index));
    },
    [rows, onChange],
  );

  return (
    <div className="links-editor">
      {rows.length === 0 && (
        <p className="links-editor__empty">
          No discovery links yet. Paste a public Spotify or SoundCloud URL (optional).
        </p>
      )}
      {rows.map((row, i) => {
        const trimmed = row.url.trim();
        const provider = trimmed ? detectProvider(trimmed) : null;
        const unsupported = trimmed.length > 0 && provider === null;
        return (
          <div key={i} className="links-editor__row">
            <div className="links-editor__input">
              <Input
                aria-label={`Public link ${i + 1}`}
                aria-invalid={unsupported || undefined}
                className={unsupported ? "input--error" : undefined}
                placeholder="https://open.spotify.com/… or https://soundcloud.com/…"
                value={row.url}
                onChange={(e) => update(i, e.target.value)}
              />
              {unsupported && (
                <p className="field__error" role="alert">
                  Not an allowlisted Spotify/SoundCloud link.
                </p>
              )}
            </div>
            <span className={`links-editor__provider ${provider ? "" : "is-muted"}`}>
              {provider ?? "—"}
            </span>
            <Button
              type="button"
              variant="subtle"
              size="sm"
              aria-label={`Remove link ${i + 1}`}
              onClick={() => remove(i)}
            >
              Remove
            </Button>
          </div>
        );
      })}
      {rows.length < max && (
        <Button type="button" variant="ghost" size="sm" onClick={add}>
          + Add link
        </Button>
      )}
    </div>
  );
}
