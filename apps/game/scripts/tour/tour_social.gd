# TourSocial — the World Tour async-PvP + liveops screen (State.TOUR_SOCIAL;
# docs/design/world-tour-meta.md §3.5, §8; Phases G+H). Lists open "beat my
# score" challenges (ghost races) and the live co-op community meter, and lets
# the player race a challenge (launches a gig that records an attempt on return)
# or contribute a gig to the meter.
#
# build_ui() + populate() build from plain data with NO tree and NO network, so
# the screen is headless-testable; _ready() wires the live API.
extends Control

signal closed

var _list_box: VBoxContainer = null
var _coop_box: VBoxContainer = null
var _status: Label = null
var _result_msg: String = ""

func _ready() -> void:
	build_ui()
	_refresh()

# --- build (tree-free) ------------------------------------------------------

func build_ui() -> void:
	for c in get_children():
		c.queue_free() if is_inside_tree() else remove_child(c)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = SmTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 16)
	margin.add_child(root)

	root.add_child(SmTheme.make_label("Challenges & Crews", SmTheme.SIZE_TITLE, SmTheme.MAGENTA))
	_status = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.CYAN)
	root.add_child(_status)

	root.add_child(SmTheme.make_label("Beat their score", SmTheme.SIZE_HEADING, SmTheme.VIOLET))
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 10)
	root.add_child(_list_box)

	root.add_child(SmTheme.make_label("Community crew goal", SmTheme.SIZE_HEADING, SmTheme.VIOLET))
	_coop_box = VBoxContainer.new()
	_coop_box.add_theme_constant_override("separation", 10)
	root.add_child(_coop_box)

	var back := SmTheme.make_button("◂ Back to the board", SmTheme.CYAN)
	back.pressed.connect(func():
		closed.emit()
		GameFlow.to_state(GameFlow.State.TOUR))
	root.add_child(back)

# Fill the challenge list + co-op meter from parsed data. featured_id (optional)
# highlights the liveops-featured co-op event.
func populate(challenges: Array, events: Array, featured_id: String = "") -> void:
	if _list_box == null:
		return
	for c in _list_box.get_children():
		c.queue_free() if is_inside_tree() else _list_box.remove_child(c)
	if challenges.is_empty():
		_list_box.add_child(SmTheme.make_label("No open challenges — post one from a gig!",
			SmTheme.SIZE_SMALL, SmTheme.MUTED))
	for ch in challenges:
		_list_box.add_child(_challenge_row(ch))

	for c in _coop_box.get_children():
		c.queue_free() if is_inside_tree() else _coop_box.remove_child(c)
	if events.is_empty():
		_coop_box.add_child(SmTheme.make_label("No active crew goals right now.",
			SmTheme.SIZE_SMALL, SmTheme.MUTED))
	for ev in events:
		_coop_box.add_child(_coop_row(ev, String(ev.id) == featured_id))

	if _result_msg != "":
		_set_status(_result_msg)
		_result_msg = ""

func _challenge_row(ch: TourModels.Challenge) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var txt := SmTheme.make_label("%s · %s · %s" % [
		_short(ch.owner_id), _commas(ch.score), ch.grade], SmTheme.SIZE_LABEL)
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(txt)
	var race := SmTheme.make_button("Race", SmTheme.MAGENTA, true)
	race.pressed.connect(func(): _race(ch))
	row.add_child(race)
	return row

func _coop_row(ev: TourModels.CoopEvent, featured: bool) -> Control:
	var box := VBoxContainer.new()
	var name_txt := ("★ " if featured else "") + ev.name
	box.add_child(SmTheme.make_label(name_txt, SmTheme.SIZE_BODY,
		SmTheme.MAGENTA if featured else SmTheme.CYAN))
	var bar := ProgressBar.new()
	bar.max_value = ev.target
	bar.value = ev.progress
	bar.custom_minimum_size = Vector2(0, 20)
	box.add_child(bar)
	box.add_child(SmTheme.make_label("%s / %s" % [_commas(ev.progress), _commas(ev.target)],
		SmTheme.SIZE_SMALL, SmTheme.MUTED))
	var give := SmTheme.make_button("Contribute a gig", SmTheme.CYAN)
	give.pressed.connect(func(): _contribute(ev.id))
	box.add_child(give)
	return box

# --- live flow --------------------------------------------------------------

func _refresh() -> void:
	await _resolve_pending_race()
	var ch_res := await Api.tour_list_challenges()
	var coop_res := await Api.tour_list_coop()
	var challenges: Array = []
	if ch_res != null and ch_res.ok:
		for raw in DtoUtil.arr(ch_res.data, "challenges"):
			if raw is Dictionary:
				challenges.append(TourModels.Challenge.parse(raw))
	var events: Array = []
	var raw_events: Array = []
	if coop_res != null and coop_res.ok:
		for raw in DtoUtil.arr(coop_res.data, "events"):
			if raw is Dictionary:
				events.append(TourModels.CoopEvent.parse(raw))
				raw_events.append(raw)
	var featured := TourLiveops.featured(raw_events, int(Time.get_unix_time_from_system()))
	populate(challenges, events, String(featured.get("id", "")))

# Launch a gig that races the challenge; the attempt is recorded on return.
func _race(ch: TourModels.Challenge) -> void:
	GameFlow.start_tour_gig({
		"active": true, "played": false, "submission_id": "",
		"challenge_id": ch.id, "song_id": ch.song_id, "difficulty": ch.difficulty,
		"is_headliner": false, "return_to": GameFlow.State.TOUR_SOCIAL,
	})
	GameFlow.pending_difficulty = ch.difficulty
	if ch.song_id != "":
		GameFlow.pending_song_id = ch.song_id
	GameFlow.to_state(GameFlow.State.PLAYING)

func _resolve_pending_race() -> void:
	var gig: Dictionary = GameFlow.pending_tour_gig
	if not bool(gig.get("played", false)):
		return
	var cid := String(gig.get("challenge_id", ""))
	if cid == "":
		return
	var res := await Api.tour_record_attempt(cid, String(gig.get("submission_id", "")))
	GameFlow.clear_tour_gig()
	if res != null and res.ok:
		_result_msg = TourPvp.attempt_label(res.data)

func _contribute(event_id: String) -> void:
	var sub := String(GameFlow.pending_tour_gig.get("submission_id", ""))
	var res := await Api.tour_contribute_coop(event_id, sub)
	if res != null and res.ok:
		if bool(res.data.get("complete", false)):
			_set_status("Crew goal complete! 🎉")
		else:
			_set_status("Contributed — %s / %s" % [
				_commas(int(res.data.get("progress", 0))), _commas(int(res.data.get("target", 0)))])
		await _refresh_lists()

# Re-pull just the lists after a contribution (no race resolution).
func _refresh_lists() -> void:
	var coop_res := await Api.tour_list_coop()
	var ch_res := await Api.tour_list_challenges()
	var challenges: Array = []
	if ch_res != null and ch_res.ok:
		for raw in DtoUtil.arr(ch_res.data, "challenges"):
			if raw is Dictionary:
				challenges.append(TourModels.Challenge.parse(raw))
	var events: Array = []
	if coop_res != null and coop_res.ok:
		for raw in DtoUtil.arr(coop_res.data, "events"):
			if raw is Dictionary:
				events.append(TourModels.CoopEvent.parse(raw))
	populate(challenges, events)

func _set_status(msg: String) -> void:
	if _status != null:
		_status.text = msg

func _short(id: String) -> String:
	return id if id.length() <= 8 else id.substr(0, 8)

func _commas(n: int) -> String:
	return TourPvp._commas(n)
