# ApiConfig — connection config for the song.money REST API client (SPEC §17).
#
# The base URL comes from (in priority order):
#   1. an OS environment variable  SONGMONEY_API_BASE_URL   (CI / dev shells)
#   2. a user-writable override file  user://api_config.json
#   3. a bundled build-time config  res://api_config.build.json  (written by CI at
#      export so a shipped release points at the live catalog — see ios-testflight.yml)
#   4. the LOCAL-DEV default below (http://localhost:8787 — docs/LOCAL_DEV.md)
#
# `offline_mode` makes the client serve BUNDLED FIXTURES instead of hitting the
# network — clearly labelled, intended for headless tests and offline dev only.
# It is NEVER a substitute for real purchase verification: the IAP path is
# refused in offline mode (see ApiClient.validate_purchase).
class_name ApiConfig
extends RefCounted

# Clearly-labelled LOCAL-DEV default (SPEC §25 / docs/LOCAL_DEV.md). Never a
# production URL — a real build injects one via env or the override file.
const DEFAULT_LOCAL_BASE_URL := "http://localhost:8787"

const ENV_BASE_URL := "SONGMONEY_API_BASE_URL"
const ENV_OFFLINE := "SONGMONEY_API_OFFLINE"
# Asset origin for streamed song charts/audio (CDN / R2 in prod). Separate from
# the API host — big binaries stream from object storage, not through the API.
# When unset, the asset origin defaults to the API base_url (single-origin dev).
const ENV_ASSET_BASE_URL := "SONGMONEY_ASSET_BASE_URL"
# Private-R2 mode: a presign endpoint (e.g. a Supabase Edge Function) that trades
# a song id for short-lived signed GET URLs. When set, SongDownloader resolves
# URLs through it instead of building <asset_base>/songs/... directly, so the R2
# bucket can stay private. The token is sent as a bearer + apikey (anon key).
const ENV_ASSET_URL_ENDPOINT := "SONGMONEY_ASSET_URL_ENDPOINT"
const ENV_ASSET_URL_TOKEN := "SONGMONEY_ASSET_URL_TOKEN"
const OVERRIDE_PATH := "user://api_config.json"
# Bundled at export by CI (from the SONGMONEY_API_BASE_URL secret) so a release
# build points at the live catalog. Beats the localhost default; env + the user
# override still win over it.
const BUILD_CONFIG_PATH := "res://api_config.build.json"

# Where the bundled offline fixtures live (ship with the client).
const FIXTURES_DIR := "res://scripts/net/fixtures"

var base_url: String = DEFAULT_LOCAL_BASE_URL
# Asset origin for streamed song assets. Empty → effective_asset_base() falls
# back to base_url. Set from env/override/build config, same precedence as base_url.
var asset_base_url: String = ""
# Private-R2 presign endpoint + its bearer/anon token (empty → direct asset_base).
var asset_url_endpoint: String = ""
var asset_url_token: String = ""
# Serve bundled fixtures instead of the network (labelled; tests/offline only).
var offline_mode: bool = false
# Per-request timeout in seconds.
var timeout_seconds: float = 15.0

# Build the effective config from env, then the override file, then defaults.
static func load_default() -> ApiConfig:
	var cfg := ApiConfig.new()
	# 1. environment
	var env_url := OS.get_environment(ENV_BASE_URL)
	if env_url != "":
		cfg.base_url = env_url
	var env_asset := OS.get_environment(ENV_ASSET_BASE_URL)
	if env_asset != "":
		cfg.asset_base_url = env_asset
	var env_endpoint := OS.get_environment(ENV_ASSET_URL_ENDPOINT)
	if env_endpoint != "":
		cfg.asset_url_endpoint = env_endpoint
	var env_token := OS.get_environment(ENV_ASSET_URL_TOKEN)
	if env_token != "":
		cfg.asset_url_token = env_token
	if OS.get_environment(ENV_OFFLINE) == "1":
		cfg.offline_mode = true
	# 2. user override file (does not override an explicit env var for base_url)
	if FileAccess.file_exists(OVERRIDE_PATH):
		var f := FileAccess.open(OVERRIDE_PATH, FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				if env_url == "" and parsed.has("base_url"):
					cfg.base_url = str(parsed["base_url"])
				if env_asset == "" and parsed.has("asset_base_url"):
					cfg.asset_base_url = str(parsed["asset_base_url"])
				if env_endpoint == "" and parsed.has("asset_url_endpoint"):
					cfg.asset_url_endpoint = str(parsed["asset_url_endpoint"])
				if env_token == "" and parsed.has("asset_url_token"):
					cfg.asset_url_token = str(parsed["asset_url_token"])
				if parsed.has("offline_mode"):
					cfg.offline_mode = bool(parsed["offline_mode"])
				if parsed.has("timeout_seconds"):
					cfg.timeout_seconds = float(parsed["timeout_seconds"])
	# 3. bundled build-time config — only when neither env nor the user override set
	#    a base_url (still the localhost default). How a shipped release reaches the
	#    live catalog.
	if env_url == "" and cfg.base_url == DEFAULT_LOCAL_BASE_URL and FileAccess.file_exists(BUILD_CONFIG_PATH):
		var bf := FileAccess.open(BUILD_CONFIG_PATH, FileAccess.READ)
		if bf != null:
			var bparsed = JSON.parse_string(bf.get_as_text())
			bf.close()
			if bparsed is Dictionary:
				if bparsed.has("base_url"):
					cfg.base_url = str(bparsed["base_url"])
				if bparsed.has("asset_base_url"):
					cfg.asset_base_url = str(bparsed["asset_base_url"])
				if bparsed.has("asset_url_endpoint"):
					cfg.asset_url_endpoint = str(bparsed["asset_url_endpoint"])
				if bparsed.has("asset_url_token"):
					cfg.asset_url_token = str(bparsed["asset_url_token"])
				if bparsed.has("offline_mode"):
					cfg.offline_mode = bool(bparsed["offline_mode"])
				if bparsed.has("timeout_seconds"):
					cfg.timeout_seconds = float(bparsed["timeout_seconds"])
	cfg.base_url = cfg.base_url.rstrip("/")
	cfg.asset_base_url = cfg.asset_base_url.rstrip("/")
	cfg.asset_url_endpoint = cfg.asset_url_endpoint.rstrip("/")
	return cfg

# Absolute URL for an API path (`path` begins with "/").
func url_for(path: String) -> String:
	if not path.begins_with("/"):
		path = "/" + path
	return base_url + path

# The asset origin for streamed song charts/audio — the dedicated asset host when
# configured, else the API base_url (single-origin dev). Never has a trailing slash.
func effective_asset_base() -> String:
	if asset_base_url != "":
		return asset_base_url
	return base_url
