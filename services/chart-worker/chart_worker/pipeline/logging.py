"""Structured (JSON-line) logging for the pipeline (SPEC §18).

Every step logs a single machine-parseable line carrying the job/song/state
context so a job's life is traceable in aggregation. Stdlib ``logging`` is used
so a host can re-configure handlers; this module only adds a JSON formatter and
a small context-binding helper.
"""

from __future__ import annotations

import json
import logging
import sys
import time
from typing import Any

_CONFIGURED = False

_RESERVED = frozenset(
    {
        "name", "msg", "args", "levelname", "levelno", "pathname", "filename",
        "module", "exc_info", "exc_text", "stack_info", "lineno", "funcName",
        "created", "msecs", "relativeCreated", "thread", "threadName",
        "processName", "process", "taskName", "message", "asctime",
    }
)


class _JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(record.created))
            + f".{int(record.msecs):03d}Z",
            "level": record.levelname.lower(),
            "logger": record.name,
            "event": record.getMessage(),
        }
        for key, value in record.__dict__.items():
            if key not in _RESERVED and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["exc"] = self.formatException(record.exc_info)
        return json.dumps(payload, default=str, ensure_ascii=False)


def configure(level: str = "info") -> None:
    """Install the JSON formatter on the root ``chart_worker`` logger once."""
    global _CONFIGURED
    if _CONFIGURED:
        return
    handler = logging.StreamHandler(stream=sys.stdout)
    handler.setFormatter(_JsonFormatter())
    root = logging.getLogger("chart_worker")
    root.handlers[:] = [handler]
    root.setLevel(getattr(logging, level.upper(), logging.INFO))
    root.propagate = False
    _CONFIGURED = True


class StructuredLogger:
    """A logging.Logger wrapper that carries bound context on every line."""

    def __init__(self, logger: logging.Logger, context: dict[str, Any] | None = None) -> None:
        self._logger = logger
        self._context = dict(context or {})

    def bind(self, **context: Any) -> "StructuredLogger":
        merged = {**self._context, **context}
        return StructuredLogger(self._logger, merged)

    def _log(self, level: int, event: str, exc_info: bool, fields: dict[str, Any]) -> None:
        extra = {**self._context, **fields}
        # Avoid clobbering LogRecord reserved names.
        safe = {k: v for k, v in extra.items() if k not in _RESERVED}
        self._logger.log(level, event, extra=safe, exc_info=exc_info)

    def debug(self, event: str, **fields: Any) -> None:
        self._log(logging.DEBUG, event, False, fields)

    def info(self, event: str, **fields: Any) -> None:
        self._log(logging.INFO, event, False, fields)

    def warning(self, event: str, **fields: Any) -> None:
        self._log(logging.WARNING, event, False, fields)

    def error(self, event: str, *, exc_info: bool = False, **fields: Any) -> None:
        self._log(logging.ERROR, event, exc_info, fields)


def get_logger(name: str = "chart_worker.pipeline", **context: Any) -> StructuredLogger:
    configure()
    return StructuredLogger(logging.getLogger(name), context)
