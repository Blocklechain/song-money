# SmSafeArea — device safe-area insets so UI never sits under the notch / front
# camera / Dynamic Island (top) or the home indicator (bottom). Uses the OS-
# reported safe area when it is inset from the window; otherwise a sensible
# touch-device default, and a small margin on desktop. Pure/static.
class_name SmSafeArea
extends RefCounted

# Extra breathing room added on top of the raw OS inset.
const TOP_PAD := 12.0
const BOTTOM_PAD := 10.0

static func _safe() -> Rect2i:
	return DisplayServer.get_display_safe_area()

static func _win() -> Vector2i:
	return DisplayServer.window_get_size()

# Pixels to reserve at the TOP so content clears the camera/notch.
static func top() -> float:
	var inset := float(_safe().position.y)
	if inset > 1.0:
		return inset + TOP_PAD
	return 54.0 if _is_touch() else 18.0

# Pixels to reserve at the BOTTOM (home indicator).
static func bottom() -> float:
	var safe := _safe()
	var below := float(_win().y - (safe.position.y + safe.size.y))
	if below > 1.0:
		return below + BOTTOM_PAD
	return 24.0 if _is_touch() else 12.0

static func _is_touch() -> bool:
	return DisplayServer.is_touchscreen_available()
