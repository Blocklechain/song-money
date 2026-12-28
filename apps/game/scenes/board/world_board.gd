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

# "Play-song" clip length: Play Music + card replays play a 60-second Emblade
# clip; the full track is reserved for Emblade's Challenge squares.
const PLAY_CLIP_MS := 60000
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
	"challenge": Color("#ff3b7b"),
}
const TILE_ICONS := {
	"start": "START", "coins_small": "¢", "coins_medium": "¢¢", "coins_large": "¢¢¢",
	"jackpot": "JACKPOT", "dice": "🎲", "music_note": "♪", "artist": "ARTIST",
	"mystery": "?", "remix": "REMIX", "treasure": "CHEST", "landmark": "★",
	"event": "EVENT", "bonus": "BONUS", "shield": "SHIELD", "rest": "REST",
	"challenge": "★ EMBLADE",
}

# Genre-driven board themes (the board reflects the genre of the songs that play
# there — spec). Keyed by specific genre, falling back to a group, then default.
const GENRE_THEMES := {
	"electronic": {"bg": "#120a2e", "accent": "#00e5ff", "secondary": "#ff2d95", "wave": "#00e5ff", "pulse_hz": 2.0},
	"synthwave":  {"bg": "#2a0d45", "accent": "#ff6ec7", "secondary": "#00e5ff", "wave": "#ff6ec7", "pulse_hz": 1.9},
	"hiphop":     {"bg": "#241a12", "accent": "#ffb703", "secondary": "#fb8500", "wave": "#ffb703", "pulse_hz": 1.3},
	"lofi":       {"bg": "#2b2440", "accent": "#c8b6ff", "secondary": "#ffd6e0", "wave": "#c8b6ff", "pulse_hz": 1.0},
	"live":       {"bg": "#2a1410", "accent": "#ff7043", "secondary": "#ffd166", "wave": "#ff7043", "pulse_hz": 1.6},
	"jazz":       {"bg": "#20160a", "accent": "#e6b35a", "secondary": "#8d6e3f", "wave": "#e6b35a", "pulse_hz": 1.2},
	"world":      {"bg": "#102a24", "accent": "#2ec4b6", "secondary": "#ffbf69", "wave": "#2ec4b6", "pulse_hz": 1.4},
	"cinematic":  {"bg": "#0e1830", "accent": "#8ecae6", "secondary": "#e0c3fc", "wave": "#8ecae6", "pulse_hz": 0.9},
	"melodic":    {"bg": "#173a2b", "accent": "#ffd166", "secondary": "#4cc9f0", "wave": "#80ffd1", "pulse_hz": 1.5},
	"_default":   {"bg": "#173a2b", "accent": "#ffd166", "secondary": "#4cc9f0", "wave": "#80ffd1", "pulse_hz": 1.5},
}
const GENRE_GROUP := {
	"house": "electronic", "techno": "electronic", "trance": "electronic",
	"dnb": "electronic", "dubstep": "electronic", "chiptune": "electronic",
	"synthwave": "synthwave", "hiphop": "hiphop", "trap": "hiphop", "phonk": "hiphop",
	"lofi": "lofi", "rock": "live", "metal": "live", "funk": "live", "disco": "live",
	"jazz": "jazz", "classical": "cinematic", "cinematic": "cinematic",
	"latin": "world", "afrobeat": "world", "melodic": "melodic",
}

# Follow camera — frames the whole board while easing toward the player token.
const CAM_HEIGHT := 15.5
const CAM_BACK := 17.0
const CAM_SWAY := 0.22

var _state: BoardState = null
var _board: BoardModel.Board = null
var _tile_nodes: Array = []                 # MeshInstance3D per tile index
var _landmark_nodes: Dictionary = {}        # landmark_id → Node3D
var _token: Node3D = null
var _camera: Camera3D = null
var _busy := false
var _pending_reward_msg := ""
var _pending_popups: Array = []        # [{text,color,big}] flushed after HUD builds

# Theme + motion
var _theme: Dictionary = {}
var _time := 0.0
var _wave_mesh: ImmediateMesh = null
var _wave_node: MeshInstance3D = null
var _notes_root: Node3D = null
var _notes: Array = []                      # floating note sprites {node, speed, phase}
var _cam_focus := Vector3.ZERO              # eased follow point
var _ground: MeshInstance3D = null
var _board_audio: TourAudio = null          # procedural SFX playback (move/land)

# HUD refs
var _hud: CanvasLayer = null
var _hud_root: Control = null          # anchor for flashy floating-number popups
var _name_label: Label = null
var _completion_bar: ProgressBar = null
var _completion_label: Label = null
var _dice_label: Label = null
var _coins_label: Label = null
var _tokens_label: Label = null        # play-song tokens (energy gate)
var _rewarded_ads: RewardedAds = null  # injectable for tests
var _status_label: Label = null
var _roll_btn: Button = null
var _play_btn: Button = null
var _upgrade_btn: Button = null

func _ready() -> void:
	_state = BoardStore.load_or_new()
	_board = _state.board
	_theme = _resolve_theme(_board.genre)
	CharacterSkins.refresh(_state)          # auto-unlock earned skins
	_resolve_returning_gig()
	_resolve_returning_event()
	_build_environment()
	build_board(_state)
	_build_waveform()
	_build_notes()
	_board_audio = TourAudio.new()          # procedural SFX (no assets)
	add_child(_board_audio)
	_build_hud()
	_refresh()
	set_process(true)
	if _pending_reward_msg != "":
		_set_status(_pending_reward_msg)
		_pending_reward_msg = ""
	# Flush any reward popups queued by a returning gig/challenge (now in-tree).
	for p in _pending_popups:
		_popup_number(String(p.text), p.color, bool(p.big))
	_pending_popups.clear()

func _resolve_theme(genre: String) -> Dictionary:
	if GENRE_THEMES.has(genre):
		return GENRE_THEMES[genre]
	var grp := String(GENRE_GROUP.get(genre, ""))
	if GENRE_THEMES.has(grp):
		return GENRE_THEMES[grp]
	return GENRE_THEMES["_default"]

# Per-frame motion: easing follow-camera, traveling tile wave, waveform ring,
# floating notes, token hover. Only runs in-tree (headless build test never does).
func _process(delta: float) -> void:
	_time += delta
	_animate_camera(delta)
	_animate_tiles(_time)
	_update_waveform(_time)
	_animate_notes(delta)

# ---------------------------------------------------------------------------
# 3D construction (tree/network-free; safe for a headless smoke test)
# ---------------------------------------------------------------------------

