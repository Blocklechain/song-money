"""Pipeline orchestrator — drives jobs through the lifecycle (spec Phase 3/15).

Generation path (no human needed):
    pending → generating → (QC) → encoding+analysis+charts → awaiting_review
                                                 │
                                                 └─ QC fail / near-dup → rejected

Publication path (gated on human approval + credentials):
    awaiting_review → (approve) → uploading → registering → completed

One backend instance is held for the whole generation loop (never two at once).
The disk guard and a PAUSE flag file let an overnight run pause/stop gracefully.
Every step is crash-safe: on restart, Queue.recover() resumes interrupted jobs.
"""

from __future__ import annotations

import datetime as _dt
import json
import shutil
from pathlib import Path
from typing import Any, Callable

from ..analysis import analyze
from ..backends import MusicBackend, get_backend
from ..charts import ALGORITHM_VERSION, charts_for, complexity_score
from ..config import data_dir, duration_bounds
from ..encoding import encode_m4a, encode_preview, have_ffmpeg
from ..generation.spec import TrackMeta, TrackSpec
from ..quality import check_audio, is_near_duplicate
from ..queue import (AWAITING_REVIEW, COMPLETED, ENCODING, GENERATING, Queue,
                     REGISTERING, REJECTED, UPLOADING)

PAUSE_FILE = "PAUSE"


def _utcnow() -> str:
    return _dt.datetime.now(_dt.UTC).isoformat()


def track_dir(track_id: str) -> Path:
    d = data_dir() / "generated" / track_id
    d.mkdir(parents=True, exist_ok=True)
    return d


def is_paused() -> bool:
    return (data_dir() / PAUSE_FILE).exists()


def pause() -> None:
    (data_dir() / PAUSE_FILE).write_text(_utcnow(), encoding="utf-8")


def resume() -> None:
    f = data_dir() / PAUSE_FILE
    if f.exists():
        f.unlink()


class Pipeline:
    def __init__(self, queue: Queue, backend: MusicBackend | None = None) -> None:
        self.q = queue
        self.backend = backend or get_backend()
        self._loaded = False

    # -- generation (offline, no approval/network) --------------------------
    def process_one_generation(self, job: dict[str, Any]) -> str:
        """Take one job already claimed into GENERATING through to AWAITING_REVIEW
        (or REJECTED). Returns the resulting state."""
        spec = TrackSpec(**json.loads(job["spec_json"]))
        tdir = track_dir(spec.track_id)
        meta = TrackMeta(spec=spec)
        meta.model_name = self.backend.name
        meta.model_version = self.backend.version
        meta.generated_at = _utcnow()
        meta.rights_note = (
            "AI-generated instrumental (Song.money Originals). Model-licensed for "
            "commercial use; original composition; no named-artist imitation."
        )

        if not self._loaded:
            self.backend.load()
            self._loaded = True

        # 1) generate raw WAV
        wav = self.backend.generate(spec, tdir / "audio.wav")
        meta.audio_path = str(wav)

        dmin, dmax = duration_bounds()
        # 2) QC the raw audio; reject obvious junk + near-duplicates
        qc = check_audio(wav, expected_min_s=dmin, expected_max_s=dmax)
        meta.qc = qc
        meta.audio_fingerprint = qc.get("fingerprint", "")
        if not qc["passed"]:
            meta.status = REJECTED
            self.q.save_meta(spec.track_id, meta.to_dict(), fingerprint=meta.audio_fingerprint)
            self.q.set_state(spec.track_id, REJECTED, error="qc:" + ",".join(qc["flags"]))
            return REJECTED
        if is_near_duplicate(meta.audio_fingerprint, self.q.all_fingerprints()):
            meta.status = REJECTED
            self.q.save_meta(spec.track_id, meta.to_dict(), fingerprint=meta.audio_fingerprint)
            self.q.set_state(spec.track_id, REJECTED, error="qc:near_duplicate")
            return REJECTED

        # 3) encode (offsets computed against the ENCODED audio, spec Phase 8)
        self.q.set_state(spec.track_id, ENCODING)
        m4a = encode_m4a(wav, tdir / "audio.m4a")
        preview = encode_preview(wav, tdir / "preview.m4a", seconds=15)

        # 4) analyze the encoded audio + 5) charts via the ONE engine
        analysis, feats = analyze(m4a)
        meta.measured_bpm = feats["measured_bpm"]
        meta.measured_duration_ms = feats["measured_duration_ms"]
        meta.measured_key = feats["measured_key"]
        chart_map = charts_for(spec.track_id, analysis)

        # 6) persist local assets + manifest
        cdir = tdir / "charts"
        cdir.mkdir(exist_ok=True)
        for diff, chart in chart_map.items():
            (cdir / f"{diff}.json").write_text(json.dumps(chart), encoding="utf-8")
        meta.object_keys = _object_keys(spec.track_id, list(chart_map))
        manifest = {
            "track_id": spec.track_id,
            "algorithm_version": ALGORITHM_VERSION,
            "complexity": complexity_score(chart_map),
            "features": feats,
            "meta": meta.to_dict(),
        }
        (tdir / "metadata.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")

        meta.status = AWAITING_REVIEW
        self.q.save_meta(spec.track_id, meta.to_dict(), fingerprint=meta.audio_fingerprint)
        self.q.set_state(spec.track_id, AWAITING_REVIEW)
        return AWAITING_REVIEW

    def run_generation(self, limit: int, *, on_event: Callable[[str, str], None] | None = None) -> dict[str, int]:
        """Process up to `limit` pending jobs through generation. Respects the disk
        guard + PAUSE flag; returns a per-result tally."""
        if not have_ffmpeg():
            raise RuntimeError("ffmpeg not found (set FFMPEG_BIN) — required for encoding.")
        self.q.recover()
        tally = {AWAITING_REVIEW: 0, REJECTED: 0, "failed": 0, "stopped": 0}
        done = 0
        try:
            while done < limit:
                if is_paused():
                    tally["stopped"] += 1
                    break
                if not self.q.disk_ok():
                    if on_event:
                        on_event("disk_low", f"{self.q.free_disk_gb():.1f}GB free")
                    tally["stopped"] += 1
                    break
                job = self.q.claim_next("pending", GENERATING)
                if job is None:
                    break
                tid = job["track_id"]
                try:
                    result = self.process_one_generation(self.q.get(tid))
                    tally[result] = tally.get(result, 0) + 1
                    if on_event:
                        on_event(result, tid)
                except Exception as exc:  # transient → retry/backoff
                    state = self.q.fail_or_retry(tid, str(exc))
                    if state == "failed":
                        tally["failed"] += 1
                    if on_event:
                        on_event("error", f"{tid}: {exc}")
                done += 1
        finally:
            self.unload()
        return tally

    def unload(self) -> None:
        if self._loaded:
            self.backend.unload()
            self._loaded = False


def _object_keys(track_id: str, difficulties: list[str]) -> dict[str, str]:
    base = f"rhythm/catalog/{track_id}"
    keys = {
        "audio": f"{base}/audio.m4a",
        "preview": f"{base}/preview.m4a",
        "metadata": f"{base}/metadata.json",
    }
    for d in difficulties:
        keys[f"chart_{d}"] = f"{base}/charts/{d}.json"
    return keys


__all__ = ["Pipeline", "track_dir", "is_paused", "pause", "resume", "_object_keys"]
