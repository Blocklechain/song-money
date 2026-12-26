"""song.money Rhythm chart-worker.

Audio analysis + deterministic automatic chart generation + the durable
processing-job pipeline (SPEC §6, §18). The analysis/generate/pipeline
submodules are implemented by the audio-processing build agent; this package
provides the shared foundation: config, the pydantic contract mirror, and the
job-store interface over the Postgres ``processing_jobs`` table.
"""

__version__ = "0.1.0"

# The generator algorithm identity. MUST match the value stamped into every
# chart's ``algorithm_version`` and stay in lockstep with packages/contracts
# and docs/CHART_FORMAT.md. Bump when the generation algorithm changes in any
# way that would alter output for the same audio (SPEC §6: determinism).
ALGORITHM_VERSION = "1.0.0"
