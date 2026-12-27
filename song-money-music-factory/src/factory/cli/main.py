"""songmoney-factory — the command spine for the local music factory.

Every command is real and offline-exercisable (the default backend is the
procedural fallback; ACE-Step is selected with FACTORY_BACKEND=acestep once the
local MLX server is up). Nothing here auto-generates the full 10k catalog, uploads
to a real bucket, or publishes without an explicit flag + human review — those
gates live in the pipeline/storage/database layers and are surfaced here.

    songmoney-factory plan     --genre house --count 20
    songmoney-factory generate --count 20
    songmoney-factory status
    songmoney-factory review   --list
    songmoney-factory review   --approve <track_id>
    songmoney-factory upload              # dry-run unless --no-dry-run + R2 env
    songmoney-factory assign-levels --out data/assignments.json
    songmoney-factory register            # Supabase; dry-run unless configured
    songmoney-factory benchmark --count 5
    songmoney-factory validate
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path
from typing import Any

from .. import FACTORY_VERSION
from ..config import (boards as boards_cfg, data_dir, emit_difficulties,
                      backend_name, genres as genres_cfg)


# --------------------------------------------------------------------------
# small helpers
# --------------------------------------------------------------------------
def _p(msg: str = "") -> None:
    print(msg, flush=True)


def _queue():
    from ..queue import Queue
    return Queue()


def _manifest(track_id: str) -> dict[str, Any] | None:
    from ..pipeline import track_dir
    f = track_dir(track_id) / "metadata.json"
    if not f.is_file():
        return None
    return json.loads(f.read_text(encoding="utf-8"))


# --------------------------------------------------------------------------
# commands
# --------------------------------------------------------------------------
def cmd_plan(args: argparse.Namespace) -> int:
    from ..generation.planner import plan_specs, plan_all
    q = _queue()
    try:
        if args.all:
            cap = args.count if args.count and args.count > 0 else None
            plan = plan_all(per_genre=cap, seed=args.seed)
            total = 0
            for genre, specs in plan.items():
                added = q.enqueue_many(specs)
                total += added
                _p(f"  {genre:<12} planned {len(specs):>4}  enqueued {added:>4}")
            _p(f"enqueued {total} new jobs across {len(plan)} genres")
        else:
            if not args.genre:
                _p("error: --genre is required (or use --all)")
                return 2
            specs = plan_specs(args.genre, args.count, seed=args.seed)
            added = q.enqueue_many(specs)
            _p(f"{args.genre}: planned {len(specs)}, enqueued {added} new (deduped {len(specs) - added})")
        return 0
    finally:
        q.close()


def cmd_generate(args: argparse.Namespace) -> int:
    from ..pipeline import Pipeline
    q = _queue()
    try:
        backend = backend_name()
        pending = q.counts().get("pending", 0)
        if pending == 0:
            _p("nothing pending — run `plan` first")
            return 0
        _p(f"generating up to {args.count} tracks  (backend={backend}, {pending} pending)")
        pipe = Pipeline(q)
        t0 = time.time()
        tally = pipe.run_generation(args.count, on_event=lambda kind, info: _p(f"  [{kind}] {info}"))
        dt = time.time() - t0
        _p(f"done in {dt:.1f}s  {tally}")
        return 0
    finally:
        q.close()


def cmd_status(args: argparse.Namespace) -> int:
    q = _queue()
    try:
        counts = q.counts()
        _p(f"factory {FACTORY_VERSION}   backend={backend_name()}   data={data_dir()}")
        _p(f"disk free: {q.free_disk_gb():.1f} GB   paused: {_is_paused()}")
        _p("queue:")
        for state, n in counts.items():
            if n:
                _p(f"  {state:<16} {n}")
        bg = q.counts_by_genre()
        if bg:
            _p("completed by genre:")
            for genre, n in sorted(bg.items(), key=lambda kv: -kv[1]):
                _p(f"  {genre:<12} {n}")
        return 0
    finally:
        q.close()


def _is_paused() -> bool:
    from ..pipeline import is_paused
    return is_paused()


def cmd_pause(args: argparse.Namespace) -> int:
    from ..pipeline import pause
    pause()
    _p("paused — the generation loop will stop at the next job boundary")
    return 0


def cmd_resume(args: argparse.Namespace) -> int:
    from ..pipeline import resume
    resume()
    _p("resumed")
    return 0


def cmd_retry_failed(args: argparse.Namespace) -> int:
    from ..queue import FAILED, PENDING
    q = _queue()
    try:
        failed = q.list_by_state(FAILED)
        for job in failed:
            q._conn.execute(
                "UPDATE jobs SET state=?, attempts=0, next_at=0, error=NULL, updated_at=? WHERE track_id=?",
                (PENDING, time.time(), job["track_id"]),
            )
        q._conn.commit()
        _p(f"reset {len(failed)} failed job(s) → pending")
        return 0
    finally:
        q.close()


def cmd_review(args: argparse.Namespace) -> int:
    from ..queue import AWAITING_REVIEW
    q = _queue()
    try:
        if args.approve:
            if q.get(args.approve) is None:
                _p(f"no such track: {args.approve}")
                return 2
            q.set_review(args.approve, True)
            _p(f"approved {args.approve} → uploading")
            return 0
        if args.reject:
            if q.get(args.reject) is None:
                _p(f"no such track: {args.reject}")
                return 2
            q.set_review(args.reject, False)
            _p(f"rejected {args.reject}")
            return 0
        # default: list what is awaiting review
        rows = q.list_by_state(AWAITING_REVIEW, limit=args.limit)
        _p(f"{len(rows)} track(s) awaiting review (showing up to {args.limit}):")
        for job in rows:
            man = _manifest(job["track_id"])
            spec = json.loads(job["spec_json"])
            cx = (man or {}).get("complexity", "?")
            bpm = (man or {}).get("features", {}).get("measured_bpm", "?")
            _p(f"  {job['track_id']}  {spec['genre']:<10} {spec['title'][:28]:<28} "
               f"cx={cx}  bpm={bpm}")
        return 0
    finally:
        q.close()


def cmd_analyze(args: argparse.Namespace) -> int:
    """Re-analyze + re-chart a track from its encoded audio (e.g. after an
    algorithm bump). Rewrites charts/*.json and metadata.json in place."""
    from ..analysis import analyze
    from ..charts import ALGORITHM_VERSION, charts_for, complexity_score
    from ..pipeline import track_dir

    if not args.track:
        _p("error: --track <track_id> is required")
        return 2
    tdir = track_dir(args.track)
    m4a = tdir / "audio.m4a"
    if not m4a.is_file():
        _p(f"no encoded audio for {args.track} ({m4a})")
        return 2
    analysis, feats = analyze(m4a)
    chart_map = charts_for(args.track, analysis)
    cdir = tdir / "charts"
    cdir.mkdir(exist_ok=True)
    for diff, chart in chart_map.items():
        (cdir / f"{diff}.json").write_text(json.dumps(chart), encoding="utf-8")
    man = _manifest(args.track) or {"track_id": args.track}
    man["algorithm_version"] = ALGORITHM_VERSION
    man["complexity"] = complexity_score(chart_map)
    man["features"] = feats
    (tdir / "metadata.json").write_text(json.dumps(man, indent=2), encoding="utf-8")
    counts = ", ".join(f"{d}={len(c['notes'])}" for d, c in chart_map.items())
    _p(f"re-charted {args.track}: {counts}  complexity={man['complexity']}")
    return 0


def cmd_upload(args: argparse.Namespace) -> int:
    """Upload approved tracks (state=uploading) to R2, then advance to registering.
    Dry-run by default and whenever R2 env is absent — nothing leaves the machine."""
    from ..queue import REGISTERING, UPLOADING
    from ..storage import r2_configured, missing_env, upload_track
    from ..pipeline import track_dir

    dry = not args.no_dry_run
    if not dry and not r2_configured():
        _p(f"refusing real upload — missing R2 env: {', '.join(missing_env())}")
        return 2
    q = _queue()
    try:
        rows = q.list_by_state(UPLOADING, limit=args.limit)
        if not rows:
            _p("no approved tracks waiting to upload")
            return 0
        _p(f"{'DRY-RUN: ' if dry else ''}uploading {len(rows)} track(s)"
           f"{'' if dry else ' to R2'}")
        for job in rows:
            man = _manifest(job["track_id"])
            if not man:
                _p(f"  skip {job['track_id']} — no manifest")
                continue
            keys = man["meta"]["object_keys"]
            res = upload_track(track_dir(job["track_id"]), keys, dry_run=dry)
            # Advance in both modes: dry-run verified the local assets exist and
            # computed the object plan; it just skipped the network. This keeps the
            # whole pipeline exercisable offline while the real path sends bytes.
            q.set_state(job["track_id"], REGISTERING)
            if dry:
                _p(f"  [plan] {job['track_id']} → {len(res['planned'])} objects (not sent)")
            else:
                _p(f"  [ok]   {job['track_id']} → {len(res['uploaded'])} objects")
        if dry:
            _p("dry-run complete — re-run with --no-dry-run (and R2 env) to publish")
        return 0
    finally:
        q.close()


def cmd_assign_levels(args: argparse.Namespace) -> int:
    """Assign completed tracks to boards (exact counts, no reuse, smooth difficulty,
    genre variety). Writes the assignment JSON; never touches artist/user tracks."""
    from ..assignments import TrackRef, assign, validate as validate_boards, AssignmentError
    from ..queue import COMPLETED

    cfg = boards_cfg()
    board_count = int(cfg["board_count"])
    per_board = int(cfg["tracks_per_board"])
    variety = int(cfg.get("balance", {}).get("genre_variety_min", 5))
    seed = int(cfg.get("seed", 0))

    q = _queue()
    try:
        completed = q.list_by_state(COMPLETED, limit=board_count * per_board * 2 + 10)
    finally:
        q.close()

    refs: list[TrackRef] = []
    for job in completed:
        man = _manifest(job["track_id"])
        cx = float((man or {}).get("complexity", 0.0))
        refs.append(TrackRef(track_id=job["track_id"], genre=job["genre"], complexity=cx))

    need = board_count * per_board
    _p(f"boards={board_count} x {per_board} = {need} slots; have {len(refs)} completed tracks")
    if len(refs) != need:
        _p(f"not enough completed tracks to assign ({len(refs)}/{need}) — generate + approve more first")
        return 1
    try:
        assigned = assign(refs, board_count=board_count, tracks_per_board=per_board,
                          variety_min=variety, seed=seed)
        validate_boards(assigned, board_count=board_count, tracks_per_board=per_board)
    except AssignmentError as exc:
        _p(f"assignment failed: {exc}")
        return 1
    out = Path(args.out) if args.out else (data_dir() / "assignments.json")
    out.write_text(json.dumps(
        [{"board": a.board_index, "track_ids": list(a.track_ids)} for a in assigned],
        indent=2), encoding="utf-8")
    _p(f"wrote {len(assigned)} board assignments → {out}")
    return 0


def cmd_register(args: argparse.Namespace) -> int:
    """Register completed+uploaded tracks into Supabase (idempotent, write-before).
    Dry-run unless --no-dry-run and Supabase env is present."""
    from ..database import register_completed, supabase_configured, missing_env
    dry = not args.no_dry_run
    if not dry and not supabase_configured():
        _p(f"refusing real register — missing Supabase env: {', '.join(missing_env())}")
        return 2
    q = _queue()
    try:
        res = register_completed(q, dry_run=dry)
        _p(f"{'DRY-RUN: ' if dry else ''}registered {res['registered']} track(s), "
           f"{res['skipped']} already present")
        return 0
    finally:
        q.close()


def cmd_benchmark(args: argparse.Namespace) -> int:
    """Measure the active backend on this hardware: per-track generation time, peak
    RSS, and real-time factor; extrapolate to the full catalog. Uses an isolated
    benchmark queue + sample genre so it never pollutes the real queue."""
    import resource
    from ..generation.planner import plan_specs
    from ..pipeline import Pipeline
    from ..queue import Queue

    genre = args.genre or next(iter(genres_cfg()))
    n = args.count
    bench_db = data_dir() / "benchmark.sqlite"
    if bench_db.exists():
        bench_db.unlink()
    q = Queue(bench_db)
    try:
        specs = plan_specs(genre, n, seed=12345)
        q.enqueue_many(specs)
        pipe = Pipeline(q)
        _p(f"benchmark: backend={backend_name()}  genre={genre}  tracks={n}")
        times: list[float] = []

        def on_event(kind: str, info: str) -> None:
            _p(f"  [{kind}] {info}")

        wall0 = time.time()
        # time each track individually by draining one at a time
        from ..queue import GENERATING
        processed = 0
        while processed < n:
            job = q.claim_next("pending", GENERATING)
            if job is None:
                break
            t0 = time.time()
            try:
                pipe.process_one_generation(q.get(job["track_id"]))
            except Exception as exc:  # pragma: no cover
                q.fail_or_retry(job["track_id"], str(exc))
                _p(f"  [error] {exc}")
            times.append(time.time() - t0)
            processed += 1
            _p(f"  track {processed}/{n}: {times[-1]:.1f}s")
        pipe.unload()
        wall = time.time() - wall0
        peak_rss_mb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024 ** 2)
        # ru_maxrss is bytes on macOS, KB on Linux
        if sys.platform != "darwin":
            peak_rss_mb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024
        avg = sum(times) / len(times) if times else 0.0
        dur_s = specs[0].duration_s if specs else 60
        rtf = (dur_s / avg) if avg else 0.0
        _p("")
        _p(f"  tracks processed : {processed}")
        _p(f"  avg per track    : {avg:.1f}s  (wall {wall:.1f}s)")
        _p(f"  peak RSS         : {peak_rss_mb:.0f} MB")
        _p(f"  real-time factor : {rtf:.2f}x  ({dur_s}s audio / {avg:.1f}s gen)")
        total = sum(int(g["target"]) for g in genres_cfg().values())
        if avg:
            hrs = total * avg / 3600.0
            _p(f"  → full catalog   : {total} tracks ≈ {hrs:.1f} h single-process "
               f"({hrs/24:.1f} days)")
        return 0
    finally:
        q.close()
        if bench_db.exists():
            bench_db.unlink()


def cmd_validate(args: argparse.Namespace) -> int:
    """Self-checks: config sanity, chart validity on a sample, publication-permission
    invariants. Exits non-zero if any hard check fails."""
    from ..queue import AWAITING_REVIEW, COMPLETED, UPLOADING
    ok = True

    # 1) config math
    gcfg = genres_cfg()
    total = sum(int(g["target"]) for g in gcfg.values())
    bcfg = boards_cfg()
    need = int(bcfg["board_count"]) * int(bcfg["tracks_per_board"])
    _p(f"genres: {len(gcfg)}  catalog target: {total}")
    _p(f"boards: {bcfg['board_count']} x {bcfg['tracks_per_board']} = {need} slots")
    if total < need:
        _p(f"  WARN: catalog target {total} < board demand {need}")
    for genre, g in gcfg.items():
        if len(g.get("subgenres", [])) < 1:
            _p(f"  FAIL: genre {genre} has no subgenres"); ok = False
        if len(g.get("bpm", [])) != 2:
            _p(f"  FAIL: genre {genre} bad bpm range"); ok = False

    # 2) chart validity on a sample of completed/awaiting tracks
    q = _queue()
    try:
        sample = (q.list_by_state(COMPLETED, limit=5)
                  or q.list_by_state(AWAITING_REVIEW, limit=5))
        emit = set(emit_difficulties())
        for job in sample:
            man = _manifest(job["track_id"])
            if not man:
                continue
            tdir = Path(man.get("meta", {}).get("audio_path", "")).parent
            cdir = tdir / "charts"
            for diff in emit:
                cf = cdir / f"{diff}.json"
                if not cf.is_file():
                    _p(f"  FAIL: {job['track_id']} missing {diff} chart"); ok = False
                    continue
                chart = json.loads(cf.read_text(encoding="utf-8"))
                notes = chart.get("notes", [])
                if not notes:
                    _p(f"  FAIL: {job['track_id']} {diff} chart empty"); ok = False
                for note in notes:
                    if not (0 <= int(note["lane"]) <= 3):
                        _p(f"  FAIL: {job['track_id']} {diff} lane out of range"); ok = False
                        break
                last = -1
                for note in notes:
                    if int(note["t_ms"]) < last:
                        _p(f"  FAIL: {job['track_id']} {diff} notes not sorted"); ok = False
                        break
                    last = int(note["t_ms"])
        if sample:
            _p(f"  checked charts for {len(sample)} track(s)")

        # 3) publication invariant: only approved tracks are in UPLOADING
        for job in q.list_by_state(UPLOADING, limit=10000):
            if job.get("review") != "approved":
                _p(f"  FAIL: {job['track_id']} in uploading without approval"); ok = False
    finally:
        q.close()

    _p("validate: PASS" if ok else "validate: FAIL")
    return 0 if ok else 1


def cmd_dashboard(args: argparse.Namespace) -> int:
    """Serve the local review dashboard (localhost only)."""
    from ..dashboard import serve
    serve(port=args.port)
    return 0


# --------------------------------------------------------------------------
# argparse wiring
# --------------------------------------------------------------------------
def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="songmoney-factory",
                                description="Local AI music factory for song.money")
    p.add_argument("--version", action="version", version=f"songmoney-factory {FACTORY_VERSION}")
    sub = p.add_subparsers(dest="command", required=True)

    sp = sub.add_parser("plan", help="plan + enqueue generation jobs")
    sp.add_argument("--genre")
    sp.add_argument("--count", type=int, default=20)
    sp.add_argument("--all", action="store_true", help="plan the whole catalog")
    sp.add_argument("--seed", type=int, default=0)
    sp.set_defaults(func=cmd_plan)

    sp = sub.add_parser("generate", help="generate up to N pending tracks")
    sp.add_argument("--count", type=int, default=10)
    sp.set_defaults(func=cmd_generate)

    sp = sub.add_parser("status", help="queue + disk + backend status")
    sp.set_defaults(func=cmd_status)

    sub.add_parser("pause", help="pause the generation loop").set_defaults(func=cmd_pause)
    sub.add_parser("resume", help="resume the generation loop").set_defaults(func=cmd_resume)
    sub.add_parser("retry-failed", help="reset failed jobs to pending").set_defaults(func=cmd_retry_failed)

    sp = sub.add_parser("review", help="list / approve / reject awaiting-review tracks")
    sp.add_argument("--list", action="store_true")
    sp.add_argument("--approve")
    sp.add_argument("--reject")
    sp.add_argument("--limit", type=int, default=50)
    sp.set_defaults(func=cmd_review)

    sp = sub.add_parser("analyze", help="re-analyze + re-chart a track from its audio")
    sp.add_argument("--track")
    sp.set_defaults(func=cmd_analyze)

    sp = sub.add_parser("upload", help="upload approved tracks to R2 (dry-run default)")
    sp.add_argument("--no-dry-run", action="store_true")
    sp.add_argument("--limit", type=int, default=10000)
    sp.set_defaults(func=cmd_upload)

    sp = sub.add_parser("assign-levels", help="assign completed tracks to boards")
    sp.add_argument("--out")
    sp.set_defaults(func=cmd_assign_levels)

    sp = sub.add_parser("register", help="register completed tracks into Supabase (dry-run default)")
    sp.add_argument("--no-dry-run", action="store_true")
    sp.set_defaults(func=cmd_register)

    sp = sub.add_parser("benchmark", help="measure the backend on this hardware")
    sp.add_argument("--count", type=int, default=5)
    sp.add_argument("--genre")
    sp.set_defaults(func=cmd_benchmark)

    sub.add_parser("validate", help="run self-checks").set_defaults(func=cmd_validate)

    sp = sub.add_parser("dashboard", help="serve the local review dashboard")
    sp.add_argument("--port", type=int, default=8777)
    sp.set_defaults(func=cmd_dashboard)
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return int(args.func(args) or 0)
    except KeyboardInterrupt:
        _p("\ninterrupted")
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
