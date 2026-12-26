# LockBadge — a small pill showing a song's unlock state (SPEC §8/§10).
#
#   UNLOCKED    — green, the player owns a permanent unlock.
#   FREE UNLOCK — cyan, an active free-unlock campaign covers it (no token).
#   LOCKED      — muted, costs one unlock token.
#
# Pure presentation; composed into song cards + the song-detail screen by the
# build agents. `bind()` is safe to call before the node enters the tree.
class_name LockBadge
extends PanelContainer

var _label: Label = null
var _unlocked: bool = false
var _free_to_unlock: bool = false

func _ready() -> void:
	_ensure_built()
	_apply()

func _ensure_built() -> void:
	if _label != null:
		return
	_label = SmTheme.make_label("", SmTheme.SIZE_SMALL, SmTheme.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	add_child(_label)

# Set the badge from the caller's unlock status.
func bind(unlocked: bool, free_to_unlock: bool = false) -> void:
	_unlocked = unlocked
	_free_to_unlock = free_to_unlock
	_ensure_built()
	_apply()

# Convenience: bind from a CatalogDTO.UnlockStatus.
func bind_status(status) -> void:
	if status == null:
		bind(false, false)
		return
	bind(status.unlocked, status.free_to_unlock)

func _apply() -> void:
	if _label == null:
		return
	var accent: Color
	var text: String
	if _unlocked:
		accent = SmTheme.GREEN
		text = "UNLOCKED"
	elif _free_to_unlock:
		accent = SmTheme.CYAN
		text = "FREE UNLOCK"
	else:
		accent = SmTheme.MUTED
		text = "LOCKED"
	_label.text = text
	_label.add_theme_color_override("font_color", accent)
	add_theme_stylebox_override("panel", SmTheme.pill_style(accent))
