"""The TrackSpec (generation request) and TrackMeta (full provenance record).

A TrackSpec fully determines a generation job: genre/subgenre, prompt, seed,
target BPM/key/duration and the randomized musical attributes. TrackMeta is the
spec plus everything measured/produced downstream (measured BPM, model id, QC,
rights provenance, object keys) — the row that becomes the catalog record.
"""

from __future__ import annotations

import hashlib
from dataclasses import asdict, dataclass, field
from typing import Any


@dataclass(frozen=True)
class TrackSpec:
    track_id: str              # UUID
    title: str
    genre: str
    subgenre: str
    group: str
    prompt: str
    seed: int
    target_bpm: int
    musical_key: str           # e.g. "F# minor"
    duration_s: int
    # Randomized musical attributes (for diversity accounting + dedupe).
    attributes: dict[str, str] = field(default_factory=dict)

    def dedupe_key(self) -> str:
        """Stable fingerprint of the *creative intent* (not the seed alone), used
        to prevent near-duplicate generation jobs (spec Phase 2)."""
        basis = "|".join([
            self.genre, self.subgenre, self.musical_key,
            self.attributes.get("mood", ""),
            self.attributes.get("drum_pattern", ""),
            self.attributes.get("bass", ""),
            self.attributes.get("melody", ""),
            self.attributes.get("arrangement", ""),
            str(self.target_bpm),
        ])
        return hashlib.sha256(basis.encode("utf-8")).hexdigest()

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class TrackMeta:
    spec: TrackSpec
    # Produced / measured downstream.
    model_name: str = ""
    model_version: str = ""
    generated_at: str = ""          # ISO-8601 UTC
    audio_path: str = ""            # local original (kept during processing)
    measured_bpm: float | None = None
    measured_duration_ms: int | None = None
    measured_key: str | None = None
    qc: dict[str, Any] = field(default_factory=dict)
    rights_status: str = "ai_generated"     # provenance class
    rights_note: str = ""
    status: str = "pending"
    object_keys: dict[str, str] = field(default_factory=dict)   # audio/preview/charts
    audio_fingerprint: str = ""

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d["spec"] = self.spec.to_dict()
        return d
