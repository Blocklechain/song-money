"""Local review dashboard (spec Phase 12).

A zero-dependency localhost web app for the 20-track PILOT review gate: it lists
every track awaiting review, plays its audio, shows its charts + QC, and lets you
approve or reject. Binds 127.0.0.1 ONLY — never exposed, no auth needed, nothing
leaves the machine. Approve advances a track toward publication (still gated on
real R2/Supabase env); reject drops it.

    songmoney-factory dashboard            # http://127.0.0.1:8777
"""

from __future__ import annotations

import html
import json
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from ..config import data_dir, emit_difficulties

_TRACK_RE = re.compile(r"^[0-9a-fA-F-]{36}$")   # UUID only — no path traversal


def _manifest(track_id: str) -> dict[str, Any] | None:
    f = data_dir() / "generated" / track_id / "metadata.json"
    return json.loads(f.read_text(encoding="utf-8")) if f.is_file() else None


def _awaiting() -> list[dict[str, Any]]:
    from ..queue import AWAITING_REVIEW, Queue
    with Queue() as q:
        return q.list_by_state(AWAITING_REVIEW, limit=500)


def _set_review(track_id: str, approved: bool) -> None:
    from ..queue import Queue
    with Queue() as q:
        if q.get(track_id) is not None:
            q.set_review(track_id, approved)


def _safe_track_dir(track_id: str) -> Path | None:
    if not _TRACK_RE.match(track_id):
        return None
    d = (data_dir() / "generated" / track_id).resolve()
    root = (data_dir() / "generated").resolve()
    if root not in d.parents and d != root:
        return None
    return d


def _page() -> bytes:
    rows = _awaiting()
    cards = []
    for job in rows:
        tid = job["track_id"]
        man = _manifest(tid) or {}
        meta = man.get("meta", {})
        spec = meta.get("spec", {})
        feats = man.get("features", {})
        charts = ", ".join(
            f"{d}:{_chart_notes(tid, d)}" for d in emit_difficulties())
        qc = meta.get("qc", {})
        cards.append(f"""
        <div class="card" id="card-{html.escape(tid)}">
          <div class="meta">
            <h3>{html.escape(spec.get('title', '(untitled)'))}</h3>
            <div class="tags">
              <span>{html.escape(spec.get('genre', '?'))}</span>
              <span>{html.escape(spec.get('subgenre', ''))}</span>
              <span>{html.escape(str(feats.get('measured_bpm', '?')))} bpm</span>
              <span>key {html.escape(str(meta.get('measured_key', '?')))}</span>
              <span>cx {html.escape(str(man.get('complexity', '?')))}</span>
            </div>
            <div class="charts">charts — {html.escape(charts)}</div>
            <div class="qc">QC: {html.escape('ok' if qc.get('passed') else str(qc.get('flags', [])))}
              · {html.escape(meta.get('rights_note', ''))}</div>
            <div class="tid">{html.escape(tid)}</div>
          </div>
          <audio controls preload="none" src="/audio/{html.escape(tid)}"></audio>
          <div class="actions">
            <button class="ok"  onclick="decide('{html.escape(tid)}', true)">Approve</button>
            <button class="no"  onclick="decide('{html.escape(tid)}', false)">Reject</button>
          </div>
        </div>""")
    body = "\n".join(cards) if cards else "<p class='empty'>Nothing awaiting review.</p>"
    doc = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>song.money — factory review ({len(rows)})</title>
