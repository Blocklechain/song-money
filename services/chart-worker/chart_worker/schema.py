"""Pydantic contract mirror (SPEC §6, §17, §18).

These models mirror ``packages/contracts`` EXACTLY so a chart written by the
Python worker round-trips through the TypeScript schema unchanged. When
``packages/contracts`` changes, update this file in the same change.
"""

from __future__ import annotations

from enum import StrEnum

from pydantic import BaseModel, Field, field_validator, model_validator

# Fixed four-lane layout for portrait mobile (SPEC §4).
LANE_COUNT = 4


class Difficulty(StrEnum):
    EASY = "easy"
    MEDIUM = "medium"
    HARD = "hard"


class NoteKind(StrEnum):
    TAP = "tap"
    HOLD = "hold"  # reserved; not emitted by algorithm v1


class ProcessingState(StrEnum):
    UPLOAD_INITIATED = "upload_initiated"  # 1
    UPLOAD_COMPLETED = "upload_completed"  # 2
    FILE_VALIDATION = "file_validation"  # 3
    RIGHTS_ATTESTATION_RECORDED = "rights_attestation_recorded"  # 4
    METADATA_EXTRACTION = "metadata_extraction"  # 5
    AUDIO_TRANSCODING = "audio_transcoding"  # 6
    PREVIEW_GENERATION = "preview_generation"  # 7
    AUDIO_ANALYSIS = "audio_analysis"  # 8
    CHART_EASY = "chart_easy"  # 9
    CHART_MEDIUM = "chart_medium"  # 10
    CHART_HARD = "chart_hard"  # 11
    QUALITY_VALIDATION = "quality_validation"  # 12
    MODERATION_ELIGIBILITY = "moderation_eligibility"  # 13
    READY_FOR_PUBLICATION = "ready_for_publication"  # 14
    PUBLISHED = "published"  # 15
    FAILED = "failed"  # terminal failure


# Canonical happy-path order (excludes FAILED). Mirrors PROCESSING_STATE_ORDER.
PROCESSING_STATE_ORDER: tuple[ProcessingState, ...] = (
    ProcessingState.UPLOAD_INITIATED,
    ProcessingState.UPLOAD_COMPLETED,
    ProcessingState.FILE_VALIDATION,
    ProcessingState.RIGHTS_ATTESTATION_RECORDED,
    ProcessingState.METADATA_EXTRACTION,
    ProcessingState.AUDIO_TRANSCODING,
    ProcessingState.PREVIEW_GENERATION,
    ProcessingState.AUDIO_ANALYSIS,
    ProcessingState.CHART_EASY,
    ProcessingState.CHART_MEDIUM,
    ProcessingState.CHART_HARD,
    ProcessingState.QUALITY_VALIDATION,
    ProcessingState.MODERATION_ELIGIBILITY,
    ProcessingState.READY_FOR_PUBLICATION,
    ProcessingState.PUBLISHED,
)

TERMINAL_PROCESSING_STATES: frozenset[ProcessingState] = frozenset(
    {ProcessingState.PUBLISHED, ProcessingState.FAILED}
)


def processing_state_progress(state: ProcessingState) -> int | None:
    """1-based step number along the happy path, or ``None`` for FAILED."""
    try:
        return PROCESSING_STATE_ORDER.index(state) + 1
    except ValueError:
        return None


class JobFailureReason(StrEnum):
    FILE_VALIDATION_FAILED = "file_validation_failed"
    UNSUPPORTED_FORMAT = "unsupported_format"
    METADATA_EXTRACTION_FAILED = "metadata_extraction_failed"
    TRANSCODE_FAILED = "transcode_failed"
    PREVIEW_FAILED = "preview_failed"
    ANALYSIS_FAILED = "analysis_failed"
    CHART_GENERATION_FAILED = "chart_generation_failed"
    QUALITY_VALIDATION_FAILED = "quality_validation_failed"
    WORKER_TIMEOUT = "worker_timeout"
    MAX_ATTEMPTS_EXCEEDED = "max_attempts_exceeded"
    INTERNAL_ERROR = "internal_error"


class ChartNote(BaseModel):
    """A single note event. Mirrors contracts ChartNote."""

    t_ms: int = Field(ge=0)
    lane: int = Field(ge=0, le=LANE_COUNT - 1)
    kind: NoteKind
    d_ms: int | None = Field(default=None, ge=0)


class Chart(BaseModel):
    """A complete, versioned, immutable chart. Mirrors contracts Chart."""

    chart_id: str
    song_id: str
    difficulty: Difficulty
    algorithm_version: str
    chart_version: int = Field(ge=1)
    audio_duration_ms: int = Field(ge=1)
    offset_ms: int
    lanes: int = Field(default=LANE_COUNT)
    notes: list[ChartNote]
    max_score: int = Field(ge=0)
    note_count: int = Field(ge=0)
    content_hash: str = Field(pattern=r"^[0-9a-f]{64}$")

    @field_validator("lanes")
    @classmethod
    def _lanes_fixed(cls, v: int) -> int:
        if v != LANE_COUNT:
            raise ValueError(f"lanes must be {LANE_COUNT}")
        return v

    @model_validator(mode="after")
    def _validity_rules(self) -> "Chart":
        # Mirror the cross-field validity rules enforced by the TS schema.
        if self.note_count != len(self.notes):
            raise ValueError(
                f"note_count ({self.note_count}) != notes length ({len(self.notes)})"
            )
        previous_t = -1
        seen: set[tuple[int, int]] = set()
        for note in self.notes:
            if note.t_ms > self.audio_duration_ms:
                raise ValueError(f"note at {note.t_ms}ms past audio_duration_ms")
            end = note.t_ms + (note.d_ms or 0)
            if end > self.audio_duration_ms:
                raise ValueError(f"hold note ends at {end}ms past audio_duration_ms")
            if note.t_ms < previous_t:
                raise ValueError("notes must be sorted by t_ms")
            key = (note.t_ms, note.lane)
            if key in seen:
                raise ValueError(f"duplicate note at t_ms={note.t_ms} lane={note.lane}")
            seen.add(key)
            previous_t = note.t_ms
        return self


class JobHistoryEntry(BaseModel):
    """One entry in a job's transition history. Mirrors contracts JobHistoryEntry."""

    state: ProcessingState
    at: str
    detail: str | None = None


class ProcessingJob(BaseModel):
    """The durable job record. Mirrors contracts ProcessingJob / processing_jobs."""

    job_id: str
    song_id: str
    batch_id: str | None = None
    state: ProcessingState
    attempts: int = Field(ge=0)
    max_attempts: int = Field(ge=1)
    failure_reason: JobFailureReason | None = None
    error_message: str | None = None
    retry_eligible: bool = True
    locked_by: str | None = None
    locked_at: str | None = None
    history: list[JobHistoryEntry] = Field(default_factory=list)
    created_at: str
    updated_at: str
