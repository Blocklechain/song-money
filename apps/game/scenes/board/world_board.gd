# WorldBoard — the dice/landmark main screen & home/hub (World Board spec §2/§3/
# §7). A colourful 3D board the player inhabits: rhythm play earns dice → Roll
# moves the token tile-to-tile → landing credits coins/dice → spend coins to
# upgrade landmarks (they visibly grow) → max every landmark + clear the final
# challenge to complete the board.
#
# Authoritative game state lives in BoardState (pure, server-mirrorable, persisted
# via BoardStore); this scene is the thin 3D+HUD presentation on top. The builder
# methods take state and add nodes with NO network, so the board renders headless
# in a smoke test (tweens are skipped out of tree).
extends Node3D

const TILE_RADIUS := 6.0
const TILE_SIZE := Vector3(1.3, 0.42, 1.3)
const TOKEN_LIFT := 0.9
const HOP_SECONDS := 0.16

# Bright, playful tile palette (warm + colourful, not neon-cyberpunk, never black).
const TILE_COLORS := {
	"start": Color("#ffd166"), "coins_small": Color("#f4a259"),
	"coins_medium": Color("#f4883e"), "coins_large": Color("#ef6351"),
	"jackpot": Color("#ffd166"), "dice": Color("#4cc9f0"),
	"music_note": Color("#b5179e"), "artist": Color("#7209b7"),
	"mystery": Color("#4895ef"), "remix": Color("#06d6a0"),
	"treasure": Color("#ffd166"), "landmark": Color("#90be6d"),
	"event": Color("#f72585"), "bonus": Color("#ff9f1c"),
	"shield": Color("#48cae4"), "rest": Color("#bdb2ff"),
}
const TILE_ICONS := {
	"start": "START", "coins_small": "¢", "coins_medium": "¢¢", "coins_large": "¢¢¢",
	"jackpot": "JACKPOT", "dice": "🎲", "music_note": "♪", "artist": "ARTIST",
	"mystery": "?", "remix": "REMIX", "treasure": "CHEST", "landmark": "★",
	"event": "EVENT", "bonus": "BONUS", "shield": "SHIELD", "rest": "REST",
}

var _state: BoardState = null
var _board: BoardModel.Board = null
var _tile_nodes: Array = []                 # MeshInstance3D per tile index
var _landmark_nodes: Dictionary = {}        # landmark_id → Node3D
var _token: Node3D = null
var _camera: Camera3D = null
var _busy := false
var _pending_reward_msg := ""

# HUD refs
var _hud: CanvasLayer = null
var _name_label: Label = null
var _completion_bar: ProgressBar = null
var _completion_label: Label = null
var _dice_label: Label = null
var _coins_label: Label = null
var _status_label: Label = null
var _roll_btn: Button = null
var _play_btn: Button = null
var _upgrade_btn: Button = null

func _ready() -> void:
	_state = BoardStore.load_or_new()
	_board = _state.board
	_resolve_returning_gig()
	_build_environment()
	build_board(_state)
	_build_hud()
	_refresh()
	if _pending_reward_msg != "":
		_set_status(_pending_reward_msg)
		_pending_reward_msg = ""

# ---------------------------------------------------------------------------
# 3D construction (tree/network-free; safe for a headless smoke test)
# ---------------------------------------------------------------------------

# Build the tile ring, landmarks and token from a BoardState. Clears any prior.
func build_board(state: BoardState) -> void:
	_state = state
	_board = state.board
	_clear(_tile_nodes)
	for id in _landmark_nodes.keys():
		_drop(_landmark_nodes[id])
	_landmark_nodes.clear()
	_drop(_token)
	_token = null

	var count: int = maxi(1, _board.tile_count)
	_build_path_ring(count)
	for i in range(count):
		var tile := _board.tile_at(i)
		var node := _make_tile(i, count, tile)
		add_child(node)
		_tile_nodes.append(node)
		if tile.type == BoardModel.T_LANDMARK:
			var lm := _make_landmark(tile.landmark_id, _tile_position(i, count))
			add_child(lm)
			_landmark_nodes[tile.landmark_id] = lm
	_ensure_token()
	_place_token(state.position, false)

