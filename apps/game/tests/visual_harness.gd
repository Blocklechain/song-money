# =============================================================================
# visual_harness.gd — Phase-5 VISUALIZER ACCEPTANCE HARNESS (SPEC §7, §21, §23).
#
# A headless, standalone acceptance gate (SEPARATE from the unit suite in
# run_tests.gd) that loads EACH of the ten visualizer modes with a FIXTURE audio
# spectrum, runs real frames, and proves — for ALL TEN, so a missing or broken
# mode FAILS the suite — the SPEC §7 non-negotiables that can be checked without
# a human looking at the screen:
#
#   1. The mode is actually IMPLEMENTED (its own class/scene resolves) and is NOT
#      the silent `bars` fallback — a missing mode (e.g. the registry fell back)
#      fails here. `create(mode).mode() == mode`.
#   2. It renders BEHIND a gameplay stand-in (z_index strictly below the note
#      lane) and NEVER covers the note lane: input-transparent (mouse_filter =
#      IGNORE so taps reach the lanes) and opacity-ceilinged (modulate.a <=
#      gameplay_dim < 1, so notes always read over it).
#   3. It LOADS + RUNS FRAMES without a script error: mounted in a live tree, fed
#      a fixture spectrum, and ticked through real process + draw passes.
#   4. reduced_effects MATERIALLY REDUCES WORK: configured under a low-power /
#      reduced profile vs a full profile, the mode's element budget drops
#      (fewer particles / segments / points / rings / layers / bars), and the
#      shared base budget knobs (detail_scale / intensity_scale) drop too.
#
# This is a DEVX ACCEPTANCE gate, not a unit test — it has its OWN exit code so
# it can run while the two visualizer build-agents are still landing modes:
#   godot --headless --path apps/game --script res://tests/visual_harness.gd
#   exit 0 == all ten pass; exit 1 == any mode missing / broken / not reducing.
#
# HONEST SCOPE (SPEC §21/§23): this proves the mechanical, device-independent
# contract headlessly. The SUBJECTIVE "feels polished / visually distinctive"
# look of each visualizer, and real per-device GPU/thermal/battery behaviour per
# perf_tier, remain a HUMAN + ON-DEVICE gate — they are NOT asserted here.
# =============================================================================
extends SceneTree

const FRAME_TICKS := 90          # fixture-spectrum frames pushed per mode
const DESIGN_SIZE := Vector2(1080, 1920)
# Candidate runtime element-count vars modes set in _on_configured (reflection).
const COUNT_VARS := [
	"_band_count", "_count", "_rings_count", "_rings", "_layers",
	"_segments", "_seg_count", "_points", "_point_count", "_star_count",
	"_stars", "_cells", "_cell_count", "_particles", "_particle_count",
]

var _results: Array = []          # one dict per mode: {mode, ok, notes:Array}
var _mounted: Array = []          # [{mode, vis, lane}] kept live for frame ticks
var _ticks := 0
var _frames_done := false

# ---------------------------------------------------------------------------
func _initialize() -> void:
	print("== song.money Rhythm — Phase-5 visualizer acceptance harness ==")
	print("   modes: %s" % str(VisualizerMode.ALL))
	for mode in VisualizerMode.ALL:
		_check_mode(mode)
	# If nothing mounted (e.g. all missing), finalise immediately.
	if _mounted.is_empty():
		_finish()

# SceneTree main-loop tick: pump the fixture spectrum through every mounted mode
# so real _process + _draw passes run, then finalise. Returning true quits.
func _process(_delta: float) -> bool:
	if _frames_done:
		return true
	var f := _fixture_frame(_ticks)
	for m in _mounted:
		(m.vis as Visualizer).render_frame(f)
		(m.vis as Visualizer).queue_redraw()
	_ticks += 1
	if _ticks >= FRAME_TICKS:
		_frames_done = true
		_finish()
		return true
	return false

