"""The fifteen pipeline step handlers (SPEC §18).

Each handler performs the work of the state it transitions *into*, is
**idempotent** (it checks for its own already-landed output and skips rework so
a resumed/retried job is safe), uses structured logging, and raises
:class:`~chart_worker.pipeline.errors.StepError` with a precise
:class:`~chart_worker.schema.JobFailureReason` on failure. No handler consumes
the upload token except :func:`step_published`, and that only inside the atomic
publish transaction (SPEC §10).
"""

from __future__ import annotations

import hashlib
import os
import tempfile
import uuid

from .. import ALGORITHM_VERSION
from ..analysis import AudioAnalysis, AudioAnalysisError, analyze_audio
from ..generate import generate_all_charts
from ..generate.charts import PROFILES
from ..schema import Chart, Difficulty, JobFailureReason, ProcessingJob, ProcessingState
from . import transcode as transcode_mod
from .context import PipelineContext
from .errors import StepError
from .models import AssetKind, SongRow

# Stable namespace for deterministic chart ids. The id is written as the
# song_charts PK *and* folded into the content hash, so a re-run reproduces the
# same id (making the write a true idempotent no-op) and the stored hash matches
# a recomputation over the stored row (CHART_FORMAT.md).
_CHART_ID_NAMESPACE = uuid.UUID("7f3b9d2e-1c4a-4e8b-9a6d-0f1e2d3c4b5a")
_DIFFICULTIES = (Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD)


def _chart_id(song_id: str, difficulty: str, chart_version: int) -> str:
    key = f"{song_id}:{difficulty}:{chart_version}:{ALGORITHM_VERSION}"
    return str(uuid.uuid5(_CHART_ID_NAMESPACE, key))


# Deterministic object-store keys for derived assets.
def _transcoded_key(song_id: str) -> str:
    return f"songs/{song_id}/transcoded.mp3"


def _preview_key(song_id: str) -> str:
    return f"songs/{song_id}/preview.mp3"


_AUDIO_MAGIC = (
    (b"RIFF", "wav"),       # WAV (RIFF....WAVE)
    (b"ID3", "mp3"),        # MP3 with ID3 tag
    (b"fLaC", "flac"),      # FLAC
    (b"OggS", "ogg"),       # Ogg
)


def _sniff_audio(data: bytes) -> bool:
    if len(data) < 4:
        return False
    head = data[:12]
    for magic, _name in _AUDIO_MAGIC:
        if head.startswith(magic):
            return True
    # Bare MP3 frame sync (0xFFE.. / 0xFFF..).
    if head[0] == 0xFF and (head[1] & 0xE0) == 0xE0:
        return True
    # MP4/M4A: '....ftyp' box.
    if len(head) >= 8 and head[4:8] == b"ftyp":
        return True
    return False


def _require_song(ctx: PipelineContext, song_id: str) -> SongRow:
    song = ctx.repo.get_song(song_id)
    if song is None:
        raise StepError(
            JobFailureReason.INTERNAL_ERROR, f"song {song_id} not found", retryable=False
        )
    return song


def _load_master(ctx: PipelineContext, song_id: str) -> bytes:
    cache_key = f"master:{song_id}"
    if cache_key in ctx.scratch:
        return ctx.scratch[cache_key]
    asset = ctx.repo.get_master_asset(song_id)
    if asset is None:
        raise StepError(
            JobFailureReason.FILE_VALIDATION_FAILED,
            "master audio asset missing",
            retryable=False,
        )
    try:
        data = ctx.objects.get_bytes(asset.storage_key)
    except Exception as exc:  # object store/network — transient
        raise StepError(
            JobFailureReason.FILE_VALIDATION_FAILED,
            f"could not read master from storage: {exc}",
            retryable=True,
        ) from exc
    ctx.scratch[cache_key] = data
    return data


def _load_transcoded(ctx: PipelineContext, song_id: str) -> bytes:
    cache_key = f"transcoded:{song_id}"
    if cache_key in ctx.scratch:
        return ctx.scratch[cache_key]
    key = _transcoded_key(song_id)
    if not ctx.objects.exists(key):
        raise StepError(
            JobFailureReason.ANALYSIS_FAILED,
            "transcoded audio missing (transcode step did not complete)",
            retryable=True,
        )
    data = ctx.objects.get_bytes(key)
    ctx.scratch[cache_key] = data
    return data


