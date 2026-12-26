# EconomyService (autoload `Economy`) — the typed, UI-facing facade over the
# token economy (SPEC §10): the wallet, song unlocks, the IAP store, and the
# StoreProvider seam.
#
# Server-authoritative: this service only CACHES the last wallet the server
# returned and re-fetches it after any operation; it never computes a balance or
# trusts a client success flag (SPEC §10). The cached wallet is a presentational
# convenience, refreshed from `ApiClient` which is the only thing that talks to
# the server (or the labelled OFFLINE/FIXTURE backend in headless/offline dev).
#
# No `class_name` (collides with the autoload global `Economy`). Access as `Economy`.
extends Node

signal wallet_changed(wallet)         # WalletDTO.Wallet
signal unlock_changed(song_id, unlocked)
signal store_loaded(catalog)          # StoreDTO.Catalog
signal purchase_completed(result)     # StoreDTO.ValidateResult

var _provider: StoreProvider = null
var _bridge: StoreKitBridge = null   # real async StoreKit storefront (device)
var _wallet = null          # WalletDTO.Wallet (cached)
var _store = null           # StoreDTO.Catalog (cached)
var _unlocked: Dictionary = {}  # song_id -> true (presentational cache)

func _ready() -> void:
	_ensure_provider()

# Pick the IAP provider lazily (autoload _ready does not fire under the headless
# `--script` test runner, so never rely on it for init): real StoreKit on iOS
# (stub until the plugin is wired), the clearly-labelled DEV/sandbox adapter
# everywhere else. Never a silent mock in production — AppleStoreProvider
# .is_available() stays false until StoreKit is actually present.
func _ensure_provider() -> void:
	if _provider != null:
		return
	if OS.has_feature("ios"):
		_provider = StoreProvider.AppleStoreProvider.new()
	else:
		_provider = StoreProvider.DevStoreProvider.new()
	print("[Economy] IAP provider=%s available=%s" % [_provider.provider_name(), _provider.is_available()])

# ---------------------------------------------------------------------------
# Provider seam
# ---------------------------------------------------------------------------
func provider() -> StoreProvider:
	_ensure_provider()
	return _provider

# Swap the provider (tests / platform wiring).
func set_provider(p: StoreProvider) -> void:
	_provider = p

# The real async StoreKit storefront, chosen by platform: AppleStoreKitBridge on
# iOS (the production path), the labelled DevStoreKitBridge elsewhere. Lazy, for
# the same reason _ensure_provider is (no autoload _ready under the test runner).
func _ensure_bridge() -> void:
	if _bridge == null:
		_bridge = StoreKitBridge.create()

# True ONLY when the real native StoreKit path is present and usable — i.e. on a
# device whose `SongMoneyStoreKit` plugin is wired. Never true for the dev
# adapter, so local/headless dev always takes the clearly-labelled sandbox path
# and never a silent production mock (SPEC §10).
func _storekit_ready() -> bool:
	_ensure_bridge()
	return _bridge != null and _bridge.provider_name() == "apple-storekit" and _bridge.is_available()

# Whether a purchase can actually be STARTED right now (used to enable/disable the
# Buy button): the real StoreKit path on device, or the labelled dev/sandbox
# provider in local dev. The SERVER still decides every grant (SPEC §10) — this
# only gates the purchase entry point so the UI never implies a buy it can't make.
func can_purchase() -> bool:
	if _storekit_ready():
		return true
	_ensure_provider()
	return _provider != null and _provider.is_available()

# ---------------------------------------------------------------------------
# Wallet
# ---------------------------------------------------------------------------
func cached_wallet():
	return _wallet

func refresh_wallet():
	var res: ApiResult = await Api.get_wallet()
	return _ingest_wallet(res)

# Parse an /wallet ApiResult into a WalletDTO.Wallet, caching + emitting on ok.
# PURE enough to unit-test with a crafted ApiResult.
func _ingest_wallet(res: ApiResult):
	if res == null or not res.ok:
		return null
	_wallet = WalletDTO.Wallet.from_dict(res.data)
	_sync_unlock_cache_from_balance()
	wallet_changed.emit(_wallet)
	return _wallet