# Build the tile ring, landmarks and token from a BoardState. Clears any prior.
func build_board(state: BoardState) -> void:
	_state = state
	_board = state.board
	if _theme.is_empty():
		_theme = _resolve_theme(_board.genre)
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
	# A smooth, high-poly beveled puck (tapered cylinder) reads far more premium
	# than a flat box — rounded, catches light, and takes a crisp specular.
	var mesh := CylinderMesh.new()
	mesh.top_radius = TILE_SIZE.x * 0.52
	mesh.bottom_radius = TILE_SIZE.x * 0.60
	mesh.height = TILE_SIZE.y * 1.15
	mesh.radial_segments = 32
	mesh.rings = 2
	mi.mesh = mesh
	var pos := _tile_position(index, count)
	# Special tiles sit a touch higher so they read at a glance.
	var special := tile.type in [BoardModel.T_EVENT, BoardModel.T_LANDMARK,
		BoardModel.T_JACKPOT, BoardModel.T_DICE, BoardModel.T_TREASURE,
		BoardModel.T_CHALLENGE]
	pos.y = 0.1 if special else 0.0
	mi.position = pos
	var col: Color = TILE_COLORS.get(tile.type, Color("#bdb2ff"))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.metallic = 0.3
	mat.metallic_specular = 0.6
	mat.roughness = 0.26
	mat.rim_enabled = true
	mat.rim = 0.45
	mat.rim_tint = 0.3
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 0.85 if special else 0.35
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
	var base_col := _palette_color("accent", Color("#ffd166"))
	var top_col := _palette_color("secondary", Color("#4cc9f0"))

	# A Hunyuan3D GLB building when licensed + present; it sits on the ground and
	# grows (scales up) with level. Otherwise the procedural tapered tower below.
	# A FULLY-BUILT landmark "pops" to its baked-texture variant (<id>_tex.glb) —
	# the textured mesh carries its own albedo, so it is NOT re-painted; a
	# shape-only mesh still gets the tinted material.
	var lid := "landmark_" + id
	var fully_built: bool = level >= def.max_level
	var h := 1.1 + 0.18 * float(level)
	var textured := false
	var hero: Node3D = null
	if fully_built:
		hero = HunyuanAssets.instance_textured(lid)
		textured = hero != null
	if hero == null:
		hero = HunyuanAssets.instance(lid)
	if hero != null:
		_fit_landmark(hero, h)
		if not textured:
			CharacterSkins._paint_hero(hero, base_col, top_col, 0.45 + 0.1 * float(level))
		root.add_child(hero)
		_crown_landmark(root, top_col, level, h + 0.1)
		if fully_built:
			_celebrate_landmark(root, top_col, h + 0.1)
		return root

	var tiers := maxi(1, level + 1)   # stage 0 = a single platform; grows with level
	var y := 0.3
	for t in range(tiers):
		var mi := MeshInstance3D.new()
		# High-poly tapered drum tiers — a tower that narrows as it rises.
		var mesh := CylinderMesh.new()
		var base_r := 0.62 - 0.07 * t
		mesh.bottom_radius = base_r
		mesh.top_radius = base_r * 0.86
		mesh.height = 0.5
		mesh.radial_segments = 28
		mesh.rings = 2
		mi.mesh = mesh
		mi.position = Vector3(0, y, 0)
		y += 0.52
		var mat := StandardMaterial3D.new()
		var tier_col := base_col.lerp(top_col, float(t) / float(maxi(1, def.max_level)))
		mat.albedo_color = tier_col
		mat.metallic = 0.55
		mat.metallic_specular = 0.7
		mat.roughness = 0.28
		mat.rim_enabled = true
		mat.rim = 0.4
		mat.emission_enabled = true
		mat.emission = tier_col
		mat.emission_energy_multiplier = 0.4 + 0.14 * t
		mi.material_override = mat
		root.add_child(mi)
	# A glowing finial orb crowns the tower (brighter as it grows).
	var finial := MeshInstance3D.new()
	var orb := SphereMesh.new()
	orb.radius = 0.26
	orb.height = 0.52
	orb.radial_segments = 32
	orb.rings = 16
	finial.mesh = orb
	finial.position = Vector3(0, y + 0.1, 0)
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = top_col.lightened(0.2)
	fmat.emission_enabled = true
	fmat.emission = top_col.lightened(0.3)
	fmat.emission_energy_multiplier = 1.6 + 0.25 * level
	finial.material_override = fmat
	root.add_child(finial)
	var lamp := OmniLight3D.new()
	lamp.light_color = top_col
	lamp.light_energy = 0.8 + 0.2 * level
	lamp.omni_range = 4.0
	lamp.position = Vector3(0, y + 0.1, 0)
	root.add_child(lamp)
	return root

# Scale a GLB landmark to `h` units tall, centred in x/z, base sitting on y=0.
func _fit_landmark(node: Node3D, h: float) -> void:
	var box := CharacterSkins._combined_aabb(node)
	if box.size.y <= 0.0001:
		return
	var s := h / box.size.y
	node.scale = Vector3(s, s, s)
	var cx := (box.position.x + box.size.x * 0.5) * s
	var cz := (box.position.z + box.size.z * 0.5) * s
	var min_y := box.position.y * s
	node.position = Vector3(-cx, -min_y, -cz)

# A glowing finial orb + omni light crowning a landmark at height `top_y`.
func _crown_landmark(root: Node3D, top_col: Color, level: int, top_y: float) -> void:
	var finial := MeshInstance3D.new()
	var orb := SphereMesh.new()
	orb.radius = 0.2
	orb.height = 0.4
	orb.radial_segments = 32
	orb.rings = 16
	finial.mesh = orb
	finial.position = Vector3(0, top_y, 0)
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = top_col.lightened(0.2)
	fmat.emission_enabled = true
	fmat.emission = top_col.lightened(0.3)
	fmat.emission_energy_multiplier = 1.6 + 0.25 * float(level)
	finial.material_override = fmat
	root.add_child(finial)
	var lamp := OmniLight3D.new()
	lamp.light_color = top_col
	lamp.light_energy = 0.8 + 0.2 * float(level)
	lamp.omni_range = 4.0
	lamp.position = Vector3(0, top_y, 0)
	root.add_child(lamp)