<style>
  :root {{ --bg:#14101f; --panel:#1f1830; --ink:#f3eefb; --mut:#b4a7d0; --ok:#3ddc97; --no:#ff6b6b; --acc:#8b5cf6; }}
  * {{ box-sizing:border-box; }}
  body {{ margin:0; background:linear-gradient(160deg,#14101f,#241a33); color:var(--ink);
         font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif; }}
  header {{ padding:22px 28px; border-bottom:1px solid #332a47; display:flex; justify-content:space-between; align-items:center; }}
  header h1 {{ margin:0; font-size:20px; letter-spacing:.3px; }}
  header .count {{ color:var(--mut); }}
  main {{ padding:24px 28px; display:grid; gap:16px; grid-template-columns:repeat(auto-fill,minmax(340px,1fr)); }}
  .card {{ background:var(--panel); border:1px solid #352b4d; border-radius:16px; padding:16px; }}
  .card h3 {{ margin:0 0 8px; font-size:16px; }}
  .tags {{ display:flex; flex-wrap:wrap; gap:6px; margin-bottom:8px; }}
  .tags span {{ background:#2c2240; color:var(--mut); padding:2px 8px; border-radius:999px; font-size:12px; }}
  .charts, .qc {{ color:var(--mut); font-size:12.5px; margin-bottom:6px; }}
  .tid {{ color:#6f6392; font-size:11px; font-family:ui-monospace,monospace; margin-bottom:10px; word-break:break-all; }}
  audio {{ width:100%; margin:6px 0 12px; }}
  .actions {{ display:flex; gap:10px; }}
  button {{ flex:1; border:0; border-radius:10px; padding:11px; font-weight:700; cursor:pointer; color:#15121f; }}
  button.ok {{ background:var(--ok); }}
  button.no {{ background:var(--no); }}
  .empty {{ color:var(--mut); padding:40px; }}
</style></head>
<body>
  <header><h1>song.money · factory review</h1><span class="count">{len(rows)} awaiting</span></header>
  <main id="grid">{body}</main>
<script>
async function decide(id, approve) {{
  const r = await fetch('/' + (approve ? 'approve' : 'reject') + '/' + id, {{method:'POST'}});
  if (r.ok) {{
    const card = document.getElementById('card-' + id);
    if (card) card.remove();
    const left = document.querySelectorAll('.card').length;
    document.querySelector('.count').textContent = left + ' awaiting';
    if (!left) document.getElementById('grid').innerHTML = "<p class='empty'>Nothing awaiting review.</p>";
  }} else {{ alert('failed'); }}
}}
</script>
</body></html>"""
    return doc.encode("utf-8")


def _chart_notes(track_id: str, diff: str) -> int:
    d = _safe_track_dir(track_id)
    if d is None:
        return 0
    cf = d / "charts" / f"{diff}.json"
    if not cf.is_file():
        return 0
    try:
        return len(json.loads(cf.read_text(encoding="utf-8")).get("notes", []))
    except Exception:
        return 0


class _Handler(BaseHTTPRequestHandler):
    def log_message(self, *a: object) -> None:  # quiet
        pass

    def _send(self, code: int, body: bytes, ctype: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path in ("/", "/index.html"):
            self._send(200, _page(), "text/html; charset=utf-8")
            return
        if self.path == "/api/tracks":
            self._send(200, json.dumps(_awaiting()).encode("utf-8"), "application/json")
            return
        m = re.match(r"^/audio/([0-9a-fA-F-]{36})$", self.path)
        if m:
            d = _safe_track_dir(m.group(1))
            if d is None:
                self._send(404, b"no", "text/plain"); return
            f = (d / "preview.m4a") if (d / "preview.m4a").is_file() else (d / "audio.m4a")
            if not f.is_file():
                self._send(404, b"no audio", "text/plain"); return
            self._send(200, f.read_bytes(), "audio/mp4")
            return
        self._send(404, b"not found", "text/plain")

    def do_POST(self) -> None:
        m = re.match(r"^/(approve|reject)/([0-9a-fA-F-]{36})$", self.path)
        if not m:
            self._send(404, b"no", "text/plain"); return
        _set_review(m.group(2), m.group(1) == "approve")
        self._send(200, b'{"ok":true}', "application/json")


def serve(port: int = 8777, host: str = "127.0.0.1") -> None:
    httpd = ThreadingHTTPServer((host, port), _Handler)
    print(f"review dashboard → http://{host}:{port}  (Ctrl-C to stop)", flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nstopped", flush=True)
    finally:
        httpd.server_close()


__all__ = ["serve"]
