extends Node
## Shared offline catalogue. JSON files are parsed once and cached; teams load only
## when a player opens a selected league. No network requests are made.

const COUNTRIES_PATH := "res://data/shared/countries.min.json"
const COMPETITIONS_PATH := "res://data/shared/competitions.min.json"
const TEAMS_PATH := "res://data/shared/teams.min.json"

var _cache: Dictionary = {}
var _quick_match_catalogue: Dictionary = {}
var _teams_by_competition: Dictionary = {}


func load_json(path: String) -> Variant:
	if _cache.has(path):
		return _cache[path]
	if not FileAccess.file_exists(path):
		push_warning("P90 DataManager: dataset not found: " + path)
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("P90 DataManager: could not open dataset: " + path)
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed == null:
		push_warning("P90 DataManager: invalid JSON dataset: " + path)
		return null
	_cache[path] = parsed
	return parsed


func get_quick_match_catalogue() -> Dictionary:
	if not _quick_match_catalogue.is_empty():
		return _quick_match_catalogue.duplicate(true)

	var countries: Variant = load_json(COUNTRIES_PATH)
	var competitions: Variant = load_json(COMPETITIONS_PATH)
	if not countries is Array or not competitions is Array:
		return {"regions": []}

	var competitions_by_country: Dictionary = {}
	for value in competitions:
		if not value is Dictionary or str(value.get("type", "")) != "League":
			continue
		var country_id := str(value.get("countryId", ""))
		if not competitions_by_country.has(country_id):
			competitions_by_country[country_id] = []
		competitions_by_country[country_id].append({
			"id": str(value.get("id", "")),
			"name": str(value.get("name", "")),
			"type": "League",
			"group": str(value.get("group", ""))
		})

	var regions_by_key: Dictionary = {}
	for value in countries:
		if not value is Dictionary:
			continue
		var country: Dictionary = value
		var region_key := str(country.get("continent", "other")).strip_edges().to_lower()
		if region_key.is_empty():
			region_key = "other"
		if not regions_by_key.has(region_key):
			regions_by_key[region_key] = {
				"id": region_key,
				"name": _region_name(region_key),
				"countries": []
			}
		regions_by_key[region_key]["countries"].append({
			"id": str(country.get("id", "")),
			"name": str(country.get("name", "")),
			"flag": str(country.get("flag", "")),
			"leagues": competitions_by_country.get(str(country.get("id", "")), [])
		})

	var regions: Array = []
	for key in regions_by_key.keys():
		regions.append(regions_by_key[key])
	regions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("id", "")).casecmp_to(str(b.get("id", ""))) < 0
	)
	_quick_match_catalogue = {"regions": regions}
	return _quick_match_catalogue.duplicate(true)


func get_teams_for_competition(competition_id: String) -> Array:
	if _teams_by_competition.has(competition_id):
		return _teams_by_competition[competition_id].duplicate(true)
	var raw: Variant = load_json(TEAMS_PATH)
	var result: Array = []
	if raw is Array:
		for value in raw:
			if not value is Dictionary:
				continue
			var team: Dictionary = value
			if str(team.get("competitionId", "")) != competition_id:
				continue
			result.append({
				"id": str(team.get("id", "")),
				"name": str(team.get("name", "")),
				"logo": str(team.get("logo", "")),
				"country_id": str(team.get("countryId", "")),
				"competition_id": competition_id,
				"market_value": str(team.get("marketValue", ""))
			})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("name", "")).casecmp_to(str(b.get("name", ""))) < 0
	)
	_teams_by_competition[competition_id] = result
	return result.duplicate(true)


func clear_cache() -> void:
	_cache.clear()
	_quick_match_catalogue.clear()
	_teams_by_competition.clear()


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
