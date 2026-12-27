# BoardStore — local persistence for the board game (World Board §20 client side).
#
# Saves/loads BoardState to user:// so progress survives the gig round-trip (board
# → rhythm game → board) and app restarts. The SERVER stays authoritative for
# persistent economy once online; this is the offline/optimistic cache + the seam
# a future server-sync layer plugs into. Board 1 (Melody Meadow) is the default
# board until the multi-board selector lands.
class_name BoardStore
extends RefCounted

const SAVE_PATH := "user://board_state.json"

# Load the saved board state, or a fresh new-player state on Board 1.
static func load_or_new() -> BoardState:
	var board := _board_for(1)
	if FileAccess.file_exists(SAVE_PATH):
		var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
		if f != null:
			var txt := f.get_as_text()
			f.close()
			var parsed = JSON.parse_string(txt)
			if parsed is Dictionary:
				board = _board_for(int(parsed.get("board_id", 1)))
				return BoardState.from_dict(parsed, board)
	return BoardState.new_player(board)

static func save(state: BoardState) -> void:
	if state == null:
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(state.to_dict()))
		f.close()

# Resolve a board definition by id. Only Board 1 is hand-authored today; others
# will come from the data-driven generator / backend as the 1,000-board system
# lands. Falls back to Board 1 so the game is always playable.
static func _board_for(board_id: int) -> BoardModel.Board:
	return BoardModel.melody_meadow()