# A fully-built landmark earns a celebratory golden halo + a ring of rising
# sparkles, so "maxed" reads as special even before the baked textures exist.
func _celebrate_landmark(root: Node3D, top_col: Color, top_y: float) -> void:
	var halo := MeshInstance3D.new()
	halo.name = "FullyBuiltHalo"
	var ring := TorusMesh.new()
	ring.inner_radius = 0.34
	ring.outer_radius = 0.42
	ring.rings = 32
	ring.ring_segments = 12
	halo.mesh = ring
	halo.position = Vector3(0, top_y + 0.18, 0)
	halo.rotation_degrees = Vector3(90, 0, 0)
	var hmat := StandardMaterial3D.new()
	var gold := Color("#ffd166")
	hmat.albedo_color = gold
	hmat.emission_enabled = true
	hmat.emission = gold.lightened(0.25)
	hmat.emission_energy_multiplier = 2.4
	halo.material_override = hmat
	root.add_child(halo)

	var fx := GPUParticles3D.new()
	fx.name = "FullyBuiltSparkles"
	fx.amount = 40
	fx.lifetime = 2.2
	fx.position = Vector3(0, top_y * 0.5, 0)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_radius = 0.5
	pm.emission_ring_inner_radius = 0.42
	pm.emission_ring_height = 0.05
	pm.emission_ring_axis = Vector3.UP
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 12.0
	pm.initial_velocity_min = 0.3
	pm.initial_velocity_max = 0.7
	pm.gravity = Vector3(0, -0.15, 0)
	pm.scale_min = 0.03
	pm.scale_max = 0.08
	pm.color = top_col.lightened(0.3)
	fx.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.09, 0.09)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	sm.emission_enabled = true
	sm.emission = gold.lightened(0.3)
	sm.emission_energy_multiplier = 2.0
	sm.albedo_color = Color(1, 1, 1, 0.9)
	qm.material = sm
	fx.draw_pass_1 = qm
	root.add_child(fx)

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
	# Build the player character from the selected (unlocked) skin. Hover is
	# animated in _process so it composes with tile-to-tile movement tweens.
	_token = CharacterSkins.build_token(_state.selected_skin)
	add_child(_token)

func rebuild_token() -> void:
	_drop(_token)
	_ensure_token()
	_place_token(_state.position, false)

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
		# A slight buzz + blip on each hop (the last hop lands with a brighter cue).
		_hop_feedback(s == steps)
		var tw := create_tween()
		tw.tween_property(_token, "position", mid, HOP_SECONDS * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(_token, "position", target, HOP_SECONDS * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		await tw.finished

# Light haptic + procedural blip as the token moves. `landing` uses the brighter
# "land" cue. Vibration is a short pulse (no-op on desktop); both are best-effort.
func _hop_feedback(landing: bool) -> void:
	if _board_audio != null:
		_board_audio.play("land" if landing else "move")
	if Input.has_method("vibrate_handheld"):
		Input.vibrate_handheld(28 if landing else 16)

# ---------------------------------------------------------------------------
# Environment
# ---------------------------------------------------------------------------
func _build_environment() -> void:
	var cam := Camera3D.new()
	cam.name = "BoardCamera"
	cam.fov = 56.0   # slightly tighter lens = a more cinematic compression
	cam.position = Vector3(0, CAM_HEIGHT, CAM_BACK)
	cam.look_at(Vector3(0, 0.6, 0), Vector3.UP)
	# A very gentle far-rim softening only — the whole board must stay readable, so
	# depth-of-field pushes well past the ring and stays subtle (no tilt-shift blur
	# over the tiles themselves).
	var cam_attr := CameraAttributesPractical.new()
	cam_attr.dof_blur_far_enabled = true
	cam_attr.dof_blur_far_distance = 60.0
	cam_attr.dof_blur_far_transition = 20.0
	cam_attr.dof_blur_amount = 0.02
	cam.attributes = cam_attr
	add_child(cam)
	_camera = cam

	var bg := _palette_color("bg", Color("#173a2b"))
	var accent := _palette_color("accent", Color("#ffd166"))
	var secondary := _palette_color("secondary", Color("#4cc9f0"))

	# Key light casts real shadows (the biggest single upgrade to depth/readability).
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -38, 0)
	sun.light_energy = 1.15
	sun.light_color = Color("#fff0cf")
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.shadow_blur = 1.3
	add_child(sun)

	# A cool rim/fill from the far side for dimensional separation (no shadow).
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-16, 142, 0)
	fill.light_energy = 0.4
	fill.light_color = secondary
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# A rich genre-tinted gradient sky (never a flat void).
	sky_mat.sky_top_color = secondary.darkened(0.35)
	sky_mat.sky_horizon_color = accent.lightened(0.22)
	sky_mat.ground_horizon_color = bg.lightened(0.08)
	sky_mat.ground_bottom_color = bg.darkened(0.3)
	sky_mat.sun_angle_max = 28.0
	sky_mat.energy_multiplier = 1.1
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.65
	# Cinematic grade: HDR bloom, ambient occlusion, soft depth fog, punchy tone.
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_bloom = 0.12
	env.glow_hdr_threshold = 1.1          # emissive pops + bursts bloom a touch more
	env.ssao_enabled = true
	env.ssao_radius = 2.2
	env.ssao_intensity = 1.6
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.92
	env.tonemap_white = 4.0
	env.fog_enabled = true
	env.fog_light_color = bg.lightened(0.25)   # neutral, not the yellow accent
	env.fog_density = 0.0022                    # a whisper of depth, not a haze
	env.fog_sky_affect = 0.0                    # keep the sky crisp
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.14
	env.adjustment_contrast = 1.05
	env.adjustment_brightness = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# A glossy tinted ground so the board sits in a place, catching light + shadow.
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(80, 80)
	ground.mesh = plane
	ground.position = Vector3(0, -0.6, 0)
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = bg.lightened(0.04)
	gmat.roughness = 0.55
	gmat.metallic = 0.18
	gmat.metallic_specular = 0.6
	ground.material_override = gmat
	add_child(ground)
	_ground = ground

	# A soft emissive glow disc under the board ties the ring to its ground.
	var halo := MeshInstance3D.new()
	halo.name = "Halo"
	var disc := CylinderMesh.new()
	disc.top_radius = TILE_RADIUS + 3.2
	disc.bottom_radius = TILE_RADIUS + 3.2
	disc.height = 0.04
	halo.mesh = disc
	halo.position = Vector3(0, -0.55, 0)
	var hmat := StandardMaterial3D.new()
	hmat.albedo_color = Color(accent.r, accent.g, accent.b, 0.22)
	hmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	hmat.emission_enabled = true
	hmat.emission = accent
	hmat.emission_energy_multiplier = 0.6
	halo.material_override = hmat
	add_child(halo)

	# Glossy reflections for the metallic tiles/landmarks (mobile-renderer friendly;
	# baked once since the board layout is static).
	var probe := ReflectionProbe.new()
	probe.name = "BoardReflection"
	probe.size = Vector3(TILE_RADIUS * 2.6, 10.0, TILE_RADIUS * 2.6)
	probe.origin_offset = Vector3(0, 2.0, 0)
	probe.position = Vector3(0, 1.0, 0)
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.intensity = 0.8
	probe.max_distance = 60.0
	add_child(probe)

	# Ambient drifting motes over the board — fine light specks for atmosphere.
	var motes := GPUParticles3D.new()
	motes.name = "BoardMotes"
	motes.amount = 90
	motes.lifetime = 6.0
	motes.preprocess = 3.0
	motes.visibility_aabb = AABB(Vector3(-TILE_RADIUS - 4, -1, -TILE_RADIUS - 4),
		Vector3((TILE_RADIUS + 4) * 2, 10, (TILE_RADIUS + 4) * 2))
	var mpm := ParticleProcessMaterial.new()
	mpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mpm.emission_box_extents = Vector3(TILE_RADIUS + 3, 3.5, TILE_RADIUS + 3)
	mpm.direction = Vector3(0, 1, 0)
	mpm.spread = 25.0
	mpm.gravity = Vector3(0, 0.15, 0)
	mpm.initial_velocity_min = 0.1
	mpm.initial_velocity_max = 0.35
	mpm.scale_min = 0.4
	mpm.scale_max = 1.1
	mpm.color = accent.lightened(0.3)
	motes.process_material = mpm
	var spark := SphereMesh.new()
	spark.radius = 0.035
	spark.height = 0.07
	spark.radial_segments = 6
	spark.rings = 3
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = accent.lightened(0.4)
	smat.emission_enabled = true
	smat.emission = accent.lightened(0.4)
	smat.emission_energy_multiplier = 1.6
	smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark.material = smat
	motes.draw_pass_1 = spark
	motes.position = Vector3(0, 0.5, 0)
	add_child(motes)

	# Physics floor the 3D dice land on (invisible static collider at the tile top).
	var floor_body := StaticBody3D.new()
	floor_body.name = "DiceFloor"
	floor_body.position = Vector3(0, -0.5, 0)
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(40, 1.0, 40)
	floor_col.shape = floor_box
	floor_body.add_child(floor_col)
	add_child(floor_body)