func _tile_position(index: int, count: int) -> Vector3:
	var ang := (float(index) / float(count)) * TAU
	return Vector3(cos(ang) * TILE_RADIUS, 0.0, sin(ang) * TILE_RADIUS)

func _make_tile(index: int, count: int, tile: BoardModel.TileDef) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Tile%d_%s" % [index, tile.type]
	var mesh := BoxMesh.new()
	mesh.size = TILE_SIZE
	mi.mesh = mesh
	mi.position = _tile_position(index, count)
	var col: Color = TILE_COLORS.get(tile.type, Color("#bdb2ff"))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.metallic = 0.1
	mat.roughness = 0.55
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 0.35
	mi.material_override = mat
	var label := Label3D.new()
	label.text = String(TILE_ICONS.get(tile.type, "?"))
	label.font_size = 40
	label.pixel_size = 0.006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = col.lightened(0.5)
	label.outline_size = 6
	label.position = Vector3(0, 0.5, 0)
	mi.add_child(label)
	return mi

# A landmark rendered as a stack of tiers — one per built stage — so each upgrade
# VISIBLY grows the structure (§7: an upgrade must transform the landmark).
func _make_landmark(id: String, base_pos: Vector3) -> Node3D:
	var root := Node3D.new()
	root.name = "Landmark_%s" % id
	root.position = base_pos
	var def := _board.landmark_by_id(id)
	var level := _state.landmark_level(id)
	var col := Color("#90be6d").lightened(0.1)
	var tiers := maxi(1, level + 1)   # stage 0 = a single platform; grows with level
	for t in range(tiers):
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		var shrink := 1.0 - 0.12 * t
		mesh.size = Vector3(1.0 * shrink, 0.5, 1.0 * shrink)
		mi.mesh = mesh
		mi.position = Vector3(0, 0.55 + t * 0.52, 0)
		var mat := StandardMaterial3D.new()
		var tier_col := col.lerp(Color("#ffd166"), float(t) / float(maxi(1, def.max_level)))
		mat.albedo_color = tier_col
		mat.metallic = 0.2
		mat.roughness = 0.4
		mat.emission_enabled = true
		mat.emission = tier_col
		mat.emission_energy_multiplier = 0.3 + 0.12 * t
		mi.material_override = mat
		root.add_child(mi)
	return root

