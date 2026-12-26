"""Idempotency + resume tests (SPEC §23: re-running a completed job is a no-op)."""

from __future__ import annotations

from datetime import datetime, timezone

from chart_worker.pipeline import machine
from chart_worker.pipeline.steps import _write_difficulty
from chart_worker.schema import Difficulty, ProcessingJob, ProcessingState


def test_rerunning_completed_job_is_noop(scenario):
    s = scenario
    first = machine.process_job(s.harness.store, s.harness.context, s.job)
    assert first.succeeded and first.token_spent

    hashes_before = {
        d: s.harness.repo.find_current_chart(s.song_id, d)["content_hash"]
        for d in ("easy", "medium", "hard")
    }
    consume_before = s.harness.repo.publish_consume_count(s.song_id)

    # Re-run the very same (now terminal) job.
    second = machine.process_job(s.harness.store, s.harness.context, s.job)
    assert second.final_state is ProcessingState.PUBLISHED
    assert second.token_spent is False  # nothing re-spent

    assert s.harness.repo.publish_consume_count(s.song_id) == consume_before == 1
    hashes_after = {
        d: s.harness.repo.find_current_chart(s.song_id, d)["content_hash"]
        for d in ("easy", "medium", "hard")
    }
    assert hashes_after == hashes_before


def test_requeued_job_for_published_song_does_not_double_spend(scenario):
    s = scenario
    machine.process_job(s.harness.store, s.harness.context, s.job)
    assert s.harness.repo.publish_consume_count(s.song_id) == 1

    # A second, independently-queued job for the same song (e.g. a manual
    # reprocess). Charts already exist; publish already spent.
    now = datetime.now(timezone.utc).isoformat()
    requeued = ProcessingJob(
        job_id="99999999-9999-4999-8999-999999999999", song_id=s.song_id,
        state=ProcessingState.UPLOAD_COMPLETED, attempts=0, max_attempts=3,
        created_at=now, updated_at=now, history=[],
    )
    s.harness.store.add(requeued)
    result = machine.process_job(s.harness.store, s.harness.context, requeued)

    assert result.final_state is ProcessingState.PUBLISHED
    assert result.token_spent is False
    assert s.harness.repo.publish_consume_count(s.song_id) == 1  # still exactly once
    # No duplicate chart versions created.
    assert s.harness.repo.chart_versions[(s.song_id, "easy")] == [1]


def test_regenerating_chart_step_is_idempotent(scenario):
    s = scenario
    ctx = s.harness.context
    # Advance far enough that transcoded audio + analysis are available.
    from chart_worker.pipeline import steps

    steps.step_file_validation(ctx, s.job)
    steps.step_audio_transcoding(ctx, s.job)

    _write_difficulty(ctx, s.job, Difficulty.EASY)
    _write_difficulty(ctx, s.job, Difficulty.EASY)  # second call: no-op

    assert s.harness.repo.chart_versions[(s.song_id, "easy")] == [1]
    assert len(s.harness.repo.charts[(s.song_id, "easy")]) == 1
