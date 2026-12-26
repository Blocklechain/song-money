"""Quality-validation step tests (SPEC §6 step 12, §23)."""

from __future__ import annotations

import pytest

from chart_worker.pipeline import devkit, steps
from chart_worker.pipeline.context import PipelineContext
from chart_worker.pipeline.errors import StepError
from chart_worker.pipeline.logging import get_logger
from chart_worker.pipeline.settings import PipelineSettings
from chart_worker.pipeline.models import SongRow
from chart_worker.schema import JobFailureReason, ProcessingJob, ProcessingState


def _ctx_with_song(repo):
    repo.songs["s"] = SongRow(song_id="s", artist_id="a", title="t", status="processing")
    return PipelineContext(
        repo=repo, objects=devkit.InMemoryObjectStore(), settings=PipelineSettings(),
        logger=get_logger("test.quality"),
    )


def _job():
    return ProcessingJob(
        job_id="j", song_id="s", state=ProcessingState.CHART_HARD, attempts=1, max_attempts=3,
        created_at="2026-01-01T00:00:00Z", updated_at="2026-01-01T00:00:00Z", history=[],
    )


def _note(t, lane):
    return {"t_ms": t, "lane": lane, "kind": "tap"}


def _write(repo, difficulty, notes):
    repo.write_chart(
        chart_id=f"chart-s-{difficulty}-1", song_id="s", difficulty=difficulty,
        chart_version=1, algorithm_version="1.0.0",
        audio_duration_ms=20000, offset_ms=0, max_score=1000, note_count=len(notes),
        content_hash="a" * 64, notes=notes,
    )


def test_passes_for_well_formed_monotonic_charts():
    repo = devkit.InMemoryRepository()
    ctx = _ctx_with_song(repo)
    _write(repo, "easy", [_note(i * 500, i % 4) for i in range(10)])
    _write(repo, "medium", [_note(i * 300, i % 4) for i in range(20)])
    _write(repo, "hard", [_note(i * 150, i % 4) for i in range(40)])
    steps.step_quality_validation(ctx, _job())  # no raise


def test_fails_when_hard_has_too_few_notes():
    repo = devkit.InMemoryRepository()
    ctx = _ctx_with_song(repo)
    _write(repo, "easy", [_note(i * 500, i % 4) for i in range(3)])
    _write(repo, "medium", [_note(i * 400, i % 4) for i in range(4)])
    _write(repo, "hard", [_note(i * 300, i % 4) for i in range(5)])  # < min_hard_notes
    with pytest.raises(StepError) as exc:
        steps.step_quality_validation(ctx, _job())
    assert exc.value.reason is JobFailureReason.QUALITY_VALIDATION_FAILED
    assert exc.value.retryable is False


def test_fails_when_progression_not_monotonic():
    repo = devkit.InMemoryRepository()
    ctx = _ctx_with_song(repo)
    _write(repo, "easy", [_note(i * 150, i % 4) for i in range(40)])  # easy denser than hard
    _write(repo, "medium", [_note(i * 300, i % 4) for i in range(20)])
    _write(repo, "hard", [_note(i * 500, i % 4) for i in range(10)])
    with pytest.raises(StepError) as exc:
        steps.step_quality_validation(ctx, _job())
    assert exc.value.reason is JobFailureReason.QUALITY_VALIDATION_FAILED


def test_fails_on_long_identical_lane_run():
    repo = devkit.InMemoryRepository()
    ctx = _ctx_with_song(repo)
    _write(repo, "easy", [_note(i * 500, 0) for i in range(10)])  # all lane 0 → long run
    _write(repo, "medium", [_note(i * 300, i % 4) for i in range(20)])
    _write(repo, "hard", [_note(i * 150, i % 4) for i in range(40)])
    with pytest.raises(StepError) as exc:
        steps.step_quality_validation(ctx, _job())
    assert exc.value.reason is JobFailureReason.QUALITY_VALIDATION_FAILED


def test_silent_audio_fails_analysis(scenario_factory, make_silent):
    from chart_worker.pipeline import machine

    s = scenario_factory(master=make_silent())
    result = machine.process_job(s.harness.store, s.harness.context, s.job)
    assert result.final_state is ProcessingState.FAILED
    assert result.failure_reason == JobFailureReason.ANALYSIS_FAILED.value
    assert s.harness.repo.publish_consume_count(s.song_id) == 0
