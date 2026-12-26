# ProgressionRewardOverlay — the post-song REWARD moment surface (SPEC §3 "game
# feel: satisfying… combo escalation, animated rank progression, rewarding
# personal-best moments. Avoid excessive shake/flash", SPEC §4 result screen
# "XP, stars", SPEC §9 progression). A self-contained Control the RESULTS screen
# mounts after an ACCEPTED ranked submission resolves, exactly like the Phase-4
# ResultPlacementCard — so progression's celebration lives entirely inside this
# Phase-5 deliverable (the results screen belongs to another subsystem).
#
# It renders ONLY the SERVER-decided award (via ProgressionRewardMoment.from_award
# on the parsed ProgressionAwardResult). Nothing here grants or invents a reward;
# a flagged submission has no award and nothing is shown; a duplicate replay shows
# one honest "already counted" note (SPEC §9/§16 — no pay-to-win, no fabrication).
#
# Accessibility & perf (SPEC §7, §3): it reads the shared VisualizerSettings and
# respects them — `reduced_motion` drops the slide/scale entrances (fade only),
# `no_flash` keeps brightness steady (no strobe), `reduced_effects`/low-power
# shows every value at its FINAL state immediately with no XP count-up tween. The
# content (and the final numbers) are identical in every mode — only the motion
# differs — so the reward is never lost on a low-power or motion-sensitive device.
#
# Build vs. play are split so the mapping + final rendered state are testable
# headlessly (build() needs no tree); play() runs the tweens only in a live tree.
class_name ProgressionRewardOverlay
extends Control

# Emitted when the player dismisses the overlay (tap-through / Continue).
signal dismissed()

var _settings: VisualizerSettings = null
var _award = null                   # ProgressionDTO.ProgressionAwardResult
var _moments: Array = []            # ProgressionRewardMoment[]
var _cards: Array = []              # Control[], one per moment (test hook)
var _xp_value_label: Label = null   # the count-up target (final value when reduced)
var _built: bool = false

# --- Static mount helpers (the one-line wiring for the results/ranked flow) --

# Mount + play a reward overlay for an already-parsed award onto `parent`.
# Returns the overlay (null when there is nothing to celebrate).
static func mount(parent: Node, award, settings: VisualizerSettings = null) -> ProgressionRewardOverlay:
	if parent == null or award == null:
		return null
	var moments := ProgressionRewardMoment.from_award(award)
	if moments.is_empty():
		return null
	var overlay := ProgressionRewardOverlay.new()
	if settings != null:
		overlay.set_settings(settings)
	parent.add_child(overlay)
	overlay.present(award)
	return overlay

# Mount from a raw submit_score response dict (carries `progression_award`): the
# convenience the ranked-submit flow calls, mirroring show_ranked_placement. Uses
# the READ-ONLY ProgressionService.parse_award (no grant path). Returns null when
# the submission carried no award (flagged / unranked / no change).
static func mount_from_submission(parent: Node, submission_response: Dictionary,
		settings: VisualizerSettings = null) -> ProgressionRewardOverlay:
	var award = ProgressionService.parse_award(submission_response)
	if award == null:
		return null
	return mount(parent, award, settings)

# --- Injection (tests) ------------------------------------------------------

func set_settings(settings: VisualizerSettings) -> void:
	_settings = settings

func _resolve_settings() -> VisualizerSettings:
	if _settings == null:
		_settings = VisualizerSettings.load_shared()
	return _settings

# --- Public API -------------------------------------------------------------

# Build the reward cards from `award` and (when in a live tree) animate them in.
func present(award) -> void:
	build(award)
	if is_inside_tree():
		play()

# Build the reward UI from the award WITHOUT animating — the headless-testable
# path. After this the final values are rendered (count-ups are pre-set to their
# target), so a test asserts the mapping → UI without a SceneTree.
func build(award) -> void:
	_award = award
	_moments = ProgressionRewardMoment.from_award(award)
	_build_ui()

# The ordered moments this overlay rendered (test hook).
func moments() -> Array:
	return _moments

# The card Controls, one per moment (test hook).
func cards() -> Array:
	return _cards

# The current XP count-up label text (test hook). When motion is reduced this is
# already the FINAL "+N" after build(); otherwise it starts at "+0" and the tween
# (play(), live tree only) counts it up — so the reward is never withheld on a
# low-power / motion-sensitive device.
func xp_label_text() -> String:
	return _xp_value_label.text if _xp_value_label != null else ""

# ===========================================================================
# UI
# ===========================================================================
func _build_ui() -> void:
	for c in get_children():
		c.queue_free()
	_cards.clear()
	_xp_value_label = null
	_built = true

	set_anchors_preset(Control.PRESET_FULL_RECT)
	var s := _resolve_settings()

	# Dimmed scrim behind the cards (steady — honours no_flash by never pulsing).
	var scrim := ProgressionUi.scrim(0.82)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP   # tap-through dismiss
	scrim.gui_input.connect(_on_scrim_input)
	add_child(scrim)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 64)
	margin.add_theme_constant_override("margin_right", 64)
	margin.add_theme_constant_override("margin_top", 120)
	margin.add_theme_constant_override("margin_bottom", 120)
	add_child(margin)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 22)
	margin.add_child(col)

	col.add_child(SmTheme.make_label("REWARDS", SmTheme.SIZE_LABEL, SmTheme.CYAN, HORIZONTAL_ALIGNMENT_CENTER))

	for m in _moments:
		var card := _make_card(m, s)
		col.add_child(card)
		_cards.append(card)

	col.add_child(_spacer())

	var cont := SmTheme.make_button("Continue", SmTheme.VIOLET, true)
	cont.custom_minimum_size = Vector2(0, 84)
	cont.pressed.connect(_dismiss)
	col.add_child(cont)