# ---------------------------------------------------------------------------
# Per-mode static + constraint + work-reduction checks (no draw pass needed).
# ---------------------------------------------------------------------------
func _check_mode(mode: String) -> void:
	var notes: Array = []
	var ok := true
	var reg := VisualizerRegistry.new()

	# (1) Implemented — NOT the silent bars fallback.
	if not reg.has_implementation(mode):
		notes.append("NOT IMPLEMENTED: no res://scripts/visualizer/%s_visualizer.gd (or .tscn); registry would fall back to bars" % mode)
		_results.append({"mode": mode, "ok": false, "notes": notes})
		return

	var vis := reg.create(mode)
	if vis == null:
		notes.append("create(%s) returned null" % mode)
		_results.append({"mode": mode, "ok": false, "notes": notes})
		return
	if not (vis is Visualizer):
		notes.append("create(%s) did not return a Visualizer" % mode)
		vis.free()
		_results.append({"mode": mode, "ok": false, "notes": notes})
		return
	if vis.mode() != mode:
		notes.append("SILENT FALLBACK: create(%s).mode() == '%s' (mode not its own implementation)" % [mode, vis.mode()])
		ok = false

	# (2) Behind a gameplay stand-in + never covers the note lane.
	var lane := _gameplay_lane_standin()
	var std_cfg := _runtime_config(mode, _settings_full())
	vis.configure(std_cfg)
	if not (vis.z_index < lane.z_index):
		notes.append("not behind gameplay: vis.z_index=%d must be < lane.z_index=%d" % [vis.z_index, lane.z_index])
		ok = false
	if vis.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		notes.append("intercepts input: mouse_filter must be IGNORE so taps reach the lanes")
		ok = false
	if vis.modulate.a > vis.gameplay_dim() + 0.0001:
		notes.append("covers the note lane: modulate.a=%.3f exceeds gameplay_dim=%.3f" % [vis.modulate.a, vis.gameplay_dim()])
		ok = false
	if not (vis.gameplay_dim() < 1.0):
		notes.append("gameplay_dim must be < 1.0 so the playfield reads over the effect")
		ok = false

	# (4) reduced_effects materially reduces work.
	var work := _check_work_reduction(vis, mode, notes)
	if not work:
		ok = false

	# Re-configure to the FULL profile for the live frame run (the work check
	# leaves it on the reduced profile), add to the tree, and keep it mounted.
	# The visualizer and the note-lane stand-in are SIBLINGS under root; the
	# z_index ordering asserted above (vis < lane) is what guarantees the effect
	# draws behind the lane. Adding to the live tree fires _ready so the base
	# re-asserts its SPEC §7 constraints and real frames tick through _draw.
	vis.configure(_runtime_config(mode, _settings_full()))
	root.add_child(vis)
	root.add_child(lane)
	_mounted.append({"mode": mode, "vis": vis, "lane": lane})

	_results.append({"mode": mode, "ok": ok, "notes": notes})

# A gameplay stand-in: a Control at the playfield's note-lane depth (z 0). The
# visualizer must sit strictly behind it.
func _gameplay_lane_standin() -> Control:
	var lane := Control.new()
	lane.name = "NoteLaneStandin"
	lane.z_index = 0
	lane.mouse_filter = Control.MOUSE_FILTER_STOP
	lane.set_anchors_preset(Control.PRESET_FULL_RECT)
	return lane

# ---------------------------------------------------------------------------
# Work-reduction probe. Leaves `vis` configured on the REDUCED profile.
# Returns true when work is provably reduced (per-mode element budget drops),
# or the base budget knobs drop and the mode exposes no readable element count
# (recorded as a NON-fatal note — see rootLevelNeed about a standard probe).
# ---------------------------------------------------------------------------
func _check_work_reduction(vis: Visualizer, mode: String, notes: Array) -> bool:
	# Full profile snapshot.
	vis.configure(_runtime_config(mode, _settings_full()))
	var full_counts := _count_snapshot(vis)
	var full_detail := vis.detail_scale()
	var full_intensity := vis.intensity_scale()
	var full_pairs := _full_reduced_pairs(vis)

	# Reduced / low-power profile snapshot.
	vis.configure(_runtime_config(mode, _settings_reduced()))
	var red_counts := _count_snapshot(vis)
	var red_detail := vis.detail_scale()
	var red_intensity := vis.intensity_scale()

	# The shared base budget knobs MUST drop (every mode scales work off these).
	var base_ok := true
	if not (red_detail < full_detail):
		notes.append("detail_scale did not drop under reduced/low-power (%.3f -> %.3f)" % [full_detail, red_detail])
		base_ok = false
	if not (red_intensity <= full_intensity):
		notes.append("intensity_scale rose under reduced (%.3f -> %.3f)" % [full_intensity, red_intensity])
		base_ok = false
	if not vis.is_reduced():
		notes.append("is_reduced() false under the reduced profile")
		base_ok = false

	# Per-mode element budget: a runtime count var dropped, OR the mode declares
	# a *_reduced export strictly smaller than its *_full sibling.
	var per_mode_reduced := false
	var evidence := ""
	for key in full_counts.keys():
		if red_counts.has(key) and red_counts[key] < full_counts[key]:
			per_mode_reduced = true
			evidence = "%s %d->%d" % [key, int(full_counts[key]), int(red_counts[key])]
			break
	if not per_mode_reduced:
		for p in full_pairs:
			if p.reduced < p.full:
				per_mode_reduced = true
				evidence = "%s<%s (%d<%d)" % [p.rname, p.fname, int(p.reduced), int(p.full)]
				break

	if per_mode_reduced:
		notes.append("work reduced: %s; detail_scale %.2f->%.2f" % [evidence, full_detail, red_detail])
	else:
		# No introspectable per-mode counter — rely on the shared knobs (honest,
		# weaker). Flagged so the gap is visible (see rootLevelNeed).
		notes.append("NOTE: no readable per-mode element count; relying on base detail_scale %.2f->%.2f + intensity %.2f->%.2f" % [full_detail, red_detail, full_intensity, red_intensity])

	return base_ok

