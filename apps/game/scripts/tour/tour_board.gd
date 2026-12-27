# TourBoard — the 3D World Tour board screen (State.TOUR; docs/design/
# world-tour-meta.md §3.2). A looping ring of venue tiles rendered in the city's
# neon theme, a glowing player token, an isometric camera, and a 2D HUD (city,
# Rep meter, Encores, Roll / Play-Gig). Server-authoritative: it reflects
# Api.tour_* (offline-playable via the FIXTURE backend) and never invents state.
#
# `build_from()` constructs the 3D scene from plain data with NO tree and NO
# network, so it is unit-testable headlessly; `_ready()` adds the HUD and syncs.
extends Node3D

const TILE_RADIUS := 6.0      # ring radius in world units
const TILE_SIZE := Vector3(1.4, 0.5, 1.4)

# Tile colors by type (brand neon). Headliner pulses; start is the entry.
const TILE_COLORS := {
	"start": Color("#22c55e"),
	"venue": Color("#06b6d4"),
	"rep": Color("#7c3aed"),
	"chest": Color("#f5c542"),
	"event": Color("#ec4899"),
	"fork": Color("#e2e8f0"),
	"headliner": Color("#ef4476"),
	"unknown": Color("#64748b"),
}

var _city: TourModels.City = null
var _board: TourModels.Board = null
var _energy: TourModels.Energy = null
var _chests: Array = []

var _tile_nodes: Array = []        # MeshInstance3D per tile, indexed by position
var _avatar: Node3D = null
var _camera: Camera3D = null
var _path: MeshInstance3D = null
var _audio: TourAudio = null
var _move_nonce: int = 0
var _busy := false
var _pending_reward_msg: String = ""   # set by _resolve_pending_gig, shown post-build

# HUD refs
var _hud: CanvasLayer = null
var _city_label: Label = null
var _rep_bar: ProgressBar = null
var _rep_label: Label = null
var _energy_label: Label = null
var _roll_btn: Button = null
var _gig_btn: Button = null
var _travel_btn: Button = null
var _status_label: Label = null

func _ready() -> void:
	_audio = TourAudio.new()
	add_child(_audio)
	_build_environment()
	_build_hud()
	_refresh()

func _sfx(event: String) -> void:
	if _audio != null:
		_audio.play(event)

# ---------------------------------------------------------------------------
# Build (pure-ish: no tree, no network — safe to call from a headless test)
# ---------------------------------------------------------------------------

# Construct (or rebuild) the 3D board from data. Clears any prior board first.
func build_from(city: TourModels.City, board: TourModels.Board, energy: TourModels.Energy) -> void:
	_city = city
	_board = board
	_energy = energy
	_clear_tiles()
	var count: int = maxi(1, city.tile_count())
	_build_path(count)
	for i in range(count):
		var tile := city.tile_at(i)
		var node := _make_tile(i, count, tile.type)
		add_child(node)
		_tile_nodes.append(node)
	_ensure_avatar()
	_place_avatar(board.position, false)
	_update_hud()

# A glowing neon ring threading the tiles so the loop reads as a board path.
func _build_path(count: int) -> void:
	_drop_node(_path)
	_path = MeshInstance3D.new()
	_path.name = "BoardPath"
	var torus := TorusMesh.new()
	torus.inner_radius = TILE_RADIUS - 0.12
	torus.outer_radius = TILE_RADIUS + 0.12
	_path.mesh = torus
	_path.position = Vector3(0, -0.25, 0)
	var mat := StandardMaterial3D.new()
	var accent := _theme_color("accent", Color("#ec4899"))
	mat.albedo_color = accent
	mat.emission_enabled = true
	mat.emission = accent
	mat.emission_energy_multiplier = 1.2
	_path.material_override = mat
	add_child(_path)

func _theme_color(key: String, fallback: Color) -> Color:
	if _city != null:
		var pal: Dictionary = _city.theme.get("palette", {})
		if pal.has(key):
			return Color(String(pal[key]))
	return fallback

