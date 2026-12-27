"""song.money music factory — local AI music generation + catalog ingestion.

Generates instrumental "Song.money Originals", analyzes them, charts them with the
game's ONE existing deterministic engine, QCs/encodes/uploads them, and assigns
them to the 1,000 progression boards. The whole pipeline runs offline via the
deterministic fallback backend; the real ACE-Step model is an optional plug-in.
"""

__version__ = "0.1.0"

# Pipeline algorithm identity for the catalog's generated-side provenance. The
# CHART algorithm version comes from the chart engine (songmoney-chart-worker).
FACTORY_VERSION = __version__
DEFAULT_DISPLAY_ARTIST = "Song.money Originals"
