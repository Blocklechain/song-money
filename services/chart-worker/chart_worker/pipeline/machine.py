"""The §18 state-machine runner.

:func:`process_job` drives a single claimed ``processing_jobs`` row forward
through its remaining happy-path states to ``published``, one step at a time,
recording every transition. It is idempotent and crash-safe: each step skips
work that already landed, so a re-claimed job resumes cleanly. :func:`run_cycle`
is one worker tick: recover stalled leases, claim a batch, process each.

Retry / failure policy (SPEC §18):

* A step may raise :class:`StepError` with ``retryable`` set. A *retryable*
  fault with attempts remaining **releases** the lease (the row is re-claimed
  and retried later); when attempts are exhausted it is terminally failed with
  ``retry_eligible=True`` (an operator/API may still retry it). A
  *non-retryable* fault fails immediately with ``retry_eligible=False``.
* Any unexpected exception is treated as a retryable ``internal_error``.
* On terminal failure the upload token is never consumed (SPEC §10) and partial
  derived assets are cleaned up.
"""

from __future__ import annotations

import dataclasses
from concurrent.futures import ThreadPoolExecutor, TimeoutError as FuturesTimeout

from ..schema import (
    JobFailureReason,
    ProcessingJob,
    ProcessingState,
    PROCESSING_STATE_ORDER,
    TERMINAL_PROCESSING_STATES,
)
from .context import PipelineContext
from .errors import StepError, StepTimeout
from .models import PipelineResult
from .ports import JobStore
from .steps import STEP_HANDLERS, _preview_key, _transcoded_key

__all__ = ["PipelineContext", "process_job", "run_cycle"]


def _run_with_timeout(fn, args, timeout_s: int) -> None:
    """Run a step with a wall-clock budget; raise :class:`StepTimeout` on expiry."""
    with ThreadPoolExecutor(max_workers=1) as pool:
        future = pool.submit(fn, *args)
        try:
            future.result(timeout=timeout_s)
        except FuturesTimeout as exc:
            raise StepTimeout(f"step exceeded {timeout_s}s budget") from exc


def _cleanup_partial_assets(ctx: PipelineContext, song_id: str) -> None:
    """Best-effort removal of derived objects after a terminal failure (SPEC §18)."""
    for key in (_transcoded_key(song_id), _preview_key(song_id)):
        try:
            if ctx.objects.exists(key):
                ctx.objects.delete(key)
                ctx.logger.info("cleanup_removed_asset", song_id=song_id, key=key)
        except Exception as exc:  # cleanup is best-effort; never mask the failure
            ctx.logger.warning("cleanup_failed", song_id=song_id, key=key, detail=str(exc))


