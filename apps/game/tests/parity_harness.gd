# parity_harness.gd — CROSS-LANGUAGE SCORE-PARITY harness, Godot side (SPEC §16, §23).
#
# Drives the REAL gameplay judgment + scoring engine (Judge + ScoreKeeper) over a
# recorded input-event stream and prints the resulting score/accuracy/grade/combo/
# judgment-counts as JSON, so an external orchestrator can assert it is identical
# to the server recompute (services/api/src/modules/scores/recompute.ts) for the
# SAME stream. This is the client half of the "valid scores appear consistently"
# guarantee (SPEC §21 Phase-4 acceptance): the Godot engine and the TypeScript
# server independently reduce one tap log to the exact same ranked number.
#
# It does NOT reimplement scoring — it replays the taps through the same
# Judge.judge_hit / Judge.process_time path gameplay uses, folding each emitted
# judgment into ScoreKeeper in the order the live engine resolves it (a hit at its
# tap time, a miss at note.t_ms + miss_ms), which mirrors the server's
# resolution-time ordering (docs/LEADERBOARDS.md §3.2).
#
# Run it (absolute fixture path so it can live under tests/):
#   godot --headless --path apps/game --script res://tests/parity_harness.gd -- \
#       --case=/abs/path/to/tests/fixtures/phase4/parity_cases.json [--name=<case>]
#
# Prints one line per case:  PARITY <case_name> <json>
# plus a final  PARITY_DONE <n>  . Exit code 0 on success, 1 on any load error.
extends SceneTree

const ScoreParityReplay := preload("res://tests/score_parity_replay.gd")

func _initialize() -> void:
	quit(_run())

func _run() -> int:
	var case_path := ""
	var only_name := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--case="):
			case_path = arg.substr("--case=".length())
		elif arg.begins_with("--name="):
			only_name = arg.substr("--name=".length())

	if case_path.is_empty():
		printerr("parity_harness: --case=<path> is required")
		return 1

	if not FileAccess.file_exists(case_path):
		printerr("parity_harness: case file not found: %s" % case_path)
		return 1
	var text := FileAccess.get_file_as_string(case_path)
	if text.is_empty():
		printerr("parity_harness: could not read case file: %s" % case_path)
		return 1

	var json := JSON.new()
	if json.parse(text) != OK:
		printerr("parity_harness: invalid JSON (line %d): %s" % [json.get_error_line(), json.get_error_message()])
		return 1
	var root = json.data
	if typeof(root) != TYPE_DICTIONARY or not root.has("chart") or not root.has("cases"):
		printerr("parity_harness: expected { chart, cases }")
		return 1

	var chart_res := ChartLoader.from_dict(root["chart"])
	if not chart_res["ok"]:
		printerr("parity_harness: chart invalid: %s" % chart_res["error"])
		return 1
	var chart: Chart = chart_res["chart"]

	var ran := 0
	for case in root["cases"]:
		var name := String(case.get("name", "case%d" % ran))
		if not only_name.is_empty() and name != only_name:
			continue
		var result := ScoreParityReplay.score_stream(chart, case.get("input_events", []))
		print("PARITY %s %s" % [name, JSON.stringify(result)])
		ran += 1

	print("PARITY_DONE %d" % ran)
	return 0
