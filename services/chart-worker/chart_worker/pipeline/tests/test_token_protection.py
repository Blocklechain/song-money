"""Token-protection tests (SPEC §10, §23).

A token is consumed ONLY on reaching ``published``; a failure anywhere before or
during publish must leave the artist's upload-token balance untouched.
"""

from __future__ import annotations

import pytest

from chart_worker.pipeline import machine, steps
from chart_worker.schema import JobFailureReason, ProcessingState


def _free_balance(scenario) -> int:
    return scenario.harness.repo.accounts[(scenario.user_id, "upload")].free


@pytest.mark.parametrize(
    "fail_state",
    [
        ProcessingState.METADATA_EXTRACTION,
        ProcessingState.AUDIO_TRANSCODING,
        ProcessingState.CHART_HARD,
        ProcessingState.QUALITY_VALIDATION,
        ProcessingState.MODERATION_ELIGIBILITY,
        ProcessingState.READY_FOR_PUBLICATION,
    ],
)
def test_token_not_consumed_when_a_step_fails(scenario, monkeypatch, fail_state):
    s = scenario
    before = _free_balance(s)

    def boom(ctx, job):
        raise steps.StepError(JobFailureReason.INTERNAL_ERROR, "fail", retryable=False)

    monkeypatch.setitem(steps.STEP_HANDLERS, fail_state, boom)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)

    assert result.final_state is ProcessingState.FAILED
    assert result.token_spent is False
    assert s.harness.repo.publish_consume_count(s.song_id) == 0
    assert _free_balance(s) == before  # balance untouched
    assert s.harness.repo.songs[s.song_id].status != "published"


def test_insufficient_tokens_blocks_publish_without_consuming(scenario_factory):
    s = scenario_factory(free_tokens=0, purchased_tokens=0)
    result = machine.process_job(s.harness.store, s.harness.context, s.job)

    assert result.final_state is ProcessingState.FAILED
    assert result.token_spent is False
    assert s.harness.repo.publish_consume_count(s.song_id) == 0
    # Charts were still generated and the song reached 'ready' — only the final
    # publish (token spend) failed, and it consumed nothing.
    assert s.harness.repo.find_current_chart(s.song_id, "hard") is not None
    assert s.harness.repo.songs[s.song_id].status == "ready"


def test_publish_consumes_exactly_one_token(scenario):
    s = scenario
    before = _free_balance(s)
    machine.process_job(s.harness.store, s.harness.context, s.job)
    assert s.harness.repo.publish_consume_count(s.song_id) == 1
    assert _free_balance(s) == before - 1


def test_purchased_token_used_when_no_free_balance(scenario_factory):
    s = scenario_factory(free_tokens=0, purchased_tokens=3)
    machine.process_job(s.harness.store, s.harness.context, s.job)
    acct = s.harness.repo.accounts[(s.user_id, "upload")]
    assert acct.free == 0
    assert acct.purchased == 2  # one purchased token spent
    assert s.harness.repo.songs[s.song_id].status == "published"
