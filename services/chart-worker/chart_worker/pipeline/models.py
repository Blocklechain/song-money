"""Plain data records passed between the pipeline, its ports, and its steps.

These are transport dataclasses (rows read from / written to the repository,
analysis output, a generated chart). The *chart wire shape* itself is the
pydantic :class:`chart_worker.schema.Chart` mirror of ``packages/contracts`` —
never redefined here.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import StrEnum

from ..schema import ProcessingState


class AssetKind(StrEnum):
    """Mirrors ``song_assets.kind`` (DATA_MODEL.md)."""

    MASTER = "master"
    ARTWORK = "artwork"
    TRANSCODED_AUDIO = "transcoded_audio"
    PREVIEW = "preview"
    CHART = "chart"


@dataclass(frozen=True, slots=True)
class SongRow:
    """A row of ``songs`` (fields the pipeline needs)."""

    song_id: str
    artist_id: str
    title: str
    status: str
    duration_ms: int | None = None
    content_hash: str | None = None


@dataclass(frozen=True, slots=True)
class AssetRow:
    """A row of ``song_assets``."""

    asset_id: str
    song_id: str | None
    artist_id: str
    kind: AssetKind
    storage_key: str
    content_type: str
    size_bytes: int | None = None
    content_hash: str | None = None
    uploaded: bool = False


@dataclass(frozen=True, slots=True)
class AttestationRow:
    """A row of ``song_rights_attestations`` (SPEC §15; pipeline step 4)."""

    song_id: str
    artist_id: str
    owns_rights: bool
    authorized_to_publish: bool
    accepts_terms: bool
    terms_version: str

    @property
    def is_valid(self) -> bool:
        return self.owns_rights and self.authorized_to_publish and self.accepts_terms


@dataclass(slots=True)
class PipelineResult:
    """Outcome of :func:`chart_worker.pipeline.process_job`."""

    job_id: str
    song_id: str
    final_state: ProcessingState
    succeeded: bool
    #: States transitioned *this run* (empty when the job was already terminal).
    transitions: list[ProcessingState] = field(default_factory=list)
    failure_reason: str | None = None
    message: str | None = None
    token_spent: bool = False