func _palette_color(key: String, fallback: Color) -> Color:
	# Genre theme drives the look; the board's own palette is a fallback.
	if not _theme.is_empty() and _theme.has(key):
		return Color(String(_theme[key]))
	if _board != null and _board.palette.has(key):
		return Color(String(_board.palette[key]))
	return fallback

# ---------------------------------------------------------------------------
# Motion — follow camera, traveling tile wave, waveform ring, floating notes
# ---------------------------------------------------------------------------
func _animate_camera(delta: float) -> void:
	if _camera == null:
		return
	var token_xz := Vector3.ZERO
	if _token != null:
		token_xz = Vector3(_token.position.x, 0.0, _token.position.z)
	# Ease the focus toward the token but keep it near the board centre so the
	# whole board stays framed (follow + overview).
	_cam_focus = _cam_focus.lerp(token_xz * 0.5, clampf(delta * 1.8, 0.0, 1.0))
	var swayx := sin(_time * 0.2) * 2.2
	var desired := Vector3(swayx + _cam_focus.x * 0.6, CAM_HEIGHT, CAM_BACK + _cam_focus.z * 0.4)
	_camera.position = _camera.position.lerp(desired, clampf(delta * 2.0, 0.0, 1.0))
	_camera.look_at(Vector3(_cam_focus.x * 0.6, 0.6, _cam_focus.z * 0.4), Vector3.UP)

func _animate_tiles(t: float) -> void:
	# A gentle vertical wave traveling around the ring + a genre-tempo pulse.
	var hz: float = float(_theme.get("pulse_hz", 1.5))
	var count := _tile_nodes.size()
	for i in range(count):
		var tile: Node3D = _tile_nodes[i]
		if tile == null:
			continue
		var phase := (float(i) / maxf(1.0, float(count))) * TAU
		tile.position.y = sin(t * 2.2 + phase * 3.0) * 0.07
	# Token hover (composes with movement tweens — only the mesh child bobs) + a
	# slowly orbiting halo ring.
	if _token != null:
		var mesh := _token.get_node_or_null("SkinMesh")
		if mesh != null:
			(mesh as Node3D).position.y = sin(t * 2.0) * 0.14 + 0.14
		var ring := _token.get_node_or_null("SkinRing")
		if ring != null:
			(ring as Node3D).rotation.y = t * 1.4

func _build_waveform() -> void:
	_wave_mesh = ImmediateMesh.new()
	var mi := MeshInstance3D.new()
	mi.name = "WaveformRing"
	mi.mesh = _wave_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.emission_enabled = true
	mat.emission_energy_multiplier = 1.2
	mi.material_override = mat
	add_child(mi)
	_wave_node = mi

func _update_waveform(t: float) -> void:
	if _wave_mesh == null:
		return
	var col := _palette_color("wave", Color("#80ffd1"))
	var n := 96
	var r := TILE_RADIUS + 2.4
	_wave_mesh.clear_surfaces()
	_wave_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in range(n + 1):
		var a := (float(i) / float(n)) * TAU
		var h := 0.42 * sin(a * 6.0 + t * 3.0) + 0.22 * sin(a * 11.0 - t * 2.0)
		_wave_mesh.surface_set_color(col)
		_wave_mesh.surface_add_vertex(Vector3(cos(a) * r, 0.25 + h, sin(a) * r))
	_wave_mesh.surface_end()

func _build_notes() -> void:
	_notes_root = Node3D.new()
	_notes_root.name = "FloatingNotes"
	add_child(_notes_root)
	var glyphs := ["♪", "♫", "♩", "♬"]
	var col := _palette_color("accent", Color("#ffd166"))
	for i in range(14):
		var lbl := Label3D.new()
		lbl.text = glyphs[i % glyphs.size()]
		lbl.font_size = 64
		lbl.pixel_size = 0.01
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.modulate = col.lightened(0.2)
		lbl.outline_size = 4
		var ang := randf() * TAU
		var rad := randf_range(1.0, TILE_RADIUS + 3.0)
		lbl.position = Vector3(cos(ang) * rad, randf_range(0.5, 4.0), sin(ang) * rad)
		_notes_root.add_child(lbl)
		_notes.append({"node": lbl, "speed": randf_range(0.4, 1.1), "sway": randf_range(0.5, 1.5), "phase": randf() * TAU})

func _animate_notes(delta: float) -> void:
	for n in _notes:
		var lbl: Label3D = n["node"]
		if lbl == null:
			continue
		lbl.position.y += float(n["speed"]) * delta
		lbl.position.x += sin(_time * float(n["sway"]) + float(n["phase"])) * delta * 0.4
		if lbl.position.y > 6.5:
			lbl.position.y = 0.3
			var ang := randf() * TAU
			var rad := randf_range(1.0, TILE_RADIUS + 3.0)
			lbl.position.x = cos(ang) * rad
			lbl.position.z = sin(ang) * rad

