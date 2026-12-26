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
var _move_nonce: int = 0
var _busy := false

# HUD refs
var _hud: CanvasLayer = null
var _city_label: Label = null
var _rep_bar: ProgressBar = null
var _rep_label: Label = null
var _energy_label: Label = null
var _roll_btn: Button = null
var _gig_btn: Button = null
var _status_label: Label = null

func _ready() -> void:
	_build_environment()
	_build_hud()
	_refresh()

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
	for i in range(count):
		var tile := city.tile_at(i)
		var node := _make_tile(i, count, tile.type)
		add_child(node)
		_tile_nodes.append(node)
	_ensure_avatar()
	_place_avatar(board.position, false)
	_update_hud()

func _clear_tiles() -> void:
	for n in _tile_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_tile_nodes.clear()

func _tile_position(index: int, count: int) -> Vector3:
	var ang := (float(index) / float(count)) * TAU
	return Vector3(cos(ang) * TILE_RADIUS, 0.0, sin(ang) * TILE_RADIUS)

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
	mat.albedo_color = col
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 1.4 if type == "headliner" else 0.6
	mi.material_override = mat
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
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#ffffff")
	mat.emission_enabled = true
	mat.emission = Color("#06b6d4")
	mat.emission_energy_multiplier = 1.6
	mi.material_override = mat
	_avatar.add_child(mi)
	add_child(_avatar)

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
	add_child(cam)
	_camera = cam

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	sun.light_energy = 0.9
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	var bg := Color("#0b0121")
	if _city != null:
		var pal: Dictionary = _city.theme.get("palette", {})
		if pal.has("bg"):
			bg = Color(String(pal["bg"]))
	env.background_color = bg
	env.ambient_light_color = Color("#3b2a66")
	env.ambient_light_energy = 0.6
	env.glow_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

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

	var bottom := HBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 24; bottom.offset_top = -140; bottom.offset_right = -24; bottom.offset_bottom = -40
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	_roll_btn = Button.new()
	_roll_btn.text = "Drop the Needle"
	_roll_btn.custom_minimum_size = Vector2(260, 90)
	_roll_btn.pressed.connect(_on_roll)
	bottom.add_child(_roll_btn)
	_gig_btn = Button.new()
	_gig_btn.text = "Play Gig"
	_gig_btn.custom_minimum_size = Vector2(200, 90)
	_gig_btn.visible = false
	_gig_btn.pressed.connect(_on_play_gig)
	bottom.add_child(_gig_btn)
	root.add_child(bottom)

	_status_label = Label.new()
	_status_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_status_label.offset_top = -170
	root.add_child(_status_label)

	add_child(_hud)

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

func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = msg

# ---------------------------------------------------------------------------
# Network flow
# ---------------------------------------------------------------------------

func _refresh() -> void:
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
	_move_nonce += 1
	var res := await Api.tour_move(_move_nonce, 1.0)
	_busy = false
	if not res.ok:
		_set_status("Out of Encores — they recharge over time.")
		_update_hud()
		return
	var pos := DtoUtil.i(res.data, "position", _board.position)
	_board.position = pos
	_energy = TourModels.Energy.parse(DtoUtil.obj(res.data, "energy"))
	_place_avatar(pos, true)
	var landed := _city.tile_at(pos).type
	_set_status("Landed on %s" % landed)
	_update_hud()

# Gig integration lands in Phase C; for now surface the intent.
func _on_play_gig() -> void:
	_set_status("Gig integration arrives in Phase C.")