# One reward card. `_xp_value_label` is captured for the XP count-up; when motion
# is reduced it is pre-set to the final value so the reward is never withheld.
func _make_card(m: ProgressionRewardMoment, s: VisualizerSettings) -> PanelContainer:
	var accent := _tone_color(m.tone)
	var card := ProgressionUi.panel(accent, 20, 22)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	card.add_child(row)

	# Icon glyph for the kind.
	var glyph := SmTheme.make_label(_glyph(m.kind), 44, accent, HORIZONTAL_ALIGNMENT_CENTER)
	glyph.custom_minimum_size = Vector2(64, 0)
	row.add_child(glyph)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 2)
	row.add_child(text_col)
	text_col.add_child(SmTheme.make_label(m.title, SmTheme.SIZE_BODY, SmTheme.TEXT))
	if m.detail != "":
		text_col.add_child(SmTheme.make_label(m.detail, SmTheme.SIZE_SMALL, SmTheme.MUTED))

	# Right-hand headline: a star row for stars, a rank badge for a rank-up, or
	# the numeric value (XP / level / reward xp).
	match m.kind:
		ProgressionRewardMoment.KIND_STARS:
			row.add_child(ProgressionUi.stars_row(m.value, maxi(m.stars_total, m.value), SmTheme.SIZE_HEADING))
		ProgressionRewardMoment.KIND_RANK_UP:
			row.add_child(ProgressionUi.rank_badge(String(_award.new_rank), SmTheme.SIZE_BODY))
		ProgressionRewardMoment.KIND_XP:
			var v := SmTheme.make_label("+%d" % m.value, SmTheme.SIZE_HEADING, accent, HORIZONTAL_ALIGNMENT_RIGHT)
			# Count-up only when motion/effects allow; otherwise show final now.
			if _animates(s):
				v.text = "+0"
			_xp_value_label = v
			row.add_child(v)
		ProgressionRewardMoment.KIND_ACHIEVEMENT, ProgressionRewardMoment.KIND_CHALLENGE:
			if m.value > 0:
				row.add_child(SmTheme.make_label("+%d XP" % m.value, SmTheme.SIZE_BODY, accent, HORIZONTAL_ALIGNMENT_RIGHT))
		ProgressionRewardMoment.KIND_LEVEL_UP:
			row.add_child(SmTheme.make_label("Lv %d" % m.value, SmTheme.SIZE_HEADING, accent, HORIZONTAL_ALIGNMENT_RIGHT))
		_:
			pass
	return card

# ===========================================================================
# Animation (live tree only; respects accessibility — SPEC §3/§7)
# ===========================================================================
func play() -> void:
	if not _built:
		return
	var s := _resolve_settings()
	# No-motion / low-power: no entrances or count-up — everything is already at
	# its final state from build(). Nothing to animate (and no flashing).
	if not _animates(s):
		return
	# Staggered, gentle fade+rise per card (no shake, no full-screen flash).
	var i := 0
	for card in _cards:
		if not (card is Control):
			continue
		var c: Control = card
		c.modulate.a = 0.0
		if not s.reduced_motion:
			c.position.y += 18.0
		var tw := create_tween()
		tw.tween_interval(0.08 * float(i))
		tw.set_parallel(true)
		tw.tween_property(c, "modulate:a", 1.0, 0.22)
		if not s.reduced_motion:
			tw.tween_property(c, "position:y", c.position.y - 18.0, 0.26).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		i += 1
	# XP count-up (skipped entirely when reduced — value already final).
	if _xp_value_label != null and _award != null and _award.xp_awarded > 0:
		var target: int = _award.xp_awarded
		var tw2 := create_tween()
		tw2.tween_method(_set_xp_text, 0, target, 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _set_xp_text(v: int) -> void:
	if _xp_value_label != null:
		_xp_value_label.text = "+%d" % v

# Whether motion/count-ups run at all: off for reduced-motion, reduced-effects or
# a low-power device (SPEC §7). In every off case build() has already rendered the
# final values, so the reward content is identical.
func _animates(s: VisualizerSettings) -> bool:
	if s == null:
		return true
	return not (s.reduced_motion or s.reduced_effects or s.is_low_power())

func _tone_color(tone: String) -> Color:
	match tone:
		ProgressionRewardMoment.TONE_XP: return SmTheme.VIOLET
		ProgressionRewardMoment.TONE_STAR: return SmTheme.AMBER
		ProgressionRewardMoment.TONE_LEVEL: return SmTheme.CYAN
		ProgressionRewardMoment.TONE_RANK: return SmTheme.MAGENTA
		ProgressionRewardMoment.TONE_ACHIEVEMENT: return SmTheme.GREEN
		ProgressionRewardMoment.TONE_CHALLENGE: return SmTheme.CYAN
		_: return SmTheme.MUTED

func _glyph(kind: String) -> String:
	match kind:
		ProgressionRewardMoment.KIND_XP: return "✦"
		ProgressionRewardMoment.KIND_STARS: return "★"
		ProgressionRewardMoment.KIND_LEVEL_UP: return "⬆"
		ProgressionRewardMoment.KIND_RANK_UP: return "◆"
		ProgressionRewardMoment.KIND_ACHIEVEMENT: return "🏆"
		ProgressionRewardMoment.KIND_CHALLENGE: return "✓"
		_: return "•"

func _spacer() -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, 8)
	return c

func _on_scrim_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed:
		_dismiss()
	elif event is InputEventMouseButton and event.pressed:
		_dismiss()

func _dismiss() -> void:
	dismissed.emit()
	queue_free()
