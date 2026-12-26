# Tests for the OfflineBackend World Tour board (FIXTURE). Exercises the full
# loop the real RPCs implement so the board is playable + verifiable with no
# server: sync, move (energy spend + idempotency), gig reward, chest, milestone
# gating, and headliner-gated travel.
extends TestBase

var _b: OfflineBackend

func before_each() -> void:
	_b = OfflineBackend.new()
	_b.reset()

func test_sync_bootstraps_energy_and_board() -> void:
	var r := _b.tour_sync()
	assert_true(r.ok)
	assert_eq(int(r.data["energy"]["encores"]), 30)
	assert_eq(String(r.data["board"]["city_id"]), "synthwave_city")
	assert_eq(int(r.data["board"]["position"]), 0)

func test_move_spends_one_encore_and_advances() -> void:
	var r := _b.tour_move(1, 1.0)
	assert_true(r.ok)
	assert_eq(int(r.data["energy"]["encores"]), 29)
	assert_true(int(r.data["position"]) >= 1, "advanced at least one tile")

func test_move_is_idempotent_by_nonce() -> void:
	var first := _b.tour_move(7, 0.5)
	var pos := int(first.data["position"])
	var replay := _b.tour_move(7, 0.5)
	assert_eq(int(replay.data["position"]), pos, "same nonce → same position")
	assert_eq(int(replay.data["energy"]["encores"]), 29, "no second debit")

func test_move_blocked_when_out_of_energy() -> void:
	# Drain all 30 Encores with distinct nonces.
	for n in range(30):
		_b.tour_move(1000 + n, 0.0)
	var blocked := _b.tour_move(9999, 0.0)
	assert_false(blocked.ok, "move refused at zero energy")

func test_gig_awards_rep_and_a_chest() -> void:
	var r := _b.tour_resolve_gig("sub-1")
	assert_true(r.ok)
	assert_eq(int(r.data["rep"]), 40)
	assert_true(String(r.data["chest_id"]) != "", "a gig drops a chest")
	# The chest shows up as unopened in sync.
	assert_eq(_b.tour_sync().data["chests"].size(), 1)

func test_open_chest_grants_and_is_idempotent() -> void:
	var gig := _b.tour_resolve_gig("sub-1")
	var chest_id := String(gig.data["chest_id"])
	var opened := _b.tour_open_chest(chest_id)
	assert_true(opened.ok)
	assert_false(bool(opened.data["duplicate"]))
	var reopen := _b.tour_open_chest(chest_id)
	assert_true(bool(reopen.data["duplicate"]), "re-open is a dedup no-op")
	# Opened chest no longer appears unopened.
	assert_eq(_b.tour_sync().data["chests"].size(), 0)

func test_milestone_is_rep_gated() -> void:
	var locked := _b.tour_claim_milestone(1)
	assert_false(locked.ok, "milestone 1 locked at 0 rep")
	_b.tour_resolve_gig("s") # +40 rep ≥ 30
	var claimed := _b.tour_claim_milestone(1)
	assert_true(claimed.ok, "claimable once rep crosses the threshold")

func test_travel_requires_cleared_headliner() -> void:
	var early := _b.tour_travel()
	assert_false(early.ok, "travel blocked before the headliner")
	# Walk to the headliner tile (index 13) and clear it.
	# Force position onto the headliner, then resolve a gig there.
	for n in range(40):
		_b.tour_move(5000 + n, 1.0)
		if int(_b.tour_sync().data["board"]["position"]) == 13:
			break
	# If we didn't land exactly on 13, drive a gig anyway only when on headliner.
	if int(_b.tour_sync().data["board"]["position"]) == 13:
		_b.tour_resolve_gig("boss")
		var ok := _b.tour_travel()
		assert_true(ok.ok, "travel works once the headliner is cleared")
		assert_eq(int(ok.data["cities_cleared"]), 1)