# Free a child now (detached: queue_free never processes without a tree).
func _drop_node(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if is_inside_tree():
		n.queue_free()
	else:
		remove_child(n)
		n.free()

func _clear_tiles() -> void:
	for n in _tile_nodes:
		_drop_node(n)
	_tile_nodes.clear()

func _tile_position(index: int, count: int) -> Vector3:
	var ang := (float(index) / float(count)) * TAU
	return Vector3(cos(ang) * TILE_RADIUS, 0.0, sin(ang) * TILE_RADIUS)

const TILE_ICONS := {
	"start": "START", "venue": "GIG", "rep": "REP", "chest": "CHEST",
	"event": "EVENT", "fork": "FORK", "headliner": "BOSS", "unknown": "?",
}

func _make_tile(index: int, count: int, type: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Tile%d_%s" % [index, type]
	var mesh := BoxMesh.new()
	mesh.size = TILE_SIZE
	if type == "headliner":
		mesh.size = TILE_SIZE * 1.6
	mi.mesh = mesh
	mi.position = _tile_position(index, count)
	var mat := StandardMaterial3D.new()
	var col: Color = TILE_COLORS.get(type, TILE_COLORS["unknown"])
	mat.albedo_color = col.darkened(0.15)
	mat.metallic = 0.5
	mat.roughness = 0.25
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 1.6 if type == "headliner" else 0.7
	mi.material_override = mat

	# A billboarded type label floating over the tile.
	var label := Label3D.new()
	label.text = TILE_ICONS.get(type, "?")
	label.font_size = 48
	label.pixel_size = 0.006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = col.lightened(0.4)
	label.outline_size = 8
	label.position = Vector3(0, 0.7, 0)
	mi.add_child(label)

	# Chests + the headliner pulse to draw the eye (in-tree only).
	if (type == "headliner" or type == "chest") and is_inside_tree():
		var tw := create_tween().set_loops()
		tw.tween_property(mi, "scale", Vector3.ONE * 1.12, 0.6).set_trans(Tween.TRANS_SINE)
		tw.tween_property(mi, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_SINE)
	return mi

func _ensure_avatar() -> void:
	if _avatar != null and is_instance_valid(_avatar):
		return
	_avatar = Node3D.new()
	_avatar.name = "Avatar"
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.45
	mesh.height = 0.9
	mi.mesh = mesh
	var token := _theme_color("secondary", Color("#06b6d4"))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#ffffff")
	mat.metallic = 0.7
	mat.roughness = 0.1
	mat.emission_enabled = true
	mat.emission = token
	mat.emission_energy_multiplier = 2.0
	mi.material_override = mat
	_avatar.add_child(mi)
	# Its own light so the token lights the tile it stands on.
	var lamp := OmniLight3D.new()
	lamp.light_color = token
	lamp.light_energy = 2.2
	lamp.omni_range = 5.0
	_avatar.add_child(lamp)
	add_child(_avatar)
	# Gentle hover bob (in-tree only).
	if is_inside_tree():
		var tw := create_tween().set_loops()
		tw.tween_property(mi, "position", Vector3(0, 0.18, 0), 1.0).set_trans(Tween.TRANS_SINE)
		tw.tween_property(mi, "position", Vector3.ZERO, 1.0).set_trans(Tween.TRANS_SINE)

func _place_avatar(position_index: int, animate: bool) -> void:
	if _avatar == null or _tile_nodes.is_empty():
		return
	var idx: int = clampi(position_index, 0, _tile_nodes.size() - 1)
	var target: Vector3 = (_tile_nodes[idx] as Node3D).position + Vector3(0, 0.9, 0)
	if animate and is_inside_tree():
		var tw := create_tween()
		tw.tween_property(_avatar, "position", target, 0.35).set_trans(Tween.TRANS_SINE)
	else:
		_avatar.position = target

func _build_environment() -> void:
	var cam := Camera3D.new()
	cam.name = "BoardCamera"
	cam.position = Vector3(0, 11, 12)
	cam.rotation_degrees = Vector3(-42, 0, 0)
	cam.fov = 55.0
	cam.attributes = CameraAttributesPractical.new()
	add_child(cam)
	_camera = cam

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	sun.light_energy = 0.7
	sun.light_color = Color("#c9b6ff")
	add_child(sun)

	var bg := Color("#0b0121")
	var accent := Color("#ec4899")
	if _city != null:
		var pal: Dictionary = _city.theme.get("palette", {})
		if pal.has("bg"):
			bg = Color(String(pal["bg"]))
		if pal.has("accent"):
			accent = Color(String(pal["accent"]))

	var env := Environment.new()
	# Neon synthwave sky: a vertical gradient from deep space to a horizon glow.
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = bg.darkened(0.3)
	sky_mat.sky_horizon_color = accent.darkened(0.35)
	sky_mat.ground_bottom_color = bg.darkened(0.5)
	sky_mat.ground_horizon_color = accent.darkened(0.5)
	sky_mat.sun_angle_max = 30.0
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.5
	# Bloom makes every emissive neon surface actually glow.
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.25
	env.glow_hdr_threshold = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# Distance fog sinks the far tiles into the horizon haze.
	env.fog_enabled = true
	env.fog_light_color = accent.darkened(0.2)
	env.fog_density = 0.02
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	_build_floor(bg, accent)

# A dark reflective floor with an emissive neon grid — the signature synthwave
# plane the board sits on.
func _build_floor(bg: Color, accent: Color) -> void:
	var floor_mi := MeshInstance3D.new()
	floor_mi.name = "NeonFloor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	floor_mi.mesh = plane
	floor_mi.position = Vector3(0, -0.6, 0)
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert;
uniform vec3 grid_color : source_color = vec3(0.92, 0.22, 0.6);
uniform vec3 base_color : source_color = vec3(0.04, 0.0, 0.1);
uniform float cells = 24.0;
uniform float line_w = 0.015;
void fragment() {
	vec2 g = fract(UV * cells);
	float l = min(min(g.x, 1.0 - g.x), min(g.y, 1.0 - g.y));
	float line = 1.0 - smoothstep(0.0, line_w, l);
	// fade the grid out toward the edges so it melts into the fog
	float r = distance(UV, vec2(0.5)) * 2.0;
	float fade = clamp(1.0 - r, 0.0, 1.0);
	ALBEDO = base_color;
	EMISSION = grid_color * line * fade * 1.4;
	ROUGHNESS = 0.3;
	METALLIC = 0.6;
}
"""
	sm.shader = sh
	sm.set_shader_parameter("grid_color", Vector3(accent.r, accent.g, accent.b))
	sm.set_shader_parameter("base_color", Vector3(bg.r, bg.g, bg.b))
	floor_mi.material_override = sm
	add_child(floor_mi)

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
	top.offset_left = 24; top.offset_top = 36; top.offset_right = -24
	_city_label = Label.new()
	_city_label.add_theme_font_size_override("font_size", 40)
	top.add_child(_city_label)
	_rep_label = Label.new()
	top.add_child(_rep_label)
	_rep_bar = ProgressBar.new()
	_rep_bar.custom_minimum_size = Vector2(0, 18)
	top.add_child(_rep_bar)
	_energy_label = Label.new()
	_energy_label.add_theme_font_size_override("font_size", 30)
	top.add_child(_energy_label)
	root.add_child(top)

	# The board is the home / hub: the other surfaces live one tap off it. A compact
	# secondary-nav row sits above the big primary actions (World Board HUD §9).
	var bottom_col := VBoxContainer.new()
	bottom_col.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_col.offset_left = 24; bottom_col.offset_top = -224; bottom_col.offset_right = -24; bottom_col.offset_bottom = -32
	bottom_col.alignment = BoxContainer.ALIGNMENT_END
	bottom_col.add_theme_constant_override("separation", 16)

	var nav := HBoxContainer.new()
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	nav.add_theme_constant_override("separation", 10)
	nav.add_child(_nav_button("Library", GameFlow.State.SONG_SELECT))
	nav.add_child(_nav_button("Discover", GameFlow.State.DISCOVER))
	nav.add_child(_nav_button("Rankings", GameFlow.State.LEADERBOARD))
	nav.add_child(_nav_button("Progress", GameFlow.State.PROGRESSION))
	nav.add_child(_nav_button("Challenges", GameFlow.State.TOUR_SOCIAL))
	nav.add_child(_nav_button("Settings", GameFlow.State.SETTINGS))
	bottom_col.add_child(nav)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 20)
	_roll_btn = Button.new()
	_roll_btn.text = "Drop the Needle"
	_roll_btn.custom_minimum_size = Vector2(260, 90)
	_roll_btn.pressed.connect(_on_roll)
	actions.add_child(_roll_btn)
	_gig_btn = Button.new()
	_gig_btn.text = "Play Gig"
	_gig_btn.custom_minimum_size = Vector2(200, 90)
	_gig_btn.visible = false
	_gig_btn.pressed.connect(_on_play_gig)
	actions.add_child(_gig_btn)
	_travel_btn = Button.new()
	_travel_btn.text = "Travel ▸ Next City"
	_travel_btn.custom_minimum_size = Vector2(240, 90)
	_travel_btn.visible = false
	_travel_btn.pressed.connect(_on_travel)
	actions.add_child(_travel_btn)
	bottom_col.add_child(actions)

	root.add_child(bottom_col)

	_status_label = Label.new()
	_status_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_status_label.offset_top = -240
	root.add_child(_status_label)

	add_child(_hud)

# A compact secondary-nav button that leaves the board for another home surface.
func _nav_button(text: String, state: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(150, 56)
	b.add_theme_font_size_override("font_size", 24)
	b.pressed.connect(func(): _go(state))
	return b

# Navigate to a top-level destination, priming any handoff the target needs.
func _go(state: int) -> void:
	if state == GameFlow.State.LEADERBOARD:
		GameFlow.pending_leaderboard_scope = "global"
	GameFlow.to_state(state)

func _update_hud() -> void:
	if _city_label == null:
		return
	if _city != null:
		_city_label.text = _city.name
		if _rep_bar != null:
			_rep_bar.max_value = _city.milestone_target
	if _board != null and _rep_label != null:
		_rep_label.text = "Rep %d / %d" % [_board.rep, (_city.milestone_target if _city != null else 100)]
		_rep_bar.value = _board.rep
		_update_gig_button()
	if _energy != null and _energy_label != null:
		_energy_label.text = "⚡ %d / %d Encores" % [_energy.encores, _energy.cap]
	if _roll_btn != null and _energy != null:
		_roll_btn.disabled = _energy.encores < 1 or _busy

func _update_gig_button() -> void:
	if _gig_btn == null or _city == null or _board == null:
		return
	var t := _city.tile_at(_board.position).type
	_gig_btn.visible = (t == "venue" or t == "headliner")
	_gig_btn.text = ("Play Headliner" if t == "headliner" else "Play Gig")
	# Travel unlocks once the headliner is beaten; it changes the whole board.
	if _travel_btn != null:
		_travel_btn.visible = _board.headliner_cleared

func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = msg

# ---------------------------------------------------------------------------
# Network flow
# ---------------------------------------------------------------------------

func _refresh() -> void:
	await _resolve_pending_gig()
	var cities := await Api.get_tour_cities()
	var sync_res := await Api.tour_sync()
	if not sync_res.ok:
		_set_status("Couldn't load your tour.")
		return
	var sync := TourModels.Sync.parse(sync_res.data)
	_chests = sync.chests
	var city := _find_city(cities, sync.board.city_id if sync.board != null else "")
	if city == null or sync.board == null:
		_set_status("No board available.")
		return
	build_from(city, sync.board, sync.energy)
	# Surface a just-resolved gig reward over the freshly-built board.
	if _pending_reward_msg != "":
		_set_status(_pending_reward_msg)
		_pending_reward_msg = ""

func _find_city(cities_res, city_id: String) -> TourModels.City:
	if cities_res == null or not cities_res.ok:
		return null
	for raw in DtoUtil.arr(cities_res.data, "cities"):
		if raw is Dictionary and String(raw.get("id", "")) == city_id:
			return TourModels.City.parse(raw)
	# fall back to the first city
	var arr := DtoUtil.arr(cities_res.data, "cities")
	return TourModels.City.parse(arr[0]) if arr.size() > 0 and arr[0] is Dictionary else null

func _on_roll() -> void:
	if _busy or _energy == null or _energy.encores < 1:
		return
	_busy = true
	_update_hud()
	_sfx("move")
	_move_nonce += 1
	var res := await Api.tour_move(_move_nonce, 1.0)
	_busy = false
	if not res.ok:
		_sfx("error")
		_set_status("Out of Encores — they recharge over time.")
		_update_hud()
		return
	var pos := DtoUtil.i(res.data, "position", _board.position)
	_board.position = pos
	_energy = TourModels.Energy.parse(DtoUtil.obj(res.data, "energy"))
	_place_avatar(pos, true)
	_sfx("land")
	var landed := _city.tile_at(pos).type
	_set_status("Landed on %s" % landed)
	_update_hud()

# ---------------------------------------------------------------------------
# Gig integration (Phase C): launch the landed tile's song as a gig, then resolve
# it server-authoritatively when the player returns to the board.
# ---------------------------------------------------------------------------

# Pure: the gig handoff context for the tile the player is standing on, or {} if
# the tile is not a gig tile. Testable with no tree/network.
static func build_gig_context(city: TourModels.City, board: TourModels.Board) -> Dictionary:
	if city == null or board == null:
		return {}
	var tile := city.tile_at(board.position)
	if tile.type != "venue" and tile.type != "headliner":
		return {}
	return {
		"active": true,
		"played": false,
		"submission_id": "",
		"city_id": board.city_id,
		"tile_index": board.position,
		"is_headliner": tile.type == "headliner",
		"difficulty": String(tile.raw.get("difficulty", "medium")),
	}

func _on_play_gig() -> void:
	var ctx := build_gig_context(_city, _board)
	if ctx.is_empty():
		return
	if _city != null:
		ctx["city_tier"] = _city.tier
	# Pick the random song to beat (Phase F). Deterministic per board seed + tile
	# so a retry lands on the same gig. Best-effort: if the catalog isn't
	# reachable the fixture plays, still at the scaled difficulty.
	var seed: int = (int(_board.rng_seed) ^ TourRoll._imul(int(_board.position) + 1, 0x9E3779B1)) & 0xFFFFFFFF
	var picked := await _pick_gig_song(ctx, seed)
	var diff := TourSongPicker.scaled_difficulty([], ctx)
	if not picked.is_empty():
		diff = String(picked["difficulty"])
		ctx["song_id"] = String(picked["song_id"])
		ctx["song_title"] = String(picked["title"])
		GameFlow.pending_song_id = String(picked["song_id"])
		_set_status("Next gig: %s" % picked["title"])
	GameFlow.start_tour_gig(ctx)
	# Gigs play for score+Rep+chests; keep them casual-assist (not ranked-strict)
	# so the adaptive difficulty applies, matching free play.
	GameFlow.pending_difficulty = diff
	GameFlow.to_state(GameFlow.State.PLAYING)

# Best-effort catalog pick. Returns {} (→ fixture) when the catalog is empty/
# unreachable. Only songs with a published difficulty are eligible.
func _pick_gig_song(ctx: Dictionary, seed: int) -> Dictionary:
	var res := await Api.get_catalog({})
	if res == null or not res.ok:
		return {}
	var songs: Array = []
	for raw in DtoUtil.arr(res.data, "items"):
		if raw is Dictionary:
			songs.append({
				"song_id": String(raw.get("song_id", "")),
				"title": String(raw.get("title", "")),
				"difficulties": raw.get("difficulties", []),
			})
	return TourSongPicker.pick(songs, ctx, seed)

func _on_travel() -> void:
	if _busy:
		return
	_busy = true
	var res := await Api.tour_travel()
	_busy = false
	if not res.ok:
		_sfx("error")
		_set_status("Beat the headliner before you travel.")
		return
	_sfx("travel")
	_pending_reward_msg = "On the road to a new city!"
	_refresh()

# On board entry: if the player just finished a gig, resolve it server-side and
# stash the reward to surface once the board is rebuilt.
func _resolve_pending_gig() -> void:
	var gig: Dictionary = GameFlow.pending_tour_gig
	if not bool(gig.get("played", false)):
		return
	# A challenge "race" is resolved by the Social screen, not the board.
	if String(gig.get("challenge_id", "")) != "":
		return
	var submission_id := String(gig.get("submission_id", ""))
	var res := await Api.tour_resolve_gig(submission_id)
	GameFlow.clear_tour_gig()
	if res.ok:
		var reward: Dictionary = DtoUtil.obj(res.data, "reward")
		var rep := DtoUtil.i(reward, "rep", 0)
		var cleared := bool(reward.get("is_headliner", false))
		_sfx("gig_win")
		_pending_reward_msg = "Gig cleared! +%d Rep" % rep
		if String(res.data.get("chest_id", "")) != "":
			_sfx("chest")
			_pending_reward_msg += " · chest earned"
		if cleared:
			_pending_reward_msg += " · HEADLINER DOWN — you can travel!"
	else:
		_pending_reward_msg = "Gig recorded."
