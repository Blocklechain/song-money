#!/usr/bin/env python3
"""Auto-chart + stage songs for the song.money rhythm engine / asset origin.

For each source track it decodes the audio (ffmpeg), detects onsets (spectral
flux peak-pick, numpy), builds easy/medium/hard charts matching the engine's
CHART_FORMAT (4 lanes, tap notes, sorted, in-bounds, note_count == len), ranks
onsets by strength and fills gaps per difficulty for a real easy<<medium<<hard
spread, converts the audio to Ogg Vorbis, and writes the origin layout:

    <OUT_DIR>/songs/<song_id>/{easy,medium,hard}.json
    <OUT_DIR>/songs/<song_id>/audio.ogg

Re-runnable: a song whose 3 charts + audio.ogg already exist AND were charted by
this ALGO_VERSION is skipped; an older version is re-charted (audio reused).

Config via env:
    OUT_DIR   where songs/ is written           (default ./public)
    SRC_DIR   directory of source audio          (required for a run)
    SRC_GLOB  glob for source files              (default *.mp3)
    ID_PREFIX song_id prefix                     (default "")  e.g. "emblade_"
    LIMIT     cap number of songs                (default 0 = all)

Requires: ffmpeg (native `vorbis` encoder — this script does not need libvorbis),
numpy. Example:
    OUT_DIR=./public SRC_DIR=/music/emblade ID_PREFIX=emblade_ python3 auto_chart.py
"""
import subprocess, numpy as np, json, os, sys, glob, hashlib

SR = 22050
HOP = 256
WIN = 1024
OUT_DIR = os.environ.get("OUT_DIR", os.path.join(os.getcwd(), "public"))
SRC_DIR = os.environ.get("SRC_DIR", "")
SRC_GLOB = os.environ.get("SRC_GLOB", "*.mp3")
ID_PREFIX = os.environ.get("ID_PREFIX", "")
LIMIT = int(os.environ.get("LIMIT", "0"))
SONGS = os.path.join(OUT_DIR, "songs")

ALGO_VERSION = "auto-1.1.0"
# Per-difficulty: keep onsets at/above a strength percentile (sparse easy keeps
# the strong hits; hard keeps nearly all), enforce a min gap, fill long gaps.
DIFF = {
	"easy":   {"pct": 62.0, "gap": 0.40, "fill": 0.0},
	"medium": {"pct": 33.0, "gap": 0.26, "fill": 0.70},
	"hard":   {"pct": 8.0,  "gap": 0.145, "fill": 0.42},
}

def decode_pcm(path):
	p = subprocess.run(["ffmpeg", "-v", "quiet", "-i", path, "-ac", "1",
	                    "-ar", str(SR), "-f", "f32le", "-"], stdout=subprocess.PIPE)
	return np.frombuffer(p.stdout, dtype=np.float32)

def onset_events(x):
	n = 1 + (len(x) - WIN) // HOP
	if n < 8:
		return np.array([]), np.array([])
	idx = np.arange(WIN)[None, :] + HOP * np.arange(n)[:, None]
	frames = x[idx] * np.hanning(WIN)
	mag = np.abs(np.fft.rfft(frames, axis=1))
	flux = np.maximum(0.0, mag[1:] - mag[:-1]).sum(axis=1)
	flux = np.concatenate([[0.0], flux])
	flux = flux / (flux.max() + 1e-9)
	w = 16
	thr = np.convolve(flux, np.ones(w) / w, mode="same") * 1.4 + 0.05
	times, strengths = [], []
	for i in range(1, len(flux) - 1):
		if flux[i] > thr[i] and flux[i] >= flux[i - 1] and flux[i] > flux[i + 1]:
			times.append(i * HOP / SR)
			strengths.append(float(flux[i]))
	return np.array(times), np.array(strengths)

def grid(dur_s, gap):
	return list(np.arange(gap, max(gap, dur_s), gap))

