"use client";

import { useCallback, useEffect, useState } from "react";
import { ExternalLinksResponse } from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, DataTable, Select, useToast, type Column } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi } from "@/lib/session";
import {
  ListSongsResponse,
  SongDetailResponse,
  type SongDetail,
  type SongSummary,
} from "./contracts";
import { StatusBadge } from "./StatusBadge";
import { PipelineSteps } from "./PipelineSteps";
import { PublishControls } from "./PublishControls";
import { ExternalLinksEditor, toExternalLinkInputs, type LinkRow } from "./ExternalLinksEditor";

const STATUS_FILTERS = ["", "processing", "ready", "published", "failed", "unpublished", "removed"] as const;

/**
 * The artist's catalog (SPEC §2B, §7, §13). Lists owned songs, and a detail
 * panel shows processing status, publish controls, and the public
 * Spotify/SoundCloud discovery links (pasted URLs, keyless). All data is
 * server-authoritative; this screen only reflects and edits it.
 */
export function SongsManager() {
  const api = useApi();
  const toast = useToast();

  const [songs, setSongs] = useState<SongSummary[]>([]);
  const [cursor, setCursor] = useState<string | null>(null);
  const [status, setStatus] = useState<string>("");
  const [loading, setLoading] = useState(true);
  const [listError, setListError] = useState<string | null>(null);

  const [selected, setSelected] = useState<SongDetail | null>(null);
  const [linkRows, setLinkRows] = useState<LinkRow[]>([]);
  const [savingLinks, setSavingLinks] = useState(false);

  const load = useCallback(
    async (opts: { reset?: boolean } = {}) => {
      setLoading(true);
      try {
        const res = await api.request("/songs", {
          method: "GET",
          query: { status: status || undefined, cursor: opts.reset ? undefined : cursor ?? undefined, limit: 20 },
          schema: ListSongsResponse,
        });
        setSongs((prev) => (opts.reset ? res.items : [...prev, ...res.items]));
        setCursor(res.nextCursor);
        setListError(null);
      } catch (err) {
        setListError(err instanceof ApiError ? err.message : "Could not load your songs.");
      } finally {
        setLoading(false);
      }
    },
    [api, status, cursor],
  );

  // Reload from scratch when the status filter changes.
  useEffect(() => {
    void load({ reset: true });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [status]);

  const openDetail = useCallback(
    async (songId: string) => {
      try {
        const res = await api.request(`/songs/${songId}`, { method: "GET", schema: SongDetailResponse });
        setSelected(res.song);
        setLinkRows(res.song.external_links.map((l) => ({ url: l.url })));
      } catch (err) {
        toast.show(err instanceof ApiError ? err.message : "Could not load song.", { tone: "error" });
      }
    },
    [api, toast],
  );

  const saveLinks = useCallback(async () => {
    if (!selected) return;
    setSavingLinks(true);
    try {
      const res = await api.request(`/songs/${selected.song_id}/external-links`, {
        method: "POST",
        body: { links: toExternalLinkInputs(linkRows) },
        schema: ExternalLinksResponse,
      });
      if (res.rejected.length > 0) {
        toast.show(`${res.rejected.length} link(s) were rejected and not saved.`, { tone: "error" });
      } else {
        toast.show("Discovery links saved.", { tone: "success" });
      }
      setLinkRows(res.links.map((l) => ({ url: l.url })));
    } catch (err) {
      toast.show(err instanceof ApiError ? err.message : "Could not save links.", { tone: "error" });
    } finally {
      setSavingLinks(false);
    }
  }, [api, selected, linkRows, toast]);

  const columns: Array<Column<SongSummary>> = [
    { key: "title", header: "Title", render: (s) => s.title },
    { key: "status", header: "Status", render: (s) => <StatusBadge status={s.status} /> },
    {
      key: "created",
      header: "Created",
      optional: true,
      render: (s) => new Date(s.created_at).toLocaleDateString(),
    },
    {
      key: "actions",
      header: "",
      align: "right",
      render: (s) => (
        <Button variant="ghost" size="sm" onClick={() => void openDetail(s.song_id)}>
          Manage
        </Button>
      ),
    },
  ];

  return (
    <div className="songs">
      <Card>
        <CardHeader
          title="Your songs"
          actions={
            <Select aria-label="Filter by status" value={status} onChange={(e) => setStatus(e.target.value)}>
              {STATUS_FILTERS.map((f) => (
                <option key={f || "all"} value={f}>
                  {f === "" ? "All statuses" : f}
                </option>
              ))}
            </Select>
          }
        />
        <CardBody>
          {listError && (
            <p className="field__error" role="alert">
              {listError}
            </p>
          )}
          <DataTable
            columns={columns}
            rows={songs}
            rowKey={(s) => s.song_id}
            empty={loading ? "Loading…" : "No songs yet. Upload your first track."}
          />
          {cursor && (
            <div className="songs__more">
              <Button variant="ghost" size="sm" loading={loading} onClick={() => void load()}>
                Load more
              </Button>
            </div>
          )}
        </CardBody>
      </Card>

      {selected && (
        <Card>
          <CardHeader
            title={selected.title}
            subtitle={<StatusBadge status={selected.status} />}
            actions={
              <Button variant="subtle" size="sm" onClick={() => setSelected(null)}>
                Close
              </Button>
            }
          />
          <CardBody>
            {selected.processing && selected.status !== "published" && (
              <PipelineSteps
                state={selected.processing.state}
                step={selected.processing.step}
                retryEligible={selected.processing.retry_eligible}
              />
            )}

            {selected.status === "ready" && (
              <div className="songs__publish">
                <PublishControls songId={selected.song_id} onPublished={() => void openDetail(selected.song_id)} />
              </div>
            )}

            <section className="songs__charts">
              <h3>Charts</h3>
              {selected.charts.length === 0 ? (
                <p className="lede">Charts appear once auto-charting completes.</p>
              ) : (
                <ul className="songs__chart-list">
                  {selected.charts.map((c) => (
                    <li key={c.chart_id}>
                      <strong>{c.difficulty}</strong> · v{c.chart_version} · {c.note_count} notes
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <section className="songs__links">
              <h3>Public discovery links</h3>
              <p className="lede">Pasted Spotify / SoundCloud URLs for Listen/Follow. Promotion only.</p>
              <ExternalLinksEditor rows={linkRows} onChange={setLinkRows} />
              <Button size="sm" loading={savingLinks} onClick={saveLinks}>
                Save links
              </Button>
            </section>

            <section className="songs__withdraw">
              <h3>Withdraw</h3>
              <p className="lede">
                Unpublishing a live song is not available yet — the server has no withdraw endpoint.
                Use the moderation takedown path to remove infringing content.
              </p>
              <Button variant="danger" size="sm" disabled>
                Withdraw (coming soon)
              </Button>
            </section>
          </CardBody>
        </Card>
      )}
    </div>
  );
}
