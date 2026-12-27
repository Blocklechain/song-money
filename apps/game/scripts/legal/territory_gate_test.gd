# TerritoryGate — the Tencent Hunyuan3D license Territory check (EU/UK/SK are
# excluded; the generated Output must not be shown there).
extends TestBase

func test_country_parsed_from_locale() -> void:
	assert_eq(TerritoryGate.country_from_locale("en_GB"), "GB", "underscore locale")
	assert_eq(TerritoryGate.country_from_locale("de-DE"), "DE", "hyphen locale")
	assert_eq(TerritoryGate.country_from_locale("zh_Hant_TW"), "TW", "skips script tag")
	assert_eq(TerritoryGate.country_from_locale("en"), "", "no region → empty")

func test_excluded_regions_block_hunyuan_output() -> void:
	# EU (France, Germany, Slovakia), UK, South Korea → NOT allowed.
	assert_false(TerritoryGate.country_allowed("FR"), "France is EU")
	assert_false(TerritoryGate.country_allowed("DE"), "Germany is EU")
	assert_false(TerritoryGate.country_allowed("SK"), "SK is Slovakia (EU), not South Korea")
	assert_false(TerritoryGate.country_allowed("GB"), "United Kingdom excluded")
	assert_false(TerritoryGate.country_allowed("KR"), "South Korea excluded")

func test_territory_regions_allow_output() -> void:
	assert_true(TerritoryGate.country_allowed("US"), "United States in Territory")
	assert_true(TerritoryGate.country_allowed("JP"), "Japan in Territory")
	assert_true(TerritoryGate.country_allowed("CA"), "Canada in Territory")

func test_unknown_region_fails_closed() -> void:
	assert_false(TerritoryGate.country_allowed(""), "unknown region → excluded (fail closed)")
