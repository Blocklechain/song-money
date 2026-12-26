import json, sys
from pathlib import Path
from chart_worker.analysis import analyze_audio
from chart_worker.generate import generate_all_charts, content_hash
from chart_worker.schema import Difficulty

OGG = sys.argv[1]
OUT = Path(sys.argv[2])
SONG_ID = "5f0b9c7a-1111-4a11-8a11-000000000001"
CHART_IDS = {
    Difficulty.EASY:   "5f0b9c7a-2222-4a22-8a22-0000000000e1",
    Difficulty.MEDIUM: "5f0b9c7a-2222-4a22-8a22-0000000000e2",
    Difficulty.HARD:   "5f0b9c7a-2222-4a22-8a22-0000000000e3",
}

an = analyze_audio(OGG)
print(f"analysis: duration_ms={an.duration_ms} offset_ms={an.offset_ms} "
      f"tempo={getattr(an,'tempo_bpm',None)} beats={len(getattr(an,'beat_times_ms',[]))} "
      f"onsets={len(getattr(an,'onset_times_ms',[]))}")
charts = generate_all_charts(an, song_id=SONG_ID, chart_ids=CHART_IDS, chart_version=1)
for diff, ch in charts.items():
    # verify content hash matches the canonical serializer
    recomputed = content_hash(ch.model_dump(mode="json", exclude_none=True))
    d = ch.model_dump(mode="json", exclude_none=True)
    assert d["content_hash"] == recomputed, (diff, d["content_hash"], recomputed)
    assert d["note_count"] == len(d["notes"])
    p = OUT / f"fixture_{diff.value}.json"
    p.write_text(json.dumps(d, indent=2, sort_keys=False) + "\n")
    lanes_used = sorted(set(n["lane"] for n in d["notes"]))
    print(f"{diff.value:6s} notes={d['note_count']:4d} offset={d['offset_ms']} "
          f"dur={d['audio_duration_ms']} max_score={d['max_score']} lanes={lanes_used} "
          f"last_t={d['notes'][-1]['t_ms'] if d['notes'] else 'NA'} -> {p.name}")