def _get_analysis(ctx: PipelineContext, song_id: str) -> AudioAnalysis:
    """Analyse the transcoded gameplay audio with the ONE analysis engine.

    Routes through :func:`chart_worker.analysis.analyze_audio` (librosa). The
    analyzer reads a file, so the transcoded bytes are written to a temp file.
    """
    cache_key = f"analysis:{song_id}"
    cached = ctx.scratch.get(cache_key)
    if isinstance(cached, AudioAnalysis):
        return cached
    data = _load_transcoded(ctx, song_id)
    fd, path = tempfile.mkstemp(suffix=".mp3", prefix="songmoney-analysis-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        try:
            analysis = analyze_audio(path, sample_rate=ctx.settings.analysis_sample_rate)
        except AudioAnalysisError as exc:  # missing/empty/too-short/undecodable
            raise StepError(
                JobFailureReason.ANALYSIS_FAILED, f"audio analysis failed: {exc}", retryable=False
            ) from exc
    finally:
        try:
            os.unlink(path)
        except OSError:  # pragma: no cover - best effort
            pass
    # Silent / beatless audio is not a playable rhythm track (SPEC §6).
    if not analysis.onset_times_ms and not analysis.beat_times_ms:
        raise StepError(
            JobFailureReason.ANALYSIS_FAILED,
            "audio has no detectable onsets or beats (silent / no musical content)",
            retryable=False,
        )
    ctx.scratch[cache_key] = analysis
    return analysis


def _audio_duration_ms(ctx: PipelineContext, song: SongRow) -> int:
    if song.duration_ms and song.duration_ms > 0:
        return song.duration_ms
    # Recover authoritative duration from the transcoded audio.
    data = _load_transcoded(ctx, song.song_id)
    return transcode_mod.probe(data, ctx.settings).duration_ms


# --- Step 3: file validation -------------------------------------------------
def step_file_validation(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    asset = ctx.repo.get_master_asset(song.song_id)
    if asset is None:
        raise StepError(
            JobFailureReason.FILE_VALIDATION_FAILED, "no master asset recorded", retryable=False
        )
    if asset.content_type not in ctx.settings.allowed_audio_types:
        raise StepError(
            JobFailureReason.UNSUPPORTED_FORMAT,
            f"content-type {asset.content_type!r} not allowed",
            retryable=False,
        )
    data = _load_master(ctx, song.song_id)
    size = len(data)
    if size == 0:
        raise StepError(JobFailureReason.FILE_VALIDATION_FAILED, "master is empty", retryable=False)
    if size > ctx.settings.max_audio_bytes:
        raise StepError(
            JobFailureReason.FILE_VALIDATION_FAILED,
            f"master {size} bytes exceeds limit {ctx.settings.max_audio_bytes}",
            retryable=False,
        )
    if not _sniff_audio(data):
        raise StepError(
            JobFailureReason.UNSUPPORTED_FORMAT,
            "master does not look like a supported audio container",
            retryable=False,
        )
    ctx.logger.info("file_validation_ok", song_id=song.song_id, size_bytes=size)


# --- Step 4: rights attestation ----------------------------------------------
def step_rights_attestation(ctx: PipelineContext, job: ProcessingJob) -> None:
    att = ctx.repo.get_rights_attestation(job.song_id)
    if att is None or not att.is_valid:
        raise StepError(
            JobFailureReason.INTERNAL_ERROR,
            "rights attestation missing or incomplete (owns/authorized/terms must all be true)",
            retryable=False,
        )
    ctx.logger.info("rights_attestation_ok", song_id=job.song_id, terms_version=att.terms_version)


# --- Step 5: metadata extraction ---------------------------------------------
def step_metadata_extraction(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    data = _load_master(ctx, song.song_id)
    probe = transcode_mod.probe(data, ctx.settings)
    content_hash = hashlib.sha256(data).hexdigest()
    # Record master hash (dedupe, SPEC §20) on the song and its master asset.
    ctx.repo.set_song_metadata(song.song_id, content_hash=content_hash)
    master = ctx.repo.get_master_asset(song.song_id)
    if master is not None and master.content_hash != content_hash:
        ctx.repo.upsert_asset(
            song_id=song.song_id,
            artist_id=master.artist_id,
            kind=AssetKind.MASTER,
            storage_key=master.storage_key,
            content_type=master.content_type,
            size_bytes=len(data),
            content_hash=content_hash,
        )
    ctx.logger.info(
        "metadata_extraction_ok",
        song_id=song.song_id,
        codec=probe.codec_name,
        sample_rate=probe.sample_rate,
        channels=probe.channels,
        probe_duration_ms=probe.duration_ms,
    )


# --- Step 6: audio transcoding -----------------------------------------------
def step_audio_transcoding(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    key = _transcoded_key(song.song_id)
    existing = ctx.repo.find_asset(song.song_id, AssetKind.TRANSCODED_AUDIO)
    if existing is not None and ctx.objects.exists(key):
        duration = _audio_duration_ms(ctx, song)
        ctx.repo.set_song_metadata(song.song_id, duration_ms=duration)
        ctx.logger.info("audio_transcoding_skip_existing", song_id=song.song_id)
        return

    master = _load_master(ctx, song.song_id)
    mp3, duration_ms = transcode_mod.transcode_to_mp3(master, ctx.settings)
    ctx.objects.put_bytes(key, mp3, content_type="audio/mpeg")
    ctx.scratch[f"transcoded:{song.song_id}"] = mp3
    ctx.repo.upsert_asset(
        song_id=song.song_id,
        artist_id=song.artist_id,
        kind=AssetKind.TRANSCODED_AUDIO,
        storage_key=key,
        content_type="audio/mpeg",
        size_bytes=len(mp3),
        content_hash=hashlib.sha256(mp3).hexdigest(),
    )
    ctx.repo.set_song_metadata(song.song_id, duration_ms=duration_ms)
    ctx.logger.info("audio_transcoding_ok", song_id=song.song_id, duration_ms=duration_ms, bytes=len(mp3))


# --- Step 7: preview generation ----------------------------------------------
def step_preview_generation(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    key = _preview_key(song.song_id)
    existing = ctx.repo.find_asset(song.song_id, AssetKind.PREVIEW)
    if existing is not None and ctx.objects.exists(key):
        ctx.logger.info("preview_generation_skip_existing", song_id=song.song_id)
        return
    transcoded = _load_transcoded(ctx, song.song_id)
    duration_ms = _audio_duration_ms(ctx, song)
    preview = transcode_mod.make_preview(transcoded, ctx.settings, duration_ms=duration_ms)
    ctx.objects.put_bytes(key, preview, content_type="audio/mpeg")
    ctx.repo.upsert_asset(
        song_id=song.song_id,
        artist_id=song.artist_id,
        kind=AssetKind.PREVIEW,
        storage_key=key,
        content_type="audio/mpeg",
        size_bytes=len(preview),
        content_hash=hashlib.sha256(preview).hexdigest(),
    )
    ctx.logger.info("preview_generation_ok", song_id=song.song_id, bytes=len(preview))


# --- Step 8: audio analysis --------------------------------------------------
def step_audio_analysis(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    analysis = _get_analysis(ctx, song.song_id)
    # Make the analysis duration authoritative on the song if not already set.
    duration_ms = _audio_duration_ms(ctx, song)
    ctx.repo.set_song_metadata(song.song_id, duration_ms=duration_ms)
    ctx.logger.info(
        "audio_analysis_ok",
        song_id=song.song_id,
        duration_ms=analysis.duration_ms,
        offset_ms=analysis.offset_ms,
        tempo_bpm=analysis.tempo_bpm,
        beats=len(analysis.beat_times_ms),
        onsets=len(analysis.onset_times_ms),
    )


def _ensure_charts(ctx: PipelineContext, song: SongRow) -> dict[Difficulty, Chart]:
    """Generate all three charts ONCE per run via the single generator.

    Memoised in ``scratch`` so the three chart states share one analysis +
    generation pass. The whole set uses one ``chart_version`` (SPEC §6
    versioning); ``min`` over the per-difficulty next-versions keeps a
    resumed/partial job from drifting difficulties onto different versions.
    """
    cache_key = f"charts:{song.song_id}"
    cached = ctx.scratch.get(cache_key)
    if cached is not None:
        return cached

    analysis = _get_analysis(ctx, song.song_id)
    chart_version = min(
        ctx.repo.next_chart_version(song.song_id, d.value) for d in _DIFFICULTIES
    )
    chart_ids = {d: _chart_id(song.song_id, d.value, chart_version) for d in _DIFFICULTIES}
    try:
        charts = generate_all_charts(
            analysis,
            song_id=song.song_id,
            chart_ids=chart_ids,
            chart_version=chart_version,
            algorithm_version=ALGORITHM_VERSION,
        )
    except Exception as exc:  # generation/validation failure is deterministic
        raise StepError(
            JobFailureReason.CHART_GENERATION_FAILED,
            f"chart generation failed: {exc}",
            retryable=False,
        ) from exc
    ctx.scratch[cache_key] = charts
    return charts


def _write_difficulty(ctx: PipelineContext, job: ProcessingJob, difficulty: Difficulty) -> None:
    song = _require_song(ctx, job.song_id)
    # Idempotent reprocess: a current chart already generated by THIS engine
    # version is left as-is — a re-queued job never bumps the version or
    # regenerates (SPEC §6 immutability). Only a different algorithm_version
    # (re-generation) produces a new version.
    existing = ctx.repo.find_current_chart(song.song_id, difficulty.value)
    if existing is not None and existing.get("algorithm_version") == ALGORITHM_VERSION:
        ctx.logger.info(
            "chart_skip_existing", song_id=song.song_id, difficulty=difficulty.value,
            chart_version=existing.get("chart_version"),
        )
        return
    charts = _ensure_charts(ctx, song)
    chart = charts[difficulty]
    ctx.repo.write_chart(
        chart_id=chart.chart_id,
        song_id=chart.song_id,
        difficulty=chart.difficulty.value,
        chart_version=chart.chart_version,
        algorithm_version=chart.algorithm_version,
        audio_duration_ms=chart.audio_duration_ms,
        offset_ms=chart.offset_ms,
        max_score=chart.max_score,
        note_count=chart.note_count,
        content_hash=chart.content_hash,
        notes=[{"t_ms": n.t_ms, "lane": n.lane, "kind": n.kind.value} for n in chart.notes],
    )
    ctx.logger.info(
        "chart_generated", song_id=song.song_id, difficulty=difficulty.value,
        chart_version=chart.chart_version, note_count=chart.note_count,
        content_hash=chart.content_hash,
    )


# --- Steps 9/10/11: chart generation -----------------------------------------
def step_chart_easy(ctx: PipelineContext, job: ProcessingJob) -> None:
    _write_difficulty(ctx, job, Difficulty.EASY)


def step_chart_medium(ctx: PipelineContext, job: ProcessingJob) -> None:
    _write_difficulty(ctx, job, Difficulty.MEDIUM)


def step_chart_hard(ctx: PipelineContext, job: ProcessingJob) -> None:
    _write_difficulty(ctx, job, Difficulty.HARD)


# --- Step 12: quality validation ---------------------------------------------
def _lane_run_ok(notes: list[dict], max_run: int) -> bool:
    last_lane: int | None = None
    run = 0
    for note in sorted(notes, key=lambda n: (n["t_ms"], n["lane"])):
        lane = note["lane"]
        if lane == last_lane:
            run += 1
            if run > max_run:
                return False
        else:
            last_lane = lane
            run = 1
    return True


def step_quality_validation(ctx: PipelineContext, job: ProcessingJob) -> None:
    song = _require_song(ctx, job.song_id)
    counts: dict[str, int] = {}
    for difficulty in (Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD):
        row = ctx.repo.find_current_chart(song.song_id, difficulty.value)
        if row is None:
            raise StepError(
                JobFailureReason.QUALITY_VALIDATION_FAILED,
                f"missing {difficulty.value} chart at quality validation",
                retryable=False,
            )
        notes = row.get("notes") or []
        note_count = int(row.get("note_count", len(notes)))
        if note_count != len(notes):
            raise StepError(
                JobFailureReason.QUALITY_VALIDATION_FAILED,
                f"{difficulty.value}: note_count disagrees with notes array",
                retryable=False,
            )
        duration = int(row.get("audio_duration_ms", 0))
        for note in notes:
            if not (0 <= note["lane"] < 4):
                raise StepError(
                    JobFailureReason.QUALITY_VALIDATION_FAILED,
                    f"{difficulty.value}: lane out of range", retryable=False,
                )
            if note["t_ms"] < 0 or note["t_ms"] > duration:
                raise StepError(
                    JobFailureReason.QUALITY_VALIDATION_FAILED,
                    f"{difficulty.value}: note outside audio duration", retryable=False,
                )
        max_run = PROFILES[difficulty].max_same_lane_run
        if not _lane_run_ok(notes, max_run):
            raise StepError(
                JobFailureReason.QUALITY_VALIDATION_FAILED,
                f"{difficulty.value}: identical-lane run exceeds {max_run}", retryable=False,
            )
        counts[difficulty.value] = note_count

    if counts["hard"] < ctx.settings.min_hard_notes:
        raise StepError(
            JobFailureReason.QUALITY_VALIDATION_FAILED,
            f"hard chart has {counts['hard']} notes (< {ctx.settings.min_hard_notes}); not playable",
            retryable=False,
        )
    if not (counts["easy"] <= counts["medium"] <= counts["hard"]):
        raise StepError(
            JobFailureReason.QUALITY_VALIDATION_FAILED,
            f"difficulty progression not monotonic: {counts}", retryable=False,
        )
    ctx.logger.info("quality_validation_ok", song_id=song.song_id, note_counts=counts)


# --- Step 13: moderation eligibility -----------------------------------------
def step_moderation_eligibility(ctx: PipelineContext, job: ProcessingJob) -> None:
    # UGC moderation scaffolding (SPEC §15): eligibility requires a recorded
    # rights attestation and no open copyright takedown. KYC/geo hooks are
    # pluggable and no-op in dev (SPEC §15) — this is the structural gate, not a
    # bypass.
    att = ctx.repo.get_rights_attestation(job.song_id)
    if att is None or not att.is_valid:
        raise StepError(
            JobFailureReason.INTERNAL_ERROR,
            "moderation: rights attestation not on file", retryable=False,
        )
    if ctx.repo.has_open_copyright_request(job.song_id):
        raise StepError(
            JobFailureReason.INTERNAL_ERROR,
            "moderation: an open copyright request blocks publication", retryable=False,
        )
    ctx.logger.info("moderation_eligibility_ok", song_id=job.song_id)


# --- Step 14: ready for publication ------------------------------------------
def step_ready_for_publication(ctx: PipelineContext, job: ProcessingJob) -> None:
    ctx.repo.set_song_metadata(job.song_id, status="ready")
    ctx.logger.info("ready_for_publication_ok", song_id=job.song_id)


# --- Step 15: published (consumes the upload token, atomically) --------------
def step_published(ctx: PipelineContext, job: ProcessingJob) -> None:
    # Idempotency key ties the single publish-consume ledger row to this song so
    # a re-run can never double-spend (DATA_MODEL token_transactions UNIQUE).
    # MUST be byte-identical to the API publish path's key
    # (`entitlements/publish.ts::publishIdempotencyKey`) so whichever publish path
    # runs first consumes the one token and the other is an idempotent no-op via
    # the UNIQUE(idempotency_key) dedupe — no cross-path double-spend (SPEC §10).
    idempotency_key = f"publish_consume:{job.song_id}"
    spent = ctx.repo.publish_song(job.song_id, idempotency_key=idempotency_key)
    ctx.scratch[f"token_spent:{job.song_id}"] = spent
    ctx.logger.info("published_ok", song_id=job.song_id, token_spent=spent)


# Map each target state to its handler. The runner walks these in order.
STEP_HANDLERS = {
    ProcessingState.FILE_VALIDATION: step_file_validation,
    ProcessingState.RIGHTS_ATTESTATION_RECORDED: step_rights_attestation,
    ProcessingState.METADATA_EXTRACTION: step_metadata_extraction,
    ProcessingState.AUDIO_TRANSCODING: step_audio_transcoding,
    ProcessingState.PREVIEW_GENERATION: step_preview_generation,
    ProcessingState.AUDIO_ANALYSIS: step_audio_analysis,
    ProcessingState.CHART_EASY: step_chart_easy,
    ProcessingState.CHART_MEDIUM: step_chart_medium,
    ProcessingState.CHART_HARD: step_chart_hard,
    ProcessingState.QUALITY_VALIDATION: step_quality_validation,
    ProcessingState.MODERATION_ELIGIBILITY: step_moderation_eligibility,
    ProcessingState.READY_FOR_PUBLICATION: step_ready_for_publication,
    ProcessingState.PUBLISHED: step_published,
}
