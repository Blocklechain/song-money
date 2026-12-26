"""Pipeline error types and their mapping to ``JobFailureReason`` (SPEC §18).

A step signals failure by raising :class:`StepError` (or :class:`StepTimeout`).
Each carries a stable :class:`~chart_worker.schema.JobFailureReason` and whether
the condition is *retryable* (transient — worth another attempt) or permanent
(deterministic — a retry cannot help, e.g. a corrupt file or a quality
violation). The state machine turns that into a ``processing_jobs`` disposition
without ever consuming the upload token (SPEC §10).
"""

from __future__ import annotations

from ..schema import JobFailureReason


class PipelineError(Exception):
    """Base class for pipeline-raised errors."""


class StepError(PipelineError):
    """A step failed for a known reason.

    :param reason: the stable failure reason recorded on the job.
    :param message: a human-readable, non-sensitive explanation.
    :param retryable: ``True`` for transient faults (network, I/O, a flaky
        subprocess) worth another attempt; ``False`` for deterministic faults
        (unsupported/corrupt input, quality violations) where retrying is
        pointless.
    """

    def __init__(self, reason: JobFailureReason, message: str, *, retryable: bool) -> None:
        super().__init__(message)
        self.reason = reason
        self.message = message
        self.retryable = retryable


class StepTimeout(StepError):
    """A step exceeded its wall-clock budget (always retryable)."""

    def __init__(self, message: str) -> None:
        super().__init__(JobFailureReason.WORKER_TIMEOUT, message, retryable=True)


class InsufficientTokensError(StepError):
    """The artist has no upload token available to spend at publish time.

    Deterministic until the artist acquires a token, so not auto-retryable; the
    token is, by construction, never consumed on this path (SPEC §10).
    """

    def __init__(self, message: str = "no upload token available to spend") -> None:
        super().__init__(JobFailureReason.INTERNAL_ERROR, message, retryable=False)