# ---------------------------------------------------------------------------
# 3D physics dice — real dice tumble + settle; the top faces drive movement
# ---------------------------------------------------------------------------
func _die_faces() -> Array:
	# local face direction -> pip value, drawn from the equipped dice type (the 6
	# values are listed in exactly this face order in DiceTypes).
	var did: String = _state.selected_dice if _state != null else DiceTypes.DEFAULT_ID
	var v: Array = DiceTypes.faces_for(did)
	return [
		{"dir": Vector3(0, 1, 0), "v": int(v[0]), "rot": Vector3(-90, 0, 0)},
		{"dir": Vector3(0, -1, 0), "v": int(v[1]), "rot": Vector3(90, 0, 0)},
		{"dir": Vector3(1, 0, 0), "v": int(v[2]), "rot": Vector3(0, 90, 0)},
		{"dir": Vector3(-1, 0, 0), "v": int(v[3]), "rot": Vector3(0, -90, 0)},
		{"dir": Vector3(0, 0, 1), "v": int(v[4]), "rot": Vector3(0, 0, 0)},
		{"dir": Vector3(0, 0, -1), "v": int(v[5]), "rot": Vector3(0, 180, 0)},
	]

func _make_die() -> RigidBody3D:
	var body := RigidBody3D.new()
	body.mass = 1.0
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.55, 0.55, 0.55)
	mesh.mesh = box
	var mat := StandardMaterial3D.new()
	var did: String = _state.selected_dice if _state != null else DiceTypes.DEFAULT_ID
	mat.albedo_color = DiceTypes.color_for(did)
	mat.roughness = 0.16
	mat.metallic = 0.15
	mat.metallic_specular = 0.75
	mat.clearcoat_enabled = true
	mat.clearcoat = 0.8
	mat.clearcoat_roughness = 0.1
	mat.rim_enabled = true
	mat.rim = 0.3
	mesh.material_override = mat
	body.add_child(mesh)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.55, 0.55, 0.55)
	col.shape = shape
	body.add_child(col)
	var accent := _palette_color("accent", Color("#ec4899"))
	for face in _die_faces():
		var lbl := Label3D.new()
		lbl.text = str(face["v"])
		lbl.font_size = 96
		lbl.pixel_size = 0.0028
		lbl.modulate = accent.darkened(0.2)
		lbl.position = (face["dir"] as Vector3) * 0.281
		lbl.rotation_degrees = face["rot"]
		mesh.add_child(lbl)
	return body

func _die_top_value(body: RigidBody3D) -> int:
	var basis := body.global_transform.basis
	var best_y := -INF
	var val := 1
	for face in _die_faces():
		var world_dir: Vector3 = basis * (face["dir"] as Vector3)
		if world_dir.y > best_y:
			best_y = world_dir.y
			val = int(face["v"])
	return val

# Roll real dice. In-tree: spawn RigidBody dice, tumble, settle, read top faces.
# Headless: fall back to the deterministic roller so logic stays testable.
func _roll_dice_3d(count: int = 2) -> Array:
	if not is_inside_tree():
		# Deterministic fallback for headless/offline: sample `count` values from the
		# equipped dice type's faces (seeded by the board + roll nonce).
		var faces: Array = DiceTypes.faces_for(_state.selected_dice)
		var out: Array = []
		var h: int = (_board.generation_seed * 1103515245 + _state.roll_nonce * 12345 + 1013904223)
		for i in range(count):
			h = (h * 1103515245 + 12345) & 0x7fffffff
			out.append(int(faces[h % faces.size()]))
		return out
	var dice: Array = []
	for i in range(count):
		var d := _make_die()
		d.position = Vector3(-0.8 + i * 1.6, 6.5, 0.0)
		add_child(d)
		d.linear_velocity = Vector3(randf_range(-1.5, 1.5), 0.0, randf_range(-1.5, 1.5))
		d.angular_velocity = Vector3(randf_range(-14, 14), randf_range(-14, 14), randf_range(-14, 14))
		dice.append(d)
	await get_tree().create_timer(1.7).timeout   # tumble + settle under gravity
	var vals: Array = []
	for d in dice:
		vals.append(_die_top_value(d))
	await get_tree().create_timer(0.7).timeout   # linger so the player reads them
	for d in dice:
		_drop(d)
	return vals

# Auto-unlock any skins earned by the latest progress and announce new ones.
func _refresh_unlocks() -> void:
	var gained := CharacterSkins.refresh(_state)
	var gained_dice := DiceTypes.refresh(_state)
	if gained.is_empty() and gained_dice.is_empty():
		return
	BoardStore.save(_state)
	var msgs: Array = []
	if not gained.is_empty():
		var names := gained.map(func(id): return CharacterSkins.by_id(id).name)
		msgs.append("character %s" % ", ".join(names))
	if not gained_dice.is_empty():
		var dnames := gained_dice.map(func(id): return DiceTypes.by_id(id).name)
		msgs.append("dice %s" % ", ".join(dnames))
	_set_status("Unlocked: %s!" % " · ".join(msgs))

# ---------------------------------------------------------------------------
# HUD
# ---------------------------------------------------------------------------
func _build_hud() -> void:
	_hud = CanvasLayer.new()
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(root)
	_hud_root = root

	var top := VBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 28; top.offset_top = SmSafeArea.top() + 8.0; top.offset_right = -28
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
	_tokens_label = _label("", 34, Color("#80ffd1"))
	res.add_child(_dice_label)
	res.add_child(_coins_label)
	res.add_child(_tokens_label)
	top.add_child(res)
	root.add_child(top)

	_status_label = _label("", 32, Color("#ffffff"))
	_status_label.set_anchors_preset(Control.PRESET_CENTER)
	_status_label.offset_top = -360
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_status_label)

	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 20; bottom.offset_top = -340; bottom.offset_right = -20
	bottom.offset_bottom = -SmSafeArea.bottom()
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.add_theme_constant_override("separation", 16)

	_upgrade_btn = _action_button("Upgrade", Color("#90be6d"))
	_upgrade_btn.visible = false
	_upgrade_btn.pressed.connect(_on_upgrade)
	var up_row := HBoxContainer.new()
	up_row.alignment = BoxContainer.ALIGNMENT_CENTER
	up_row.add_child(_upgrade_btn)
	bottom.add_child(up_row)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 22)
	_play_btn = _action_button("♪  Play Music", Color("#b5179e"), Vector2(360, 132))
	_play_btn.pressed.connect(_on_play_music)
	actions.add_child(_play_btn)
	_roll_btn = _action_button("🎲  Roll", Color("#4cc9f0"), Vector2(320, 132))
	_roll_btn.pressed.connect(_on_roll)
	actions.add_child(_roll_btn)
	bottom.add_child(actions)

	var nav := HBoxContainer.new()
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	nav.add_theme_constant_override("separation", 12)
	# The board is the home/hub — only Character + Settings remain (Library,
	# Rankings and Tour were removed; the catalog is the AI-generated set assigned
	# to each board).
	var char_btn := _nav_button_styled("Character")
	char_btn.pressed.connect(_open_loadout)
	nav.add_child(char_btn)
	var coll_btn := _nav_button_styled("Collection")
	coll_btn.pressed.connect(_open_collection)
	nav.add_child(coll_btn)
	nav.add_child(_nav_button("Settings", GameFlow.State.SETTINGS))
	bottom.add_child(nav)

	root.add_child(bottom)
	add_child(_hud)