func _rebuild_landmark(id: String) -> void:
	if _landmark_nodes.has(id):
		var old: Node3D = _landmark_nodes[id]
		var pos := old.position
		_drop(old)
		var lm := _make_landmark(id, pos)
		add_child(lm)
		_landmark_nodes[id] = lm
		if is_inside_tree():
			var tw := create_tween()
			lm.scale = Vector3(0.6, 0.6, 0.6)
			tw.tween_property(lm, "scale", Vector3.ONE, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func _build_path_ring(count: int) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "BoardPath"
	var torus := TorusMesh.new()
	torus.inner_radius = TILE_RADIUS - 0.1
	torus.outer_radius = TILE_RADIUS + 0.1
	ring.mesh = torus
	ring.position = Vector3(0, -0.22, 0)
	var mat := StandardMaterial3D.new()
	var accent := _palette_color("accent", Color("#ffd166"))
	mat.albedo_color = accent
	mat.emission_enabled = true
	mat.emission = accent
	mat.emission_energy_multiplier = 0.8
	ring.material_override = mat
	add_child(ring)

func _ensure_token() -> void:
	_token = Node3D.new()
	_token.name = "PlayerToken"
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.4
	mesh.height = 0.8
	mi.mesh = mesh
	var col := _palette_color("secondary", Color("#4cc9f0"))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#ffffff")
	mat.metallic = 0.6
	mat.roughness = 0.15
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 1.6
	mi.material_override = mat
	_token.add_child(mi)
	var lamp := OmniLight3D.new()
	lamp.light_color = col
	lamp.light_energy = 1.8
	lamp.omni_range = 4.5
	_token.add_child(lamp)
	add_child(_token)
	if is_inside_tree():
		var tw := create_tween().set_loops()
		tw.tween_property(mi, "position", Vector3(0, 0.16, 0), 1.0).set_trans(Tween.TRANS_SINE)
		tw.tween_property(mi, "position", Vector3.ZERO, 1.0).set_trans(Tween.TRANS_SINE)

func _place_token(index: int, _animate: bool) -> void:
	if _token == null or _tile_nodes.is_empty():
		return
	var idx := clampi(index, 0, _tile_nodes.size() - 1)
	_token.position = (_tile_nodes[idx] as Node3D).position + Vector3(0, TOKEN_LIFT, 0)

# Hop the token from → to, stepping through each intermediate tile (looping).
func _animate_move(from_index: int, to_index: int) -> void:
	if _token == null or _tile_nodes.is_empty():
		return
	var count := _tile_nodes.size()
	var steps := (to_index - from_index + count) % count
	if steps == 0:
		steps = count
	if not is_inside_tree():
		_place_token(to_index, false)
		return
	for s in range(1, steps + 1):
		var idx := (from_index + s) % count
		var target: Vector3 = (_tile_nodes[idx] as Node3D).position + Vector3(0, TOKEN_LIFT, 0)
		var mid := (_token.position + target) * 0.5 + Vector3(0, 0.8, 0)
		var tw := create_tween()
		tw.tween_property(_token, "position", mid, HOP_SECONDS * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(_token, "position", target, HOP_SECONDS * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		await tw.finished

# ---------------------------------------------------------------------------
# Environment
# ---------------------------------------------------------------------------
func _build_environment() -> void:
	var cam := Camera3D.new()
	cam.name = "BoardCamera"
	cam.position = Vector3(0, 11, 12)
	cam.rotation_degrees = Vector3(-42, 0, 0)
	cam.fov = 52.0
	add_child(cam)
	_camera = cam

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.light_energy = 1.0
	sun.light_color = Color("#fff1cc")
	add_child(sun)

	var bg := _palette_color("bg", Color("#173a2b"))
	var accent := _palette_color("accent", Color("#ffd166"))
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# A bright, warm sky — a sunny meadow horizon, not a dark void.
	sky_mat.sky_top_color = Color("#4cc9f0").darkened(0.1)
	sky_mat.sky_horizon_color = Color("#ffe8b3")
	sky_mat.ground_bottom_color = bg.darkened(0.2)
	sky_mat.ground_horizon_color = bg.lightened(0.1)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.15
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# A soft colourful ground plane so the board sits in a place, not a void.
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(80, 80)
	ground.mesh = plane
	ground.position = Vector3(0, -0.6, 0)
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = bg.lightened(0.05)
	gmat.roughness = 0.9
	ground.material_override = gmat
	add_child(ground)

func _palette_color(key: String, fallback: Color) -> Color:
	if _board != null and _board.palette.has(key):
		return Color(String(_board.palette[key]))
	return fallback

# ---------------------------------------------------------------------------
# HUD
# ---------------------------------------------------------------------------
func _build_hud() -> void:
	_hud = CanvasLayer.new()
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(root)

	var top := VBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 28; top.offset_top = 40; top.offset_right = -28
	top.add_theme_constant_override("separation", 6)
	_name_label = _label("", 42, Color("#fff1cc"))
	top.add_child(_name_label)
	_completion_bar = ProgressBar.new()
	_completion_bar.custom_minimum_size = Vector2(0, 16)
	_completion_bar.max_value = 1.0
	_completion_bar.show_percentage = false
	top.add_child(_completion_bar)
	_completion_label = _label("", 24, Color("#eef0ff"))
	top.add_child(_completion_label)
	var res := HBoxContainer.new()
	res.add_theme_constant_override("separation", 28)
	_dice_label = _label("", 34, Color("#4cc9f0"))
	_coins_label = _label("", 34, Color("#ffd166"))
	res.add_child(_dice_label)
	res.add_child(_coins_label)
	top.add_child(res)
	root.add_child(top)

	_status_label = _label("", 28, Color("#ffffff"))
	_status_label.set_anchors_preset(Control.PRESET_CENTER)
	_status_label.offset_top = -260
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_status_label)

	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 24; bottom.offset_top = -250; bottom.offset_right = -24; bottom.offset_bottom = -28
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.add_theme_constant_override("separation", 14)

	_upgrade_btn = _action_button("Upgrade", Color("#90be6d"))
	_upgrade_btn.visible = false
	_upgrade_btn.pressed.connect(_on_upgrade)
	var up_row := HBoxContainer.new()
	up_row.alignment = BoxContainer.ALIGNMENT_CENTER
	up_row.add_child(_upgrade_btn)
	bottom.add_child(up_row)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 18)
	_play_btn = _action_button("♪  Play Music", Color("#b5179e"), Vector2(280, 96))
	_play_btn.pressed.connect(_on_play_music)
	actions.add_child(_play_btn)
	_roll_btn = _action_button("🎲  Roll", Color("#4cc9f0"), Vector2(240, 96))
	_roll_btn.pressed.connect(_on_roll)
	actions.add_child(_roll_btn)
	bottom.add_child(actions)

	var nav := HBoxContainer.new()
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	nav.add_theme_constant_override("separation", 10)
	nav.add_child(_nav_button("Library", GameFlow.State.SONG_SELECT))
	nav.add_child(_nav_button("Discover", GameFlow.State.DISCOVER))
	nav.add_child(_nav_button("Rankings", GameFlow.State.LEADERBOARD))
	nav.add_child(_nav_button("Tour", GameFlow.State.TOUR))
	nav.add_child(_nav_button("Settings", GameFlow.State.SETTINGS))
	bottom.add_child(nav)

	root.add_child(bottom)
	add_child(_hud)

func _refresh() -> void:
	if _name_label == null:
		return
	_name_label.text = "%s  ·  World %d" % [_board.name, _board.board_id]
	var frac := _state.completion_fraction()
	_completion_bar.value = frac
	_completion_label.text = "Board %d%% built" % int(round(frac * 100.0))
	_dice_label.text = "🎲 %d" % _state.dice
	_coins_label.text = "🪙 %d" % _state.coins
	_update_buttons()

func _update_buttons() -> void:
	if _roll_btn == null:
		return
	_roll_btn.disabled = _busy or not _state.can_roll(1)
	_roll_btn.text = "🎲  Roll  (1)" if _state.can_roll(1) else "🎲  Need dice"
	_play_btn.disabled = _busy
	var all_maxed := _state.completion_fraction() >= 1.0
	_play_btn.text = "★  Final Challenge" if (all_maxed and not _state.final_challenge_done) else "♪  Play Music"
	# Upgrade is offered when the token sits on a landmark tile.
	var tile := _state.current_tile()
	if tile.type == BoardModel.T_LANDMARK:
		var def := _board.landmark_by_id(tile.landmark_id)
		var lvl := _state.landmark_level(tile.landmark_id)
		var cost := BoardEconomy.landmark_upgrade_cost(def, lvl)
		if cost < 0:
			_upgrade_btn.visible = true
			_upgrade_btn.disabled = true
			_upgrade_btn.text = "%s  ·  MAX" % def.name
		else:
			_upgrade_btn.visible = true
			_upgrade_btn.disabled = _busy or _state.coins < cost
			_upgrade_btn.text = "Upgrade %s  🪙%d" % [def.name, cost]
	else:
		_upgrade_btn.visible = false

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------
func _on_roll() -> void:
	if _busy or not _state.can_roll(1):
		return
	_busy = true
	_update_buttons()
	var plan := _state.roll(1)
	BoardStore.save(_state)
	if plan.is_empty():
		_busy = false
		_refresh()
		return
	_set_status("🎲 %d + %d = %d%s" % [plan.d1, plan.d2, plan.sum, ("  ·  DOUBLES!" if plan.doubles else "")])
	await _animate_move(int(plan.from), int(plan.to))
	var reward := _state.grant_landing(1)
	BoardStore.save(_state)
	var tile := _state.current_tile()
	var msg := "Landed on %s" % tile.type.replace("_", " ")
	if reward.coins > 0:
		msg += "  ·  +%d 🪙" % reward.coins
	if reward.dice > 0:
		msg += "  ·  +%d 🎲" % reward.dice
	_set_status(msg)
	_busy = false
	_refresh()

func _on_play_music() -> void:
	# Launch a gig that returns here and awards dice on completion. Reuses the
	# existing tour-gig handoff (game.gd marks it played + routes to return_to).
	var all_maxed := _state.completion_fraction() >= 1.0
	var final_challenge := all_maxed and not _state.final_challenge_done
	GameFlow.start_tour_gig({
		"return_to": GameFlow.State.WORLD_BOARD,
		"board_gig": true,
		"final_challenge": final_challenge,
	})
	GameFlow.pending_song_id = ""          # fixture for now; catalog song later
	GameFlow.pending_difficulty = "easy"
	GameFlow.to_state(GameFlow.State.PLAYING)

func _on_upgrade() -> void:
	var tile := _state.current_tile()
	if tile.type != BoardModel.T_LANDMARK:
		return
	var res := _state.upgrade_landmark(tile.landmark_id)
	if not res.ok:
		return
	BoardStore.save(_state)
	_rebuild_landmark(tile.landmark_id)
	var def := _board.landmark_by_id(tile.landmark_id)
	_set_status("%s upgraded to stage %d!" % [def.name, res.level])
	if _state.is_complete():
		_celebrate_completion()
	_refresh()

# Award dice when returning from a board gig; set final_challenge_done if it was
# the final challenge. Reads the SERVER/authoritative result summary.
func _resolve_returning_gig() -> void:
	var gig: Dictionary = GameFlow.pending_tour_gig
	if not bool(gig.get("board_gig", false)) or not bool(gig.get("played", false)):
		return
	var res: Dictionary = GameFlow.last_results
	var grade := String(res.get("grade", "C"))
	var perfect := bool(res.get("perfect_play", false))
	var combo := bool(res.get("full_combo", false))
	var award := _state.award_song_dice(grade, perfect, combo, false)
	_pending_reward_msg = "Set complete — +%d 🎲 (%s)" % [int(award.total), grade]
	if bool(gig.get("final_challenge", false)):
		_state.final_challenge_done = true
		if _state.is_complete():
			_pending_reward_msg = "FINAL CHALLENGE CLEARED — board complete!"
	BoardStore.save(_state)
	GameFlow.clear_tour_gig()

func _celebrate_completion() -> void:
	_state.mark_complete()
	BoardStore.save(_state)
	_set_status("🎉 %s COMPLETE! A new world awaits soon." % _board.name)

# ---------------------------------------------------------------------------
# Small UI helpers
# ---------------------------------------------------------------------------
func _drop(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()

func _clear(nodes: Array) -> void:
	for n in nodes:
		_drop(n)
	nodes.clear()

func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = msg

func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

func _action_button(text: String, color: Color, size := Vector2(200, 72)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.add_theme_font_size_override("font_size", 30)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.9)
	sb.set_corner_radius_all(20)
	sb.set_content_margin_all(14)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = color.lightened(0.15)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var disabled := sb.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.5, 0.5, 0.55, 0.5)
	b.add_theme_stylebox_override("disabled", disabled)
	b.add_theme_color_override("font_color", Color("#15121f"))
	b.add_theme_color_override("font_disabled_color", Color("#2a2a33"))
	return b

func _nav_button(text: String, state: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(150, 54)
	b.add_theme_font_size_override("font_size", 23)
	b.pressed.connect(func(): _go(state))
	return b

func _go(state: int) -> void:
	if state == GameFlow.State.LEADERBOARD:
		GameFlow.pending_leaderboard_scope = "global"
	GameFlow.to_state(state)
