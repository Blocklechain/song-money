# api_client_test.gd — exercises the ApiClient (autoload `Api`) in OFFLINE/FIXTURE
# mode plus its pure request/response helpers (SPEC §23). No real socket is used:
# offline calls resolve synchronously (they never suspend), so `await` completes
# within the test call.
extends TestBase

func before_each() -> void:
	Api.set_offline(true)
	Api.offline_backend().reset()
	Api._clear_session()  # clean auth slate for each case

func after_each() -> void:
	Api._clear_session()
	Api.set_offline(false)

# --- pure helpers (no await) -----------------------------------------------
func test_build_query_serialises_and_skips() -> void:
	var qs := Api.build_query({"q": "a b", "unlocked": true, "limit": 20, "cursor": null, "genre": ""})
	# Keys are sorted; null and "" are skipped; bools become true/false; spaces encoded.
	assert_eq(qs, "limit=20&q=a%20b&unlocked=true", "query string built deterministically")

func test_build_query_false_bool() -> void:
	assert_eq(Api.build_query({"free_to_unlock": false}), "free_to_unlock=false")

func test_parse_response_success() -> void:
	var r := Api.parse_response(200, '{"items":[],"nextCursor":null}')
	assert_true(r.ok)
	assert_eq(r.status, 200)
	assert_true(r.data.has("items"))

func test_parse_response_error_envelope() -> void:
	var r := Api.parse_response(422, '{"error":{"code":"unprocessable","message":"insufficient tokens"}}')
	assert_false(r.ok)
	assert_eq(r.code, "unprocessable")
	assert_eq(r.message, "insufficient tokens")

func test_parse_response_empty_body_2xx() -> void:
	var r := Api.parse_response(204, "")
	assert_true(r.ok, "empty 2xx body is still ok")

# --- offline routing (await; never suspends) --------------------------------
func test_offline_catalog_served_from_fixture() -> void:
	var res = await Api.get_catalog({})
	assert_true(res.ok)
	assert_true(res.is_fixture(), "offline catalog is labelled Source.FIXTURE")
	assert_eq(res.data["items"].size(), 3)

func test_offline_catalog_filters_unlocked() -> void:
	# Nothing unlocked yet → the "unlocked only" filter returns no cards.
	var res = await Api.get_catalog({"unlocked": true})
	assert_true(res.ok)
	assert_eq(res.data["items"].size(), 0, "no unlocked songs before any unlock")

func test_wallet_requires_auth() -> void:
	var res = await Api.get_wallet()
	assert_false(res.ok, "wallet needs a session")
	assert_eq(res.code, "unauthorized")

func test_sign_in_then_wallet() -> void:
	assert_false(Api.is_signed_in(), "starts signed out")
	var auth = await Api.sign_in("dev_player", "password12")
	assert_true(auth.ok)
	assert_true(Api.is_signed_in(), "signed in after sign_in")
	assert_eq(Api.current_user().username, "dev_player")
	var w = await Api.get_wallet()
	assert_true(w.ok)
	assert_eq(w.data["unlock"]["total"], 100, "100 free unlock tokens on signup (SPEC §10)")

func test_sign_out_clears_session() -> void:
	await Api.sign_in("dev_player", "password12")
	assert_true(Api.is_signed_in())
	await Api.sign_out()
	assert_false(Api.is_signed_in(), "signed out")

func test_unlock_requires_auth() -> void:
	var res = await Api.unlock_song("11111111-1111-4111-8111-111111111111")
	assert_false(res.ok)
	assert_eq(res.code, "unauthorized")

func test_iap_validate_refused_offline() -> void:
	# A real purchase can only be verified server-side; offline must NOT fake it.
	await Api.sign_in("dev_player", "password12")
	var res = await Api.validate_purchase({
		"platform": "apple", "product_id": "x", "transaction_id": "t", "signed_transaction": "DEV-SANDBOX.x",
	})
	assert_false(res.ok, "IAP verification refused offline")
	assert_eq(res.code, "unprocessable")
	assert_eq(res.source, ApiResult.Source.CLIENT)