func _refresh() -> void:
	if _name_label == null:
		return
	_name_label.text = "%s  ·  World %d  ·  %s" % [_board.name, _board.board_id, _board.genre.capitalize()]
	var frac := _state.completion_fraction()
	_completion_bar.value = frac
	_completion_label.text = "Board %d%% built" % int(round(frac * 100.0))
	_dice_label.text = "🎲 %d" % _state.dice
	_coins_label.text = "🪙 %d" % _state.coins
	if _tokens_label != null:
		_tokens_label.text = "▶ %d/%d" % [_state.play_tokens, BoardState.MAX_PLAY_TOKENS]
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
	# Spend the dice charge up front (authoritative economy), then roll REAL 3D
	# physics dice; their top faces decide how far the token moves.
	if not _state.spend_roll(1):
		_busy = false
		_refresh()
		return
	BoardStore.save(_state)
	_set_status("Rolling…")
	var dcount: int = DiceTypes.count_for(_state.selected_dice)
	var vals := await _roll_dice_3d(dcount)
	var steps := 0
	var parts: Array = []
	for v in vals:
		steps += int(v)
		parts.append(str(int(v)))
	var doubles: bool = vals.size() == 2 and int(vals[0]) == int(vals[1])
	var sum_txt: String = " + ".join(PackedStringArray(parts))
	if parts.size() > 1:
		sum_txt += " = %d" % steps
	_set_status("🎲 %s%s" % [sum_txt, ("  ·  DOUBLES!" if doubles else "")])
	# A big, exciting roll total pops up (gold + huge on doubles).
	_popup_number(str(steps), Color("#ffd166") if doubles else Color("#4cc9f0"), doubles)
	var plan := _state.apply_steps(steps)
	BoardStore.save(_state)
	await _animate_move(int(plan.from), int(plan.to))
	var reward := _state.grant_landing(1)
	BoardStore.save(_state)
	var tile := _state.current_tile()
	# Landing impact: particle burst + tile punch, brighter on a big-value tile.
	var tile_col: Color = TILE_COLORS.get(tile.type, Color("#bdb2ff"))
	var big_tile := tile.type in [BoardModel.T_JACKPOT, BoardModel.T_TREASURE,
		BoardModel.T_CHALLENGE, BoardModel.T_LANDMARK]
	if _token != null:
		_spawn_burst(_token.position, tile_col, big_tile)
	_pop_tile(int(plan.to))
	var msg := "Landed on %s" % tile.type.replace("_", " ")
	if reward.coins > 0:
		msg += "  ·  +%d 🪙" % reward.coins
		_popup_number("+%d 🪙" % reward.coins, Color("#ffd166"), reward.coins >= 1000)
	if reward.dice > 0:
		msg += "  ·  +%d 🎲" % reward.dice
		_popup_number("+%d 🎲" % reward.dice, Color("#4cc9f0"))
	_set_status(msg)
	_refresh_unlocks()
	_busy = false
	# Landing on an Emblade's Challenge square launches a full rhythm challenge that
	# plays one of Emblade's tracks (big coin + dice payout, unlocks its card).
	if tile.type == BoardModel.T_CHALLENGE:
		_refresh()
		_launch_challenge()
		return
	# Landing on an event tile launches its musical mini-game (kind 1/2/3). The
	# board resolves the reward on return (_resolve_returning_event).
	if tile.type == BoardModel.T_EVENT:
		_refresh()
		_launch_event(tile.event_kind)
		return
	_refresh()

# --- play-song token gate ----------------------------------------------------
func _rewarded() -> RewardedAds:
	if _rewarded_ads == null:
		_rewarded_ads = RewardedAds.make_default()
	return _rewarded_ads

# Spend one play-song token to start a song. On success persists + refreshes the
# HUD and returns true. When out of tokens, shows the rewarded-ad refill prompt
# and returns false; if the ad is watched, `retry` restarts the song.
func _try_spend_play_token(retry: Callable) -> bool:
	if _state.spend_play_token():
		BoardStore.save(_state)
		_refresh()
		return true
	_prompt_refill(retry)
	return false

