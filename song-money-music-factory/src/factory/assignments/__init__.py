"""Board assignment (spec Phase 11).

Assigns the generated catalog to boards: exactly `tracks_per_board` unique tracks
per board, no track reused across boards, a smooth difficulty curve driven by chart
COMPLEXITY (not BPM), and per-board genre variety. Deterministic given the config
seed. Artist/campaign/user tracks are never touched — only the generated catalog is
assigned here.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any


@dataclass(frozen=True)
class TrackRef:
    track_id: str
    genre: str
    complexity: float


@dataclass(frozen=True)
class BoardAssignment:
    board_index: int          # 1-based
    track_ids: tuple[str, ...]


class AssignmentError(ValueError):
    pass


def assign(tracks: list[TrackRef], *, board_count: int, tracks_per_board: int,
           variety_min: int = 5, seed: int = 0) -> list[BoardAssignment]:
    """Assign `tracks` to boards. Requires exactly board_count * tracks_per_board
    tracks. Boards are filled from lowest complexity (board 1) to highest
    (board N); within a small complexity neighborhood each board greedily maximizes
    distinct genres up to `variety_min`."""
    need = board_count * tracks_per_board
    if len(tracks) != need:
        raise AssignmentError(
            f"need exactly {need} tracks for {board_count} boards x {tracks_per_board}, "
            f"got {len(tracks)}"
        )
    if tracks_per_board < 1:
        raise AssignmentError("tracks_per_board must be >= 1")

    # Deterministic order: complexity asc, tie-broken by (seed-salted) track_id.
    salt = str(seed)
    pool = sorted(tracks, key=lambda t: (round(t.complexity, 6), _salted(t.track_id, salt)))

    boards: list[BoardAssignment] = []
    remaining = list(pool)
    window = tracks_per_board * 3  # neighborhood keeps difficulty smooth
    target_variety = min(variety_min, tracks_per_board)

    for b in range(board_count):
        win = remaining[:window] if len(remaining) > window else remaining
        chosen: list[TrackRef] = []
        genres: set[str] = set()
        # Pass 1: satisfy genre variety, scanning in complexity order.
        for t in win:
            if len(chosen) >= tracks_per_board:
                break
            if len(genres) < target_variety and t.genre in genres:
                continue
            chosen.append(t)
            genres.add(t.genre)
        # Pass 2: fill any remainder in order (variety couldn't be met from window).
        if len(chosen) < tracks_per_board:
            for t in win:
                if len(chosen) >= tracks_per_board:
                    break
                if t not in chosen:
                    chosen.append(t)
        chosen_ids = {t.track_id for t in chosen}
        remaining = [t for t in remaining if t.track_id not in chosen_ids]
        boards.append(BoardAssignment(board_index=b + 1,
                                      track_ids=tuple(t.track_id for t in chosen)))
    return boards


def _salted(track_id: str, salt: str) -> str:
    import hashlib
    return hashlib.sha256((salt + track_id).encode("utf-8")).hexdigest()


def validate(boards: list[BoardAssignment], *, board_count: int, tracks_per_board: int) -> None:
    """Assert the exactness guarantees the spec's tests require."""
    if len(boards) != board_count:
        raise AssignmentError(f"expected {board_count} boards, got {len(boards)}")
    seen: set[str] = set()
    for board in boards:
        if len(board.track_ids) != tracks_per_board:
            raise AssignmentError(
                f"board {board.board_index} has {len(board.track_ids)} tracks, "
                f"expected {tracks_per_board}")
        if len(set(board.track_ids)) != len(board.track_ids):
            raise AssignmentError(f"board {board.board_index} has a duplicate track")
        for tid in board.track_ids:
            if tid in seen:
                raise AssignmentError(f"track {tid} reused across boards")
            seen.add(tid)


__all__ = ["TrackRef", "BoardAssignment", "assign", "validate", "AssignmentError"]