def process_job(store: JobStore, ctx: PipelineContext, job: ProcessingJob) -> PipelineResult:
    """Process one claimed job to completion, failure, or a retry release."""
    current = store.get(job.job_id) or job

    # Idempotency: re-running a terminal job is a no-op (SPEC §18 recovery/§23).
    if current.state in TERMINAL_PROCESSING_STATES:
        succeeded = current.state is ProcessingState.PUBLISHED
        ctx.logger.bind(job_id=current.job_id, song_id=current.song_id).info(
            "job_already_terminal", state=current.state.value
        )
        store.release(current.job_id)
        return PipelineResult(
            job_id=current.job_id,
            song_id=current.song_id,
            final_state=current.state,
            succeeded=succeeded,
            failure_reason=current.failure_reason.value if current.failure_reason else None,
            message=current.error_message,
        )

    # The worker drives from upload_completed onward; a not-yet-uploaded job is
    # left for the API to confirm (no worker handler for upload_completed).
    if current.state is ProcessingState.UPLOAD_INITIATED:
        ctx.logger.bind(job_id=current.job_id, song_id=current.song_id).info(
            "job_awaiting_upload_completion"
        )
        store.release(current.job_id)
        return PipelineResult(
            job_id=current.job_id, song_id=current.song_id,
            final_state=current.state, succeeded=False,
            message="awaiting upload completion",
        )

    fresh = store.begin_attempt(current.job_id, ctx.worker_id)
    job_ctx = dataclasses.replace(
        ctx,
        logger=ctx.logger.bind(job_id=fresh.job_id, song_id=fresh.song_id, worker=ctx.worker_id),
        scratch={},
    )
    log = job_ctx.logger

    if fresh.attempts > fresh.max_attempts:
        store.fail(
            fresh.job_id, JobFailureReason.MAX_ATTEMPTS_EXCEEDED,
            message=f"attempts {fresh.attempts} exceeded max {fresh.max_attempts}",
            retry_eligible=False,
        )
        _cleanup_partial_assets(job_ctx, fresh.song_id)
        return PipelineResult(
            job_id=fresh.job_id, song_id=fresh.song_id, final_state=ProcessingState.FAILED,
            succeeded=False, failure_reason=JobFailureReason.MAX_ATTEMPTS_EXCEEDED.value,
            message="max attempts exceeded",
        )

    start_idx = PROCESSING_STATE_ORDER.index(fresh.state)
    targets = PROCESSING_STATE_ORDER[start_idx + 1:]
    log.info("job_processing", from_state=fresh.state.value, attempt=fresh.attempts)

    transitions: list[ProcessingState] = []
    for target in targets:
        handler = STEP_HANDLERS.get(target)
        if handler is None:  # defensive: no worker handler for this state
            store.fail(
                fresh.job_id, JobFailureReason.INTERNAL_ERROR,
                message=f"no handler for state {target.value}", retry_eligible=False,
            )
            return PipelineResult(
                job_id=fresh.job_id, song_id=fresh.song_id, final_state=ProcessingState.FAILED,
                succeeded=False, failure_reason=JobFailureReason.INTERNAL_ERROR.value,
                message=f"no handler for {target.value}",
            )
        try:
            _run_with_timeout(handler, (job_ctx, fresh), job_ctx.settings.step_timeout_seconds)
        except StepError as err:
            return _handle_step_failure(store, job_ctx, fresh, target, err, transitions)
        except Exception as exc:  # unexpected → retryable internal error
            err = StepError(JobFailureReason.INTERNAL_ERROR, str(exc), retryable=True)
            log.error("step_unexpected_error", state=target.value, exc_info=True, detail=str(exc))
            return _handle_step_failure(store, job_ctx, fresh, target, err, transitions)

        store.transition(fresh.job_id, target, detail=f"completed by {ctx.worker_id}")
        transitions.append(target)
        fresh = fresh.model_copy(update={"state": target})

    store.release(fresh.job_id)
    token_spent = bool(job_ctx.scratch.get(f"token_spent:{fresh.song_id}", False))
    log.info("job_published", transitions=[t.value for t in transitions], token_spent=token_spent)
    return PipelineResult(
        job_id=fresh.job_id, song_id=fresh.song_id, final_state=ProcessingState.PUBLISHED,
        succeeded=True, transitions=transitions, token_spent=token_spent,
    )


def _handle_step_failure(
    store: JobStore,
    ctx: PipelineContext,
    job: ProcessingJob,
    target: ProcessingState,
    err: StepError,
    transitions: list[ProcessingState],
) -> PipelineResult:
    log = ctx.logger
    attempts_remaining = job.attempts < job.max_attempts

    if err.retryable and attempts_remaining:
        # Transient: leave the state as-is and release for a later re-claim. The
        # upload token is untouched (publish never ran).
        log.warning(
            "step_failed_will_retry", state=target.value, reason=err.reason.value,
            attempt=job.attempts, max_attempts=job.max_attempts, detail=err.message,
        )
        store.release(job.job_id)
        return PipelineResult(
            job_id=job.job_id, song_id=job.song_id, final_state=job.state, succeeded=False,
            transitions=transitions, failure_reason=err.reason.value, message=err.message,
        )

    # Terminal failure (non-retryable, or retries exhausted).
    retry_eligible = err.retryable  # exhausted-but-transient may be retried by an operator
    store.fail(job.job_id, err.reason, message=err.message, retry_eligible=retry_eligible)
    _cleanup_partial_assets(ctx, job.song_id)
    log.error(
        "step_failed_terminal", state=target.value, reason=err.reason.value,
        retry_eligible=retry_eligible, attempt=job.attempts, detail=err.message,
    )
    return PipelineResult(
        job_id=job.job_id, song_id=job.song_id, final_state=ProcessingState.FAILED,
        succeeded=False, transitions=transitions, failure_reason=err.reason.value,
        message=err.message,
    )


def run_cycle(
    store: JobStore,
    ctx: PipelineContext,
    *,
    worker_id: str | None = None,
    batch_size: int = 1,
) -> list[PipelineResult]:
    """One worker tick: recover stalled leases, claim a batch, process each."""
    if worker_id is not None:
        ctx.worker_id = worker_id
    recovered = store.recover_stalled(
        visibility_timeout_seconds=ctx.settings.visibility_timeout_seconds
    )
    if recovered:
        ctx.logger.info("recovered_stalled_jobs", count=recovered)
    jobs = store.claim_next(ctx.worker_id, batch_size=batch_size)
    results: list[PipelineResult] = []
    for job in jobs:
        results.append(process_job(store, ctx, job))
    return results