# Out-of-tokens modal: watch a rewarded ad to refill play tokens to the max.
func _prompt_refill(retry: Callable) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 50
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.72)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(scrim)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1a1030")
	sb.set_corner_radius_all(24)
	sb.set_content_margin_all(40)
	panel.add_theme_stylebox_override("panel", sb)
	scrim.add_child(panel)
	var vb := VBoxContainer.new()
	vb.custom_minimum_size = Vector2(620, 0)
	vb.add_theme_constant_override("separation", 20)
	panel.add_child(vb)
	var title := _label("Out of play tokens", 44, Color("#80ffd1"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var sub := _label("Watch a short ad to refill to %d and keep playing songs for dice." % BoardState.MAX_PLAY_TOKENS, 28, Color("#eef0ff"))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(sub)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 20)
	var watch := _action_button("▶ Watch ad", Color("#90be6d"), Vector2(300, 110))
	var cancel := _action_button("Not now", Color("#6c757d"), Vector2(240, 110))
	row.add_child(watch)
	row.add_child(cancel)
	vb.add_child(row)
	add_child(layer)
	cancel.pressed.connect(func() -> void: layer.queue_free())
	watch.pressed.connect(_on_watch_ad.bind(layer, watch, cancel, retry))

# Rewarded-ad flow for the refill prompt: show the ad, and only on an earned
# result refill the tokens, persist, and retry the song the player was starting.
func _on_watch_ad(layer: CanvasLayer, watch: Button, cancel: Button, retry: Callable) -> void:
	watch.disabled = true
	cancel.disabled = true
	var r: RewardedAds.RewardResult = await _rewarded().show_rewarded()
	if r != null and r.earned:
		_state.refill_play_tokens()
		BoardStore.save(_state)
		_refresh()
		layer.queue_free()
		retry.call()
	else:
		layer.queue_free()
		if r == null or not r.cancelled:
			_set_status("Ad unavailable — try again shortly.")

# Launch an Emblade's Challenge: pick one of Emblade's tracks (deterministically
# from the board seed + roll nonce) and play it as a full HARD rhythm challenge.
# The board resolves the big payout + unlocks the song's card on return.
func _launch_challenge() -> void:
	var pick_seed: int = _board.generation_seed * 131 + _state.roll_nonce
	var song := EmbladeSongs.pick(pick_seed)
	if String(song.id) == "":
		_set_status("No Emblade tracks available yet.")
		return
	# Playing a song for dice spends a play token; out of tokens → ad to refill.
	if not _try_spend_play_token(_launch_challenge):
		return
	_set_status("★ EMBLADE'S CHALLENGE — %s" % String(song.title))
	GameFlow.start_tour_gig({
		"return_to": GameFlow.State.WORLD_BOARD,
		"board_gig": true,
		"emblade_challenge": true,
		"song_id": String(song.id),
		"song_title": String(song.title),
	})
	GameFlow.pending_song_id = String(song.id)
	GameFlow.pending_difficulty = "hard"
	GameFlow.pending_clip_ms = 0            # challenge = the FULL Emblade track
	GameFlow.to_state(GameFlow.State.PLAYING)

# Launch the event mini-game for a tile's kind; the board is the return target.
func _launch_event(kind: int) -> void:
	GameFlow.start_board_event(maxi(1, kind), GameFlow.State.WORLD_BOARD)
	GameFlow.to_state(GameFlow.State.EVENT_GAME)

# On return from an event, grant its reward (coins/dice) and announce it.
func _resolve_returning_event() -> void:
	var ev: Dictionary = GameFlow.pending_event
	if ev.is_empty():
		return
	var res: Dictionary = ev.get("result", {})
	if res.is_empty():
		GameFlow.clear_board_event()
		return
	var coins := int(res.get("coins", 0))
	var dice := int(res.get("dice", 0))
	_state.coins += coins
	_state.dice += dice
	BoardStore.save(_state)
	var extra := ("  ·  +%d 🎲" % dice) if dice > 0 else ""
	_pending_reward_msg = "Event complete — +%d 🪙%s" % [coins, extra]
	GameFlow.clear_board_event()

func _on_play_music() -> void:
	# Launch a gig that returns here and awards dice on completion. Reuses the
	# existing tour-gig handoff (game.gd marks it played + routes to return_to).
	# Playing a song for dice spends a play token; out of tokens → ad to refill.
	if not _try_spend_play_token(_on_play_music):
		return
	var all_maxed := _state.completion_fraction() >= 1.0
	var final_challenge := all_maxed and not _state.final_challenge_done
	GameFlow.start_tour_gig({
		"return_to": GameFlow.State.WORLD_BOARD,
		"board_gig": true,
		"final_challenge": final_challenge,
	})
	# Play Music = a 60-second Emblade CLIP (a random track; falls back to the
	# bundled fixture if nothing is cached/streamable). The full track is reserved
	# for Emblade's Challenge squares.
	var songs := EmbladeSongs.all()
	GameFlow.pending_song_id = String((songs[randi() % songs.size()] as Dictionary).get("id", "")) if not songs.is_empty() else ""
	GameFlow.pending_difficulty = "easy"
	GameFlow.pending_clip_ms = PLAY_CLIP_MS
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
	_refresh_unlocks()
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
	# Emblade's Challenge: a big coins + dice payout (scaled by the song's length),
	# unlock the song's replayable card, and award a card pack. Resolved here so it
	# persists even if the player closes mid-celebration.
	if bool(gig.get("emblade_challenge", false)):
		var song_id := String(gig.get("song_id", ""))
		var title := String(gig.get("song_title", song_id))
		var dur := float(res.get("duration_s", res.get("audio_length", 150.0)))
		var first_clear := not _state.owns_card(song_id)
		var r := BoardEconomy.emblade_challenge_reward(grade, perfect, combo, dur, first_clear)
		_state.coins += int(r.coins)
		_state.dice += int(r.dice)
		if song_id != "":
			_state.unlock_card(song_id)
		_state.grant_packs(1)
		CharacterSkins.refresh(_state)
		BoardStore.save(_state)
		GameFlow.clear_tour_gig()
		_pending_reward_msg = "★ %s CLEARED (%s) — Emblade card unlocked + 1 card pack!" % [title, grade]
		_pending_popups.append({"text": "+%d 🪙" % int(r.coins), "color": Color("#ffd166"), "big": true})
		_pending_popups.append({"text": "+%d 🎲" % int(r.dice), "color": Color("#4cc9f0"), "big": false})
		return
	# Replaying an owned card from the Collection — tapering coins + dice payout.
	if bool(gig.get("card_replay", false)):
		var cid := String(gig.get("song_id", ""))
		var cdur := float(res.get("duration_s", res.get("audio_length", 120.0)))
		var rr := BoardEconomy.card_replay_reward(_state.card_play_count(cid), cdur)
		_state.coins += int(rr.coins)
		_state.dice += int(rr.dice)
		_state.note_card_play(cid)
		BoardStore.save(_state)
		GameFlow.clear_tour_gig()
		_pending_reward_msg = "Replay reward — +%d 🪙 · +%d 🎲" % [int(rr.coins), int(rr.dice)]
		_pending_popups.append({"text": "+%d 🪙" % int(rr.coins), "color": Color("#ffd166"), "big": false})
		_pending_popups.append({"text": "+%d 🎲" % int(rr.dice), "color": Color("#4cc9f0"), "big": false})
		return
	var award := _state.award_song_dice(grade, perfect, combo, false)
	_pending_reward_msg = "Set complete — +%d 🎲 (%s)" % [int(award.total), grade]
	if bool(gig.get("final_challenge", false)):
		_state.final_challenge_done = true
		if _state.is_complete():
			_pending_reward_msg = "FINAL CHALLENGE CLEARED — board complete!"
	CharacterSkins.refresh(_state)   # a completed board may unlock a character
	BoardStore.save(_state)
	GameFlow.clear_tour_gig()

func _celebrate_completion() -> void:
	_state.mark_complete()
	CharacterSkins.refresh(_state)
	# Completing a board awards a premium card pack (a fistful of new song cards).
	_state.grant_packs(2)
	BoardStore.save(_state)
	_spawn_confetti()
	_popup_number("🎉 COMPLETE!", Color("#ffd166"), true)
	_set_status("🎉 %s COMPLETE! +2 card packs · a new world awaits soon." % _board.name)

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

# ---------------------------------------------------------------------------
# Flashy floating numbers + landing/celebration FX
# ---------------------------------------------------------------------------
# A big, exciting number that bursts in from a punchy over-scale, kicks up, and
# fades — used for roll totals and coin/dice gains. `big` makes it huge + golden
# (jackpots, challenge payouts). Headless-safe: no-ops when not in the tree.
func _popup_number(text: String, color: Color, big := false) -> void:
	if _hud_root == null or not is_inside_tree():
		return
	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.set_anchors_preset(Control.PRESET_CENTER)
	lbl.offset_left = -600; lbl.offset_right = 600
	lbl.offset_top = -210; lbl.offset_bottom = -90
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_size_override("font_size", 170 if big else 112)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	lbl.add_theme_constant_override("outline_size", 18 if big else 12)
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	lbl.add_theme_constant_override("shadow_offset_x", 0)
	lbl.add_theme_constant_override("shadow_offset_y", 8)
	_hud_root.add_child(lbl)
	lbl.pivot_offset = Vector2(600, 60)
	lbl.scale = Vector2(0.2, 0.2)
	lbl.modulate = Color(1, 1, 1, 0)
	var rise := -150.0 if big else -110.0
	var tw := create_tween().set_parallel(true)
	# Springy over-scale pop in.
	tw.tween_property(lbl, "scale", Vector2(1.25, 1.25), 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate", Color(1, 1, 1, 1), 0.12)
	tw.chain().tween_property(lbl, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_SINE)
	# Then float up + fade out.
	var tout := create_tween().set_parallel(true)
	tout.tween_property(lbl, "position:y", lbl.position.y + rise, 0.85).set_delay(0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tout.tween_property(lbl, "modulate", Color(1, 1, 1, 0), 0.5).set_delay(0.8)
	tout.chain().tween_callback(lbl.queue_free)

# A one-shot particle burst at a board world position (landing / reward pop).
func _spawn_burst(world_pos: Vector3, color: Color, big := false) -> void:
	if not is_inside_tree():
		return
	var fx := GPUParticles3D.new()
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.amount = 48 if big else 24
	fx.lifetime = 1.0 if big else 0.7
	fx.position = world_pos + Vector3(0, 0.4, 0)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.2
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 80.0
	pm.initial_velocity_min = 2.0 if big else 1.2
	pm.initial_velocity_max = 5.0 if big else 3.0
	pm.gravity = Vector3(0, -4.0, 0)
	pm.scale_min = 0.08 if big else 0.05
	pm.scale_max = 0.22 if big else 0.13
	pm.color = color.lightened(0.3)
	fx.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.16, 0.16) if big else Vector2(0.1, 0.1)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	sm.emission_enabled = true
	sm.emission = color.lightened(0.3)
	sm.emission_energy_multiplier = 2.2
	sm.albedo_color = Color(1, 1, 1, 0.95)
	qm.material = sm
	fx.draw_pass_1 = qm
	add_child(fx)
	fx.restart()
	fx.emitting = true
	get_tree().create_timer(1.6).timeout.connect(func():
		if is_instance_valid(fx): fx.queue_free())

# A quick scale-punch on a landed tile so the landing reads with impact.
func _pop_tile(index: int) -> void:
	if not is_inside_tree() or index < 0 or index >= _tile_nodes.size():
		return
	var tile: Node3D = _tile_nodes[index]
	if tile == null:
		return
	tile.scale = Vector3(1.35, 1.35, 1.35)
	var tw := create_tween()
	tw.tween_property(tile, "scale", Vector3.ONE, 0.45).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)

# A big celebratory confetti fountain over the whole board (board complete).
func _spawn_confetti() -> void:
	if not is_inside_tree():
		return
	var fx := GPUParticles3D.new()
	fx.one_shot = true
	fx.explosiveness = 0.85
	fx.amount = 220
	fx.lifetime = 3.2
	fx.position = Vector3(0, 6.0, 0)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(TILE_RADIUS, 0.4, TILE_RADIUS)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 55.0
	pm.initial_velocity_min = 1.5
	pm.initial_velocity_max = 4.5
	pm.gravity = Vector3(0, -5.5, 0)
	pm.angular_velocity_min = -360.0
	pm.angular_velocity_max = 360.0
	pm.scale_min = 0.1
	pm.scale_max = 0.24
	pm.color_ramp = _confetti_ramp()
	fx.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.18, 0.12)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.vertex_color_use_as_albedo = true
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	qm.material = sm
	fx.draw_pass_1 = qm
	add_child(fx)
	fx.restart()
	fx.emitting = true
	get_tree().create_timer(4.2).timeout.connect(func():
		if is_instance_valid(fx): fx.queue_free())

