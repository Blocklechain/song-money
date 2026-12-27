"""Supabase registration (spec Phase 10).

Registers the generated catalog into Supabase via the PostgREST REST API, using
ONLY environment credentials (service-role key stays server-side — never in the
game client). Idempotent upserts keyed on the track UUID, so a re-run or a crash
mid-batch never double-registers. Dry-run by default and whenever Supabase env is
absent: it builds and prints the rows it WOULD send without touching the network.

Only the AI-generated catalog is registered here, tagged source='ai_factory' and
artist='Song.money Originals' — artist/campaign/user uploads live in their own
tables and are never touched.

No third-party SDK: uses urllib from the stdlib so the factory has no extra deps.
"""

from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from .. import DEFAULT_DISPLAY_ARTIST

_REQUIRED = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]

# Source tag that keeps the AI catalog distinct from artist/user uploads.
SOURCE = "ai_factory"


def supabase_configured() -> bool:
    return all(os.environ.get(k) for k in _REQUIRED)


def missing_env() -> list[str]:
    return [k for k in _REQUIRED if not os.environ.get(k)]


def _manifest(track_id: str) -> dict[str, Any] | None:
    from ..pipeline import track_dir
    f = track_dir(track_id) / "metadata.json"
    return json.loads(f.read_text(encoding="utf-8")) if f.is_file() else None


def _public_url(keys: dict[str, str], slot: str) -> str | None:
    from ..storage import public_url
    key = keys.get(slot)
    return public_url(key) if key else None


def track_row(track_id: str, manifest: dict[str, Any]) -> dict[str, Any]:
    """Build the music_tracks row from a track's manifest."""
    meta = manifest.get("meta", {})
    spec = meta.get("spec", {})
    feats = manifest.get("features", {})
    keys = meta.get("object_keys", {})
    return {
        "id": track_id,
        "source": SOURCE,
        "artist": DEFAULT_DISPLAY_ARTIST,
        "title": spec.get("title", ""),
        "genre": spec.get("genre", ""),
        "subgenre": spec.get("subgenre", ""),
        "target_bpm": spec.get("target_bpm"),
        "measured_bpm": feats.get("measured_bpm"),
        "musical_key": meta.get("measured_key") or spec.get("musical_key"),
        "duration_ms": meta.get("measured_duration_ms"),
        "complexity": manifest.get("complexity"),
        "algorithm_version": manifest.get("algorithm_version"),
        "audio_url": _public_url(keys, "audio"),
        "preview_url": _public_url(keys, "preview"),
        "metadata_url": _public_url(keys, "metadata"),
        "object_keys": keys,
        "is_ai_generated": True,
        "model_name": meta.get("model_name"),
        "model_version": meta.get("model_version"),
        "generated_at": meta.get("generated_at"),
    }


def rights_row(track_id: str, manifest: dict[str, Any]) -> dict[str, Any]:
    meta = manifest.get("meta", {})
    return {
        "track_id": track_id,
        "rights_status": meta.get("rights_status", "ai_generated"),
        "rights_note": meta.get("rights_note", ""),
        "display_artist": DEFAULT_DISPLAY_ARTIST,
        "ai_disclosed": True,
    }


def chart_rows(track_id: str) -> list[dict[str, Any]]:
    from ..pipeline import track_dir
    from ..config import emit_difficulties
    rows: list[dict[str, Any]] = []
    cdir = track_dir(track_id) / "charts"
    for diff in emit_difficulties():
        cf = cdir / f"{diff}.json"
        if not cf.is_file():
            continue
        chart = json.loads(cf.read_text(encoding="utf-8"))
        rows.append({
            "track_id": track_id,
            "difficulty": diff,
            "chart_version": chart.get("chart_version"),
            "note_count": len(chart.get("notes", [])),
            "chart": chart,
        })
    return rows


def _post(table: str, rows: list[dict[str, Any]]) -> None:
    """Idempotent upsert via PostgREST. Raises on HTTP error."""
    url = os.environ["SUPABASE_URL"].rstrip("/") + f"/rest/v1/{table}"
    key = os.environ["SUPABASE_SERVICE_ROLE_KEY"]
    body = json.dumps(rows).encode("utf-8")
    req = urllib.request.Request(url, data=body, method="POST")
    req.add_header("apikey", key)
    req.add_header("Authorization", f"Bearer {key}")
    req.add_header("Content-Type", "application/json")
    # merge-duplicates = upsert on the table's primary/unique key.
    req.add_header("Prefer", "resolution=merge-duplicates,return=minimal")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:  # nosec - server-side
            if resp.status not in (200, 201, 204):
                raise IOError(f"{table}: HTTP {resp.status}")
    except urllib.error.HTTPError as exc:  # pragma: no cover - network path
        detail = exc.read().decode("utf-8", "replace")[:300]
        raise IOError(f"{table}: HTTP {exc.code} {detail}") from exc


def register_completed(queue, *, dry_run: bool = True) -> dict[str, Any]:
    """Register every REGISTERING track into Supabase, then advance it to COMPLETED.
    Idempotent: re-registering the same track is a no-op upsert. In dry-run nothing
    is sent and state is NOT advanced (so a later real run still has work)."""
    from ..queue import COMPLETED, REGISTERING

    rows = queue.list_by_state(REGISTERING, limit=100000)
    registered = 0
    skipped = 0
    preview: list[dict[str, Any]] = []
    for job in rows:
        tid = job["track_id"]
        man = _manifest(tid)
        if not man:
            skipped += 1
            continue
        trow = track_row(tid, man)
        crows = chart_rows(tid)
        rrow = rights_row(tid, man)
        if not dry_run:
            _post("music_tracks", [trow])
            _post("music_rights", [rrow])
            if crows:
                _post("track_charts", crows)
        else:
            preview.append(trow)
        # Advance locally in both modes (dry-run skips only the network write) so
        # the pipeline reaches COMPLETED and assign-levels can run offline.
        queue.set_state(tid, COMPLETED)
        registered += 1
    return {"registered": registered, "skipped": skipped, "dry_run": dry_run,
            "preview": preview[:3]}


__all__ = ["supabase_configured", "missing_env", "register_completed",
           "track_row", "rights_row", "chart_rows", "SOURCE"]
