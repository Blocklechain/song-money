# account_api_test.gd — pure unit tests for AccountApi's body builders + response
# readers (SPEC §14/§15, §23). No socket: the network methods are refused offline,
# which we also assert so no account action is ever silently faked.
extends TestBase

func test_deletion_body_includes_reason_only_when_present() -> void:
	assert_eq(AccountApi.deletion_body("rhythmsmith"), {"confirm_username": "rhythmsmith"})
	assert_eq(
		AccountApi.deletion_body("rhythmsmith", "  moving on  "),
		{"confirm_username": "rhythmsmith", "reason": "moving on"},
	)

func test_accept_terms_body_shape() -> void:
	var body := AccountApi.accept_terms_body([{"kind": "terms", "version": "2026-01-01"}])
	assert_true(body.has("acceptances"))
	assert_eq(body["acceptances"].size(), 1)
	assert_eq(body["acceptances"][0]["kind"], "terms")
	assert_eq(body["acceptances"][0]["version"], "2026-01-01")

func test_outstanding_and_current_pairs() -> void:
	var status := {
		"policies": [
			{"kind": "terms", "current_version": "2026-01-01", "accepted": false},
			{"kind": "privacy", "current_version": "2026-01-01", "accepted": true},
		]
	}
	assert_eq(AccountApi.outstanding_terms(status), ["terms"])
	var pairs := AccountApi.current_policy_pairs(status)
	assert_eq(pairs.size(), 2)
	assert_eq(pairs[0], {"kind": "terms", "version": "2026-01-01"})

func test_export_download_url_only_when_ready() -> void:
	assert_eq(AccountApi.export_download_url({"status": "requested", "download_url": null}), "")
	assert_eq(AccountApi.export_download_url({"status": "ready", "download_url": "https://x/y.json"}), "https://x/y.json")
	assert_eq(AccountApi.export_download_url({"status": "expired", "download_url": "https://x/y.json"}), "")

func test_deletion_state_readers() -> void:
	assert_true(AccountApi.can_cancel_deletion({"status": "grace_period"}))
	assert_false(AccountApi.can_cancel_deletion({"status": "purged"}))
	assert_eq(AccountApi.deletion_summary({}), "No deletion scheduled.")
	assert_eq(AccountApi.deletion_summary(null), "No deletion scheduled.")
	assert_true(AccountApi.deletion_summary({"status": "grace_period", "grace_until": "2026-02-01"}).begins_with("Deletion scheduled"))
	assert_eq(AccountApi.deletion_summary({"status": "purged"}), "This account has been deleted.")

func test_network_methods_refused_offline() -> void:
	# Offline refusal returns BEFORE any socket/HTTPRequest, so the node need not
	# be in the tree — this stays a pure, deterministic test.
	Api.set_offline(true)
	var api := AccountApi.new()
	var r = await api.request_deletion("whoever")
	assert_false(r.ok, "deletion refused offline")
	assert_eq(r.code, "offline")
	var e = await api.request_export()
	assert_false(e.ok, "export refused offline")
	api.free()
	Api.set_offline(false)