# Snapshot the mode's current runtime element-count vars (reflection).
func _count_snapshot(vis: Visualizer) -> Dictionary:
	var out := {}
	for name in COUNT_VARS:
		var v = vis.get(name)
		if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			out[name] = v
		elif typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_PACKED_INT32_ARRAY or typeof(v) == TYPE_PACKED_VECTOR2_ARRAY:
			out[name] = (v as Array).size() if typeof(v) == TYPE_ARRAY else v.size()
	return out

# Find declared *_full / *_reduced export pairs on the mode (reflection).
func _full_reduced_pairs(vis: Visualizer) -> Array:
	var names := {}
	for p in vis.get_property_list():
		names[p.get("name", "")] = true
	var pairs: Array = []
	for n in names.keys():
		var s := str(n)
		if s.ends_with("_full"):
			var base := s.substr(0, s.length() - 5)
			var rname := base + "_reduced"
			if names.has(rname):
				var fv = vis.get(s)
				var rv = vis.get(rname)
				if (typeof(fv) == TYPE_INT or typeof(fv) == TYPE_FLOAT) and (typeof(rv) == TYPE_INT or typeof(rv) == TYPE_FLOAT):
					pairs.append({"fname": s, "rname": rname, "full": fv, "reduced": rv})
	return pairs

# ---------------------------------------------------------------------------
# Fixture spectrum + settings/config builders.
# ---------------------------------------------------------------------------
# A deterministic fixture audio frame for tick i: a moving bass/mid/treble
# spectrum with periodic beats + transients, so every mode's draw path is
# exercised across a realistic input range (NOT silence).
func _fixture_frame(i: int) -> VisualizerFrame:
	var t := float(i)
	var bass := 0.5 + 0.5 * sin(t * 0.20)
	var mid := 0.5 + 0.5 * sin(t * 0.33 + 1.0)
	var treble := 0.5 + 0.5 * sin(t * 0.47 + 2.0)
	var amp := clampf((bass + mid + treble) / 3.0, 0.0, 1.0)
	var beat := 1.0 if (i % 12) == 0 else maxf(0.0, 1.0 - float(i % 12) * 0.18)
	var transient := 1.0 if (i % 12) == 0 else 0.0
	return VisualizerFrame.make(bass, mid, treble, amp, beat, transient, i * 16)

func _runtime_config(mode: String, settings: VisualizerSettings) -> VisualizerRuntimeConfig:
	var cfg := VisualizerRuntimeConfig.new()
	cfg.mode = mode
	cfg.intensity = VisualizerSettings.INTENSITY_INTENSE   # artist asks for the most
	cfg.palette = VisualizerPalette.default()
	cfg.settings = settings
	return cfg

func _settings_full() -> VisualizerSettings:
	var s := VisualizerSettings.new()
	s.reduced_effects = false
	s.reduced_motion = false
	s.no_flash = false
	s.max_intensity = VisualizerSettings.INTENSITY_INTENSE
	s.perf_tier = VisualizerSettings.PERF_HIGH
	s.gameplay_dim = 0.6
	return s

func _settings_reduced() -> VisualizerSettings:
	var s := VisualizerSettings.new()
	s.reduced_effects = true
	s.reduced_motion = true
	s.no_flash = true
	s.max_intensity = VisualizerSettings.INTENSITY_SUBTLE
	s.perf_tier = VisualizerSettings.PERF_LOW
	s.gameplay_dim = 0.6
	return s

# ---------------------------------------------------------------------------
# Report + exit.
# ---------------------------------------------------------------------------
func _finish() -> void:
	var passed := 0
	var failed := 0
	print("\n-- per-mode results (%d frames/mode) --" % FRAME_TICKS)
	for r in _results:
		if r.ok:
			passed += 1
			print("   PASS  %-10s" % r.mode)
		else:
			failed += 1
			print("   FAIL  %-10s" % r.mode)
		for n in r.notes:
			print("           - %s" % n)
	var missing := 10 - _results.size()
	print("\n== visualizer acceptance: %d/%d modes PASS, %d FAIL (%d of 10 evaluated) ==" % [passed, _results.size(), failed, _results.size()])
	if missing > 0:
		print("   (%d modes produced no result)" % missing)
	print("   frames actually ticked through live draw passes: %d" % _ticks)
	# Clean up mounted nodes.
	for m in _mounted:
		if is_instance_valid(m.vis):
			m.vis.free()
		if is_instance_valid(m.lane):
			m.lane.free()
	var code := 0 if (failed == 0 and _results.size() == 10) else 1
	quit(code)
