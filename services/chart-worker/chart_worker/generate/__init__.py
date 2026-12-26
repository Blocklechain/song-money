"""Quality-aware chart generation (SPEC §6, pipeline states 9–11).

A chart-generation *layer* that turns an :class:`AudioAnalysis` into
deterministic, validated Easy / Medium / Hard charts (not a raw onset→note
dump), plus the canonical serialization + ``content_hash`` and ``max_score``
helpers that back the chart format (CHART_FORMAT.md).
"""

from __future__ import annotations

from .canonical import canonical_json, content_hash
from .charts import (
    LANES,
    PROFILES,
    ChartGenerationError,
    DifficultyProfile,
    generate_all_charts,
    generate_chart,
)
from .scoring import MAX_SCORE_CEILING, compute_max_score

__all__ = [
    "generate_chart",
    "generate_all_charts",
    "ChartGenerationError",
    "DifficultyProfile",
    "PROFILES",
    "LANES",
    "canonical_json",
    "content_hash",
    "compute_max_score",
    "MAX_SCORE_CEILING",
]