func _confetti_ramp() -> GradientTexture1D:
	var g := Gradient.new()
	g.set_color(0, Color("#ff2d95"))
	g.add_point(0.33, Color("#ffd166"))
	g.add_point(0.66, Color("#4cc9f0"))
	g.set_color(1, Color("#80ffd1"))
	var tex := GradientTexture1D.new()
	tex.gradient = g
	return tex

func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

func _action_button(text: String, color: Color, size := Vector2(240, 100)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.add_theme_font_size_override("font_size", 38)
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
	var b := _nav_button_styled(text)
	b.pressed.connect(func(): _go(state))
	return b

func _nav_button_styled(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(176, 80)
	b.add_theme_font_size_override("font_size", 28)
	return b

func _go(state: int) -> void:
	if state == GameFlow.State.LEADERBOARD:
		GameFlow.pending_leaderboard_scope = "global"
	GameFlow.to_state(state)

# Open the loadout menu — choose the character skin AND the dice type. Equipping a
# skin rebuilds the token in place; equipping dice takes effect on the next roll.
func _open_loadout() -> void:
	if _busy:
		return
	var layer := CanvasLayer.new()
	layer.layer = 50
	var menu := LoadoutMenu.new()
	layer.add_child(menu)
	add_child(layer)
	menu.skin_chosen.connect(func(id):
		BoardStore.save(_state)
		rebuild_token()
		_set_status("Character: %s" % CharacterSkins.by_id(id).name))
	menu.dice_chosen.connect(func(id):
		BoardStore.save(_state)
		_set_status("Dice: %s" % DiceTypes.by_id(id).name))
	menu.closed.connect(func(): layer.queue_free())
	menu.open(_state)

# Open the card Collection — view owned cards, open card packs, replay a song for
# a tapering reward. Replays launch the normal song pipeline and resolve on return.
func _open_collection() -> void:
	if _busy:
		return
	var layer := CanvasLayer.new()
	layer.layer = 50
	var menu := CollectionMenu.new()
	layer.add_child(menu)
	add_child(layer)
	menu.packs_opened.connect(func(ids):
		BoardStore.save(_state)
		_refresh()
		if not ids.is_empty():
			_set_status("Opened a pack — %d new card(s)!" % ids.size()))
	menu.replay_requested.connect(_launch_card_replay)
	menu.closed.connect(func(): layer.queue_free())
	menu.open(_state)

# Replay an owned card: play its song again (board gig) for a tapering reward,
# resolved by _resolve_returning_gig's card_replay branch.
func _launch_card_replay(id: String) -> void:
	if id == "":
		return
	# Replaying a song for dice spends a play token; out of tokens → ad to refill.
	if not _try_spend_play_token(_launch_card_replay.bind(id)):
		return
	var title := EmbladeSongs.title_for(id) if id.begins_with("emblade_") else GeneratedCards.title_for(id)
	GameFlow.start_tour_gig({
		"return_to": GameFlow.State.WORLD_BOARD,
		"board_gig": true,
		"card_replay": true,
		"song_id": id,
		"song_title": title,
	})
	GameFlow.pending_song_id = id
	GameFlow.pending_difficulty = "medium"
	GameFlow.pending_clip_ms = PLAY_CLIP_MS   # cards play a 60s clip, not the full track
	GameFlow.to_state(GameFlow.State.PLAYING)
