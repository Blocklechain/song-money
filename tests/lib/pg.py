"""Minimal Postgres access for the test suite via the ``psql`` CLI.

Uses ``psql`` (always present wherever the migrations can be applied) instead of
a driver, so the integration tests have no pip dependency on psycopg and run on
a fresh checkout. For multi-statement SQL and GUC-gated scripts this is exactly
what the shell scripts use, so test behaviour matches ``scripts/*``.
"""

from __future__ import annotations

import subprocess
from dataclasses import dataclass


class PgError(RuntimeError):
    """A psql invocation failed (non-zero exit)."""


@dataclass(frozen=True)
class Pg:
    """A thin handle around a database URL."""

    url: str

    def _run(self, args: list[str], *, sql_stdin: str | None = None) -> str:
        cmd = ["psql", self.url, "-v", "ON_ERROR_STOP=1", "-X", "-q", *args]
        proc = subprocess.run(
            cmd,
            input=sql_stdin,
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise PgError(
                f"psql failed (exit {proc.returncode}) for {args!r}\n"
                f"--- stderr ---\n{proc.stderr.strip()}\n"
                f"--- stdout ---\n{proc.stdout.strip()}"
            )
        return proc.stdout

    def execute(self, sql: str) -> None:
        """Run SQL for its side effects (may contain multiple statements)."""
        self._run(["-c", sql])

    def execute_file(self, path: str, *, set_vars: dict[str, str] | None = None) -> str:
        """Run a .sql file, returning combined stdout (notices go to stderr)."""
        args: list[str] = []
        for key, value in (set_vars or {}).items():
            args += ["-c", f"set {key} = '{value}';"]
        args += ["-f", path]
        return self._run(args)

    def query(self, sql: str) -> list[list[str]]:
        """Return rows as lists of string columns (tab-separated, unaligned)."""
        out = self._run(["-At", "-F", "\t", "-c", sql])
        rows: list[list[str]] = []
        for line in out.splitlines():
            if line == "":
                continue
            rows.append(line.split("\t"))
        return rows

    def scalar(self, sql: str) -> str | None:
        """Return the first column of the first row, or None if no rows."""
        rows = self.query(sql)
        if not rows or not rows[0]:
            return None
        return rows[0][0]

    def scalar_int(self, sql: str) -> int:
        v = self.scalar(sql)
        return int(v) if v is not None and v != "" else 0

    def can_connect(self) -> bool:
        try:
            self._run(["-c", "select 1"])
            return True
        except PgError:
            return False
