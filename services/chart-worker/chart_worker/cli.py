"""Chart-worker CLI entrypoint — the real run loop (SPEC §18).

Wires the pipeline against production adapters and polls the Postgres
``processing_jobs`` queue: for each worker tick it recovers stalled leases,
claims a batch with ``FOR UPDATE SKIP LOCKED``, and drives each claimed job
through the §18 state machine to ``published`` (or a recorded failure).

Config is env-only (SPEC §24): ``PipelineSettings.from_env()`` +
``build_object_store(settings)`` (local-fs dev adapter when R2 is absent) +
``PostgresPipelineRepository`` + ``PostgresJobStore``.
"""

from __future__ import annotations

import argparse
import os
import socket
import sys
import time

from . import ALGORITHM_VERSION, __version__
from .jobs import PostgresJobStore
from .pipeline.context import PipelineContext
from .pipeline.logging import configure as configure_logging, get_logger
from .pipeline.machine import run_cycle
from .pipeline.repository import PostgresPipelineRepository
from .pipeline.settings import PipelineSettings
from .pipeline.storage import build_object_store


def _default_worker_id() -> str:
    return f"{socket.gethostname()}:{os.getpid()}"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="chart-worker",
        description="song.money Rhythm audio analysis + chart generation worker",
    )
    parser.add_argument("--version", action="version", version=f"chart-worker {__version__}")
    parser.add_argument(
        "--worker-id",
        default=_default_worker_id(),
        help="stable identity recorded in processing_jobs.locked_by",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="process a single poll cycle and exit (useful for tests/CI)",
    )
    return parser


def _int_env(key: str, default: int) -> int:
    raw = os.environ.get(key, "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if value > 0 else default


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)

    database_url = os.environ.get("DATABASE_URL", "").strip()
    if not database_url:
        print("DATABASE_URL is required (see .env.example)", file=sys.stderr)
        return 2

    settings = PipelineSettings.from_env()
    configure_logging(os.environ.get("LOG_LEVEL", "info"))
    log = get_logger("chart_worker.cli", worker=args.worker_id)

    objects = build_object_store(settings)
    repo = PostgresPipelineRepository(database_url)
    store = PostgresJobStore(
        database_url, visibility_timeout_seconds=settings.visibility_timeout_seconds
    )
    ctx = PipelineContext(
        repo=repo, objects=objects, settings=settings, logger=log, worker_id=args.worker_id
    )

    batch_size = _int_env("JOB_WORKER_BATCH_SIZE", 1)
    poll_interval = _int_env("JOB_WORKER_POLL_INTERVAL_SECONDS", 5)

    log.info(
        "worker_start",
        version=__version__,
        algorithm_version=ALGORITHM_VERSION,
        once=args.once,
        poll_interval_seconds=poll_interval,
        batch_size=batch_size,
    )

    exit_code = 0
    try:
        if args.once:
            results = run_cycle(store, ctx, worker_id=args.worker_id, batch_size=batch_size)
            log.info("cycle_done", processed=len(results))
            return 0
        while True:
            results = run_cycle(store, ctx, worker_id=args.worker_id, batch_size=batch_size)
            if not results:
                time.sleep(poll_interval)
    except KeyboardInterrupt:  # pragma: no cover - interactive
        log.info("worker_stop", reason="interrupt")
    except Exception as exc:  # pragma: no cover - surfaced to the operator
        log.error("worker_fatal", detail=str(exc), exc_info=True)
        exit_code = 1
    finally:
        try:
            store.close()
        finally:
            repo.close()
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
