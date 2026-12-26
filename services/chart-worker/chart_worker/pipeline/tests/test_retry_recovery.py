"""Retry, recovery, and timeout behaviour (SPEC §18, §23)."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest

from chart_worker.pipeline import machine, steps
from chart_worker.pipeline.errors import StepError, StepTimeout
from chart_worker.schema import JobFailureReason, ProcessingState


def test_transient_failure_releases_then_succeeds(scenario, monkeypatch):
    s = scenario
    calls = {"n": 0}
    real = steps.step_audio_transcoding

    def flaky(ctx, job):
        calls["n"] += 1
        if calls["n"] == 1:
            raise StepError(JobFailureReason.TRANSCODE_FAILED, "transient", retryable=True)
        return real(ctx, job)

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.AUDIO_TRANSCODING, flaky)

    first = machine.process_job(s.harness.store, s.harness.context, s.job)
    assert first.succeeded is False
    job = s.harness.store.get(s.job.job_id)
    # Held at the state before transcoding (not failed), ready for a re-claim.
    assert job.state is ProcessingState.METADATA_EXTRACTION
    assert job.locked_by is None  # released for a re-claim
    assert job.attempts == 1

    second = machine.process_job(s.harness.store, s.harness.context, job)
    assert second.succeeded is True
    assert second.final_state is ProcessingState.PUBLISHED
    assert s.harness.repo.publish_consume_count(s.song_id) == 1


def test_non_retryable_failure_is_terminal(scenario, monkeypatch):
    s = scenario

    def boom(ctx, job):
        raise StepError(JobFailureReason.UNSUPPORTED_FORMAT, "bad file", retryable=False)

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.FILE_VALIDATION, boom)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)

    job = s.harness.store.get(s.job.job_id)
    assert result.final_state is ProcessingState.FAILED
    assert job.state is ProcessingState.FAILED
    assert job.failure_reason is JobFailureReason.UNSUPPORTED_FORMAT
    assert job.retry_eligible is False
    assert s.harness.repo.publish_consume_count(s.song_id) == 0


def test_exhausted_attempts_fails_terminally(scenario_factory, monkeypatch):
    s = scenario_factory(max_attempts=1)

    def flaky(ctx, job):
        raise StepError(JobFailureReason.ANALYSIS_FAILED, "still flaky", retryable=True)

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.AUDIO_TRANSCODING, flaky)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)

    job = s.harness.store.get(s.job.job_id)
    assert result.final_state is ProcessingState.FAILED
    assert job.state is ProcessingState.FAILED
    assert job.failure_reason is JobFailureReason.ANALYSIS_FAILED
    assert job.retry_eligible is True  # a transient fault may be retried by an operator
    assert s.harness.repo.publish_consume_count(s.song_id) == 0


def test_unexpected_exception_is_retryable_internal_error(scenario_factory, monkeypatch):
    s = scenario_factory(max_attempts=1)

    def kaboom(ctx, job):
        raise RuntimeError("unexpected")

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.METADATA_EXTRACTION, kaboom)
    machine.process_job(s.harness.store, s.harness.context, s.job)
    job = s.harness.store.get(s.job.job_id)
    assert job.state is ProcessingState.FAILED
    assert job.failure_reason is JobFailureReason.INTERNAL_ERROR


def test_timeout_maps_to_worker_timeout(scenario, monkeypatch):
    s = scenario

    def slow(ctx, job):
        raise StepTimeout("simulated step timeout")

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.AUDIO_ANALYSIS, slow)
    machine.process_job(s.harness.store, s.harness.context, s.job)
    job = s.harness.store.get(s.job.job_id)
    # First attempt (attempts=1 < max=3) → released for retry, state held before analysis.
    assert job.state is ProcessingState.PREVIEW_GENERATION
    assert job.locked_by is None


def test_recover_stalled_releases_expired_leases(scenario):
    s = scenario
    store = s.harness.store
    # Simulate a crashed worker that left a stale lease.
    stale = store.get(s.job.job_id)
    stale.state = ProcessingState.AUDIO_TRANSCODING
    stale.locked_by = "dead-worker"
    stale.locked_at = (datetime.now(timezone.utc) - timedelta(hours=2)).isoformat()

    recovered = store.recover_stalled(visibility_timeout_seconds=1800)
    assert recovered == 1
    assert store.get(s.job.job_id).locked_by is None

    # And it is claimable again.
    claimed = store.claim_next("w2", batch_size=1)
    assert [j.job_id for j in claimed] == [s.job.job_id]


def test_real_wallclock_timeout(scenario, monkeypatch):
    import time

    s = scenario
    # Tiny budget + a genuinely slow step exercises the ThreadPool timeout path.
    s.harness.context.settings = s.harness.settings.__class__(step_timeout_seconds=1)

    def sleeper(ctx, job):
        time.sleep(2.0)

    monkeypatch.setitem(steps.STEP_HANDLERS, ProcessingState.FILE_VALIDATION, sleeper)
    machine.process_job(s.harness.store, s.harness.context, s.job)
    job = s.harness.store.get(s.job.job_id)
    # Released for retry (attempts remain) after the worker_timeout.
    assert job.state is ProcessingState.UPLOAD_COMPLETED
    assert job.locked_by is None


@pytest.mark.parametrize("state", [ProcessingState.PUBLISHED, ProcessingState.FAILED])
def test_terminal_job_is_never_reprocessed(scenario_factory, state):
    s = scenario_factory(state=state)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)
    assert result.transitions == []
    assert s.harness.repo.publish_consume_count(s.song_id) == 0
