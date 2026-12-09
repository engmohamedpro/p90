extends Node
## Shared offline data access. Compressed datasets are read once and cached in memory.

const COUNTRIES_PATH := "res://data/shared/countries.json.gz"
const MAX_DATA_BYTES := 4 * 1024 * 1024

var _cache: Dictionary = {}
var _quick_match_catalogue: Dictionary = {}


func load_gzip_json(path: String) -> Variant:
	if _cache.has(path):
		return _cache[path]
	if not FileAccess.file_exists(path):
		push_warning("P90 DataManager: dataset not found: " + path)
		return null
	var compressed := FileAccess.get_file_as_bytes(path)
	if compressed.is_empty():
		push_warning("P90 DataManager: dataset is empty: " + path)
		return null
	var decoded := compressed.decompress_dynamic(MAX_DATA_BYTES, FileAccess.COMPRESSION_GZIP)
	if decoded.is_empty():
		push_warning("P90 DataManager: could not decompress dataset: " + path)
		return null
	var parsed: Variant = JSON.parse_string(decoded.get_string_from_utf8())
	if parsed == null:
		push_warning("P90 DataManager: invalid JSON dataset: " + path)
		return null
	_cache[path] = parsed
	return parsed


func get_quick_match_catalogue() -> Dictionary:
	if not _quick_match_catalogue.is_empty():
		return _quick_match_catalogue.duplicate(true)
	var raw: Variant = load_gzip_json(COUNTRIES_PATH)
	if not raw is Array:
		return {"regions": []}
	var regions_by_key: Dictionary = {}
	for country_value in raw:
		if not country_value is Dictionary:
			continue
		var country: Dictionary = country_value
		var region_key := str(country.get("continent", "other")).strip_edges().to_lower()
		if region_key.is_empty():
			region_key = "other"
		if not regions_by_key.has(region_key):
			regions_by_key[region_key] = {
				"id": region_key,
				"name": _region_name(region_key),
				"countries": []
			}
		var leagues: Array = []
		var competitions: Variant = country.get("competitions", [])
		if competitions is Array:
			for competition_value in competitions:
				if not competition_value is Dictionary:
					continue
				var competition: Dictionary = competition_value
				if str(competition.get("type", "")) != "League":
					continue
				leagues.append({
					"id": competition.get("id", ""),
					"name": competition.get("name", ""),
					"type": "League"
				})
		regions_by_key[region_key]["countries"].append({
			"id": country.get("id", ""),
			"name": country.get("name", ""),
			"flag": country.get("flag", ""),
			"leagues": leagues
		})
	var regions: Array = []
	for region_key in regions_by_key.keys():
		regions.append(regions_by_key[region_key])
	regions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("name", "")).casecmp_to(str(b.get("name", ""))) < 0
	)
	_quick_match_catalogue = {"regions": regions}
	return _quick_match_catalogue.duplicate(true)


func clear_cache() -> void:
	_cache.clear()
	_quick_match_catalogue.clear()


func _region_name(key: String) -> Dictionary:
	var names := {
		"europa": {"en": "Europe", "ar": "أوروبا"},
		"afrika": {"en": "Africa", "ar": "أفريقيا"},
		"asien": {"en": "Asia", "ar": "آسيا"},
		"amerika": {"en": "Americas", "ar": "الأمريكتان"},
		"oceania": {"en": "Oceania", "ar": "أوقيانوسيا"},
		"other": {"en": "Other", "ar": "أخرى"}
	}
	return names.get(key, {"en": key.capitalize(), "ar": key.capitalize()})
