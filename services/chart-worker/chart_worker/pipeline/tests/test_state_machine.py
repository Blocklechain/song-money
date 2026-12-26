"""State-transition tests for the §18 pipeline (SPEC §23)."""

from __future__ import annotations

from chart_worker.pipeline import machine
from chart_worker.schema import PROCESSING_STATE_ORDER, ProcessingState


def test_happy_path_publishes_three_charts(scenario):
    s = scenario
    result = machine.process_job(s.harness.store, s.harness.context, s.job)

    assert result.succeeded is True
    assert result.final_state is ProcessingState.PUBLISHED
    assert result.token_spent is True

    repo = s.harness.repo
    counts = {}
    for difficulty in ("easy", "medium", "hard"):
        chart = repo.find_current_chart(s.song_id, difficulty)
        assert chart is not None, f"missing {difficulty} chart"
        assert chart["chart_version"] == 1
        assert chart["note_count"] == len(chart["notes"])
        counts[difficulty] = chart["note_count"]

    # Musically meaningful difficulty progression (SPEC §6).
    assert counts["easy"] <= counts["medium"] <= counts["hard"]

    song = repo.songs[s.song_id]
    assert song.status == "published"
    assert song.duration_ms and song.duration_ms > 0
    assert song.content_hash is not None  # master dedupe hash recorded


def test_full_transition_history_recorded(scenario):
    s = scenario
    machine.process_job(s.harness.store, s.harness.context, s.job)
    job = s.harness.store.get(s.job.job_id)

    # Every worker-driven state from file_validation through published is logged.
    logged = [entry.state for entry in job.history]
    worker_states = [
        st for st in PROCESSING_STATE_ORDER
        if PROCESSING_STATE_ORDER.index(st) >= PROCESSING_STATE_ORDER.index(ProcessingState.FILE_VALIDATION)
    ]
    assert logged == worker_states
    assert job.state is ProcessingState.PUBLISHED


def test_run_cycle_claims_and_processes(scenario):
    s = scenario
    results = machine.run_cycle(s.harness.store, s.harness.context, worker_id="w1", batch_size=5)
    assert len(results) == 1
    assert results[0].succeeded is True
    assert results[0].final_state is ProcessingState.PUBLISHED


def test_job_awaiting_upload_completion_is_released_not_failed(scenario_factory):
    s = scenario_factory(state=ProcessingState.UPLOAD_INITIATED)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)
    job = s.harness.store.get(s.job.job_id)

    assert result.succeeded is False
    assert job.state is ProcessingState.UPLOAD_INITIATED  # untouched
    assert job.locked_by is None  # released for the API to advance
    assert s.harness.repo.publish_consume_count(s.song_id) == 0