def pick_times(times, strengths, dur_s, pct, gap, fill):
	if times.size:
		cut = np.percentile(strengths, pct) if strengths.size else 0.0
		kept = [float(t) for t, s in zip(times, strengths) if s >= cut]
	else:
		kept = []
	thinned, last = [], -999.0
	for t in kept:
		if t - last >= gap:
			thinned.append(t); last = t
	if len(thinned) < 8:
		thinned = grid(dur_s, gap)
	if fill > 0.0 and len(thinned) >= 2:
		filled = []
		for i in range(len(thinned) - 1):
			a, b = thinned[i], thinned[i + 1]
			filled.append(a)
			span = b - a
			if span > fill:
				k = int(span // gap)
				for j in range(1, k):
					filled.append(a + span * j / k)
		filled.append(thinned[-1])
		thinned = sorted(filled)
	return thinned

def build_chart(song_id, diff, times, dur_ms):
	notes, lane, seen = [], 0, set()
	for k, t in enumerate(times):
		t_ms = int(round(t * 1000.0))
		if t_ms <= 0 or t_ms > dur_ms:
			continue
		lane = (lane + 1 + (k % 3)) % 4
		key = (t_ms, lane)
		if key in seen:
			lane = (lane + 1) % 4
			key = (t_ms, lane)
			if key in seen:
				continue
		seen.add(key)
		notes.append({"t_ms": t_ms, "lane": lane, "kind": "tap"})
	notes.sort(key=lambda d: d["t_ms"])
	cid = hashlib.sha1(("%s:%s" % (song_id, diff)).encode()).hexdigest()
	return {
		"chart_id": cid, "song_id": song_id, "difficulty": diff,
		"algorithm_version": ALGO_VERSION, "chart_version": 1,
		"audio_duration_ms": dur_ms, "offset_ms": 0, "lanes": 4,
		"notes": notes, "max_score": 1000000, "note_count": len(notes),
	}

def is_staged(song_id):
	d = os.path.join(SONGS, song_id)
	files = ["easy.json", "medium.json", "hard.json", "audio.ogg"]
	if not all(os.path.exists(os.path.join(d, f)) for f in files):
		return False
	try:
		return json.load(open(os.path.join(d, "easy.json"))).get("algorithm_version", "") == ALGO_VERSION
	except Exception:
		return False

def stage(song_id, audio_path):
	if is_staged(song_id):
		return "skip"
	x = decode_pcm(audio_path)
	if x.size < SR:
		return "fail"
	dur_s = len(x) / SR
	dur_ms = int(dur_s * 1000)
	times, strengths = onset_events(x)
	out_dir = os.path.join(SONGS, song_id)
	os.makedirs(out_dir, exist_ok=True)
	for diff, cfg in DIFF.items():
		picked = pick_times(times, strengths, dur_s, cfg["pct"], cfg["gap"], cfg["fill"])
		json.dump(build_chart(song_id, diff, picked, dur_ms), open(os.path.join(out_dir, "%s.json" % diff), "w"))
	ogg = os.path.join(out_dir, "audio.ogg")
	if not os.path.exists(ogg):
		# This ffmpeg may lack libvorbis; the native (experimental) vorbis encoder works.
		subprocess.run(["ffmpeg", "-v", "quiet", "-y", "-i", audio_path, "-ac", "2",
		                "-ar", "44100", "-c:a", "vorbis", "-strict", "-2", "-q:a", "5", ogg], check=False)
	return "ok" if os.path.exists(ogg) else "fail"

def sources():
	out = []
	for p in sorted(glob.glob(os.path.join(SRC_DIR, SRC_GLOB))):
		base = os.path.splitext(os.path.basename(p))[0]
		out.append(("%s%s" % (ID_PREFIX, base), p))
	return out

if __name__ == "__main__":
	if not SRC_DIR:
		print("SRC_DIR env is required (directory of source audio)", file=sys.stderr)
		sys.exit(2)
	os.makedirs(SONGS, exist_ok=True)
	src = sources()
	if LIMIT:
		src = src[:LIMIT]
	ok = skip = fail = 0
	for i, (sid, path) in enumerate(src):
		try:
			r = stage(sid, path)
		except Exception as e:
			r = "fail"; print("ERR %s: %s" % (sid, str(e)[:100]), flush=True)
		ok += r == "ok"; skip += r == "skip"; fail += r == "fail"
		if (i + 1) % 20 == 0 or r == "ok":
			print("[%d/%d] %s -> %s (ok=%d skip=%d fail=%d)" % (i + 1, len(src), sid, r, ok, skip, fail), flush=True)
	print("CHART_DONE ok=%d skip=%d fail=%d total=%d" % (ok, skip, fail, len(src)), flush=True)