func _sync_unlock_cache_from_balance() -> void:
	# Nothing to sync from a wallet alone; unlock cache is driven by unlock calls
	# and the catalog. Left as a seam for the build agents.
	pass

func unlock_token_total() -> int:
	if _wallet == null or _wallet.unlock == null:
		return 0
	return _wallet.unlock.total

# ---------------------------------------------------------------------------
# Unlocks (SPEC §10) — spend one unlock token; permanent; idempotent.
# ---------------------------------------------------------------------------
func is_unlocked(song_id: String) -> bool:
	return _unlocked.has(song_id)

func unlock(song_id: String):
	var res: ApiResult = await Api.unlock_song(song_id)
	return _ingest_unlock(res)

# Parse a /unlocks ApiResult into an EconomyDTO.UnlockResult, update caches.
func _ingest_unlock(res: ApiResult):
	if res == null or not res.ok:
		return null
	var ur = EconomyDTO.UnlockResult.from_dict(res.data)
	if ur.unlocked:
		_unlocked[ur.song_id] = true
		# Fold the authoritative post-unlock balance into the cached wallet.
		if _wallet != null and ur.unlock_balance != null:
			_wallet.unlock = ur.unlock_balance
			wallet_changed.emit(_wallet)
		unlock_changed.emit(ur.song_id, true)
	return ur

# ---------------------------------------------------------------------------
# Store + IAP purchase (SPEC §10)
# ---------------------------------------------------------------------------
func cached_store():
	return _store

func load_store():
	var res: ApiResult = await Api.get_store_products()
	if res == null or not res.ok:
		return null
	_store = StoreDTO.StoreCatalog.from_dict(res.data)
	store_loaded.emit(_store)
	return _store

# Begin + verify a purchase through the StoreProvider seam (SPEC §10). Returns a
# StoreDTO.ValidateResult on a server-verified outcome, or null when the provider
# could not start (unavailable / cancelled / dev-offline). The SERVER decides the
# result — this never fabricates a grant.
func purchase(product):
	# Real StoreKit path — present and selected on device (SPEC §10). Async; the
	# native plugin returns a signed receipt, the SERVER verifies it. Never a mock.
	if _storekit_ready():
		return await _purchase_via_storekit(product)
	# Local dev/sandbox path through the synchronous StoreProvider seam.
	_ensure_provider()
	if _provider == null or not _provider.is_available():
		push_warning("[Economy] purchase: no available IAP provider")
		return null
	var intent: StoreProvider.PurchaseIntent = _provider.begin_purchase(product)
	if not intent.ok:
		if not intent.cancelled:
			push_warning("[Economy] purchase intent failed: %s" % intent.error)
		return null
	# Hand the receipt to the server for verification (refused in offline mode).
	return await _verify(intent.request_body)

# Drive a real StoreKit purchase through the async bridge, then hand the signed
# transaction to the server for verification. The client never grants anything —
# a cancel/failure/unverifiable outcome returns null, never a fake success.
func _purchase_via_storekit(product):
	if product == null:
		return null
	var apple_id := str(product.apple_product_id)
	var res: StoreKitBridge.PurchaseResult = await _bridge.purchase(apple_id)
	if res == null or not res.ok:
		if res != null and not res.cancelled:
			push_warning("[Economy] StoreKit purchase failed: %s" % res.error)
		return null
	return await _verify(res.transaction.to_validate_body())

# POST the receipt to the server and fold the authoritative result in. The server
# is the sole authority for the grant and the resulting wallet (SPEC §10).
func _verify(request_body: Dictionary):
	var res: ApiResult = await Api.validate_purchase(request_body)
	if res == null or not res.ok:
		return null
	var vr = StoreDTO.ValidateResult.from_dict(res.data)
	if vr.has_wallet:
		_wallet = vr.wallet
		wallet_changed.emit(_wallet)
	purchase_completed.emit(vr)
	return vr
