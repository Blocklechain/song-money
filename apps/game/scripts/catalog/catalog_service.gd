# CatalogService (autoload `Catalog`) — the typed, UI-facing facade over song
# discovery (SPEC §8): browse/search/filter/sort, song detail, and previews.
#
# Thin over `ApiClient`: it builds the `CatalogQuery` dict, fetches, and parses
# the response into the `CatalogDTO` mirrors so scenes consume typed objects
# (never raw JSON). Trending/popularity is the server's bounded indicator — this
# layer only displays it (SPEC §8). Preview audio is always the artist's
# uploaded master-derived clip (SPEC §13); the client never imports third-party
# audio.
#
# No `class_name` (collides with the autoload global `Catalog`). Access as `Catalog`.
extends Node

signal page_loaded(page)        # CatalogDTO.ListPage
signal detail_loaded(detail)    # CatalogDTO.SongDetail

var _last_page = null  # CatalogDTO.ListPage

# Build a CatalogQuery dict (SPEC §8). Only set keys are sent; booleans become
# the "true"/"false" strings the server expects (ApiClient.build_query handles
# the serialisation). PURE — unit-tested directly.
func build_query(opts: Dictionary) -> Dictionary:
	var q: Dictionary = {}
	for key in ["q", "genre", "difficulty", "artist_id", "campaign_id", "sort", "cursor"]:
		if opts.has(key) and str(opts[key]) != "":
			q[key] = str(opts[key])
	for bkey in ["free_to_unlock", "unlocked"]:
		if opts.has(bkey) and opts[bkey] != null:
			q[bkey] = bool(opts[bkey])
	if opts.has("limit"):
		q["limit"] = clampi(int(opts["limit"]), 1, 50)
	return q

func cached_page():
	return _last_page

# GET /catalog → CatalogDTO.ListPage (or null on error).
func fetch_page(opts: Dictionary = {}):
	var query := build_query(opts)
	var res: ApiResult = await Api.get_catalog(query)
	if res == null or not res.ok:
		return null
	_last_page = CatalogDTO.ListPage.from_dict(res.data)
	page_loaded.emit(_last_page)
	return _last_page

# GET /catalog/:id → CatalogDTO.SongDetail (or null on error).
func fetch_song(song_id: String):
	var res: ApiResult = await Api.get_song(song_id)
	if res == null or not res.ok:
		return null
	var detail = CatalogDTO.SongDetail.from_detail(res.data)
	detail_loaded.emit(detail)
	return detail

# GET /catalog/:id/preview → CatalogDTO.SongPreview (or null on error).
func fetch_preview(song_id: String):
	var res: ApiResult = await Api.get_preview(song_id)
	if res == null or not res.ok:
		return null
	return CatalogDTO.SongPreview.from_dict(res.data)
