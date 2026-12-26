# SongCard — a catalog "song card" (SPEC §8): cover area, title, artist,
# difficulty availability, popularity tier, and unlock status. The whole card is
# tappable (emits `selected`); a small Preview control emits `preview_requested`.
#
# Composed into the discover/catalog grid by the build agents. `bind()` is safe
# before the node enters the tree. Popularity is the server's bounded indicator —
# shown, never computed (SPEC §8).
class_name SongCard
extends Button

signal selected(song_id: String)
signal preview_requested(song_id: String)

var _built: bool = false
var _song = null  # CatalogDTO.Song

var _title: Label = null
var _artist: Label = null
var _meta: Label = null
var _tier: Label = null
var _badge: LockBadge = null
var _preview_btn: Button = null

func _ready() -> void:
	_ensure_built()
	if _song != null:
		_apply()

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	custom_minimum_size = Vector2(0, 220)
	flat = true
	add_theme_stylebox_override("normal", SmTheme.panel_style(SmTheme.VIOLET))
	add_theme_stylebox_override("hover", SmTheme.panel_style(SmTheme.CYAN))
	add_theme_stylebox_override("pressed", SmTheme.panel_style(SmTheme.CYAN))
	pressed.connect(func(): if _song != null: selected.emit(_song.song_id))

	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 20)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)

	# Cover placeholder (album art is the central element — SPEC §3).
	var cover := Panel.new()
	cover.custom_minimum_size = Vector2(150, 150)
	var cover_sb := StyleBoxFlat.new()
	cover_sb.bg_color = SmTheme.PANEL_SOLID
	cover_sb.border_color = Color(SmTheme.VIOLET.r, SmTheme.VIOLET.g, SmTheme.VIOLET.b, 0.5)
	cover_sb.set_border_width_all(1)
	cover_sb.set_corner_radius_all(16)
	cover.add_theme_stylebox_override("panel", cover_sb)
	row.add_child(cover)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 4)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)

	_title = SmTheme.make_label("", SmTheme.SIZE_HEADING, SmTheme.TEXT)
	_artist = SmTheme.make_label("", SmTheme.SIZE_LABEL, SmTheme.MUTED)
	_meta = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED)
	_tier = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MAGENTA)
	col.add_child(_title)
	col.add_child(_artist)
	col.add_child(_meta)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(footer)
	footer.add_child(_tier)
	_badge = LockBadge.new()
	footer.add_child(_badge)
	_preview_btn = SmTheme.make_button("Preview", SmTheme.CYAN, false)
	_preview_btn.pressed.connect(func(): if _song != null: preview_requested.emit(_song.song_id))
	footer.add_child(_preview_btn)

func bind(song) -> void:
	_song = song
	_ensure_built()
	_apply()

func _apply() -> void:
	if _song == null or _title == null:
		return
	_title.text = _song.title
	_artist.text = _song.artist.display_name if _song.artist != null else ""
	var diffs: String = ", ".join(_song.difficulties)
	var dur := ""
	if _song.has_duration:
		var secs := int(_song.duration_ms / 1000.0)
		dur = "  ·  %d:%02d" % [secs / 60, secs % 60]
	_meta.text = "%s%s" % [diffs.to_upper(), dur]
	if _song.popularity != null:
		_tier.text = str(_song.popularity.tier).to_upper()
	_badge.bind_status(_song.unlock)
	_preview_btn.visible = _song.preview_url != ""
