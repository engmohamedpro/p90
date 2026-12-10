extends Node
## Shared offline catalogue. JSON files are parsed once and cached; teams load only
## when a player opens a selected league. No network requests are made.

const COUNTRIES_PATH := "res://data/shared/countries.min.json"
const COMPETITIONS_PATH := "res://data/shared/competitions.min.json"
const TEAMS_PATH := "res://data/shared/teams.min.json"
const PLAYERS_GZ_PATH := "res://data/shared/players.json.gz"

signal players_ready
signal players_failed(reason: String)

var _cache: Dictionary = {}
var _quick_match_catalogue: Dictionary = {}
var _teams_by_competition: Dictionary = {}

# Squad database state. Warmed at app start, off the main thread, the way a
# packaged mobile game preps its catalogues during the boot flow.
var players_loaded := false
var players_team_count := 0
var _players_index: Dictionary = {}
var _players_thread: Thread

func _ready() -> void:
        warm_players()

func _exit_tree() -> void:
        if _players_thread != null and _players_thread.is_started():
                _players_thread.wait_to_finish()
                _players_thread = null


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


# ------------------------------------------------------------------------------
# Squad database (players.json.gz)
#
# players.json.gz is a stock gzip file (not a container Godot itself wrote),
# so it is inflated through StreamPeerGZIP: Godot 4 dropped the Compression
# singleton, and FileAccess.open_compressed only reads Godot-written files.
# Decompression, parsing and the index build run once on a worker thread;
# the raw payload is dropped the moment the index is built, so the app keeps
# roughly a string table, not a parsed tree of 173k dictionaries.
# ------------------------------------------------------------------------------

func warm_players() -> void:
        if players_loaded or _players_thread != null:
                return
        if not FileAccess.file_exists(PLAYERS_GZ_PATH):
                call_deferred("_players_failed", "players dataset missing")
                return
        _players_thread = Thread.new()
        var started := _players_thread.start(_load_players_thread)
        if started != OK:
                _players_thread = null
                call_deferred("_players_failed", "could not start loader thread")

func _load_players_thread() -> void:
        var bytes := FileAccess.get_file_as_bytes(PLAYERS_GZ_PATH)
        if bytes.is_empty():
                call_deferred("_players_failed", "players.json.gz unreadable")
                return
        var raw := _gunzip(bytes)
        if raw.is_empty():
                call_deferred("_players_failed", "gzip decompress failed")
                return
        var parsed: Variant = JSON.parse_string(raw.get_string_from_utf8())
        if not parsed is Array:
                call_deferred("_players_failed", "players JSON invalid")
                return
        var index: Dictionary = {}
        for value in parsed:
                if not value is Dictionary:
                        continue
                var team_id := str(value.get("teamId", ""))
                if team_id.is_empty() or team_id == "null":
                        continue
                var rows: PackedStringArray = index.get(team_id, PackedStringArray())
                rows.append("%s\t%s\t%s\t%s" % [
                        str(value.get("name", "")),
                        str(value.get("position", "")),
                        str(value.get("marketValue", "")),
                        str(value.get("photo", ""))
                ])
                index[team_id] = rows
        call_deferred("_players_index_ready", index)

## Streaming gunzip: feed compressed input in bounded chunks and drain the
## peer's 64 KiB output ring between feeds. put_partial_data stops consuming
## input while the ring is nearly full, so one unbounded put would stall; the
## zero-progress guard also ends the feed cleanly on stream end or a
## truncated file. Validated against the shipped 5.6 MB / 49 MB dataset.
const FEED_CHUNK := 262144

func _gunzip(compressed: PackedByteArray) -> PackedByteArray:
        var peer := StreamPeerGZIP.new()
        if peer.start_decompression() != OK:
                return PackedByteArray()
        var out := PackedByteArray()
        var fed := 0
        while fed < compressed.size():
                var end := mini(fed + FEED_CHUNK, compressed.size())
                var sent: Array = peer.put_partial_data(compressed.slice(fed, end))
                if int(sent[0]) != OK:
                        return PackedByteArray()
                fed += int(sent[1])
                if not _drain_gzip(peer, out):
                        return PackedByteArray()
                if int(sent[1]) == 0 and peer.get_available_bytes() == 0:
                        break
        if not _drain_gzip(peer, out):
                return PackedByteArray()
        return out

func _drain_gzip(peer: StreamPeerGZIP, out: PackedByteArray) -> bool:
        while peer.get_available_bytes() > 0:
                var got: Array = peer.get_partial_data(peer.get_available_bytes())
                if int(got[0]) != OK:
                        return false
                var chunk: PackedByteArray = got[1]
                if chunk.is_empty():
                        return false
                out.append_array(chunk)
        return true

func _players_index_ready(index: Dictionary) -> void:
        if _players_thread != null:
                _players_thread.wait_to_finish()
                _players_thread = null
        _players_index = index
        players_loaded = true
        players_team_count = index.size()
        players_ready.emit()

func _players_failed(reason: String) -> void:
        if _players_thread != null:
                _players_thread.wait_to_finish()
                _players_thread = null
        push_warning("P90 DataManager: players dataset not loaded: " + reason)
        players_failed.emit(reason)

## Parsed squad rows for one club, in file order; callers sort as they like.
func get_squad(team_id: String) -> Array:
        if not players_loaded or team_id.is_empty() or not _players_index.has(team_id):
                return []
        var out: Array = []
        for row in _players_index[team_id]:
                var parts := String(row).split("\t")
                out.append({
                        "name": parts[0],
                        "position": parts[1],
                        "market_value": parts[2],
                        "photo": parts[3]
                })
        return out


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
