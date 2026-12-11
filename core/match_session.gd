extends Node
## MatchSession — the bridge between the P90 front end and the broadcast match
## engine (scripts/main.gd). Quick Match arms it with the two picked clubs; the
## match scene then consumes the generated cfg/roster instead of the demo data.
## Nothing in the engine itself had to change shape: it still reads cfg/roster,
## only from here instead of the shipped demo files.

const BASE_CFG_PATH := "res://data/match.json"
const BASE_ROSTER_PATH := "res://data/roster.json"

## Slot order the engine's roster keys follow (mirrors scripts/main.gd).
const HOME_ORDER := ["GK", "RB", "RCB", "LCB", "LB", "DM", "RCM", "LCM", "RW", "ST", "LW"]
const AWAY_ORDER := ["GK", "RB", "RCB", "LCB", "LB", "RDM", "LDM", "AM", "RW", "ST", "LW"]

## Transfermarkt positions collapse into the buckets the formation slots want.
const POSITION_BUCKETS := {
        "Goalkeeper": "GK", "Sweeper": "CB",
        "Centre-Back": "CB", "Defender": "CB",
        "Right-Back": "FB", "Left-Back": "FB",
        "Defensive Midfield": "DM",
        "Central Midfield": "CM", "Midfielder": "CM",
        "Right Midfield": "CM", "Left Midfield": "CM",
        "Attacking Midfield": "AM",
        "Right Winger": "W", "Left Winger": "W",
        "Second Striker": "ST", "Centre-Forward": "ST", "Striker": "ST"
}

## Preferred buckets per formation slot, best first; later entries are
## fallbacks so a squad with no natural wingers still fields wingers.
const SLOT_BUCKETS := {
        "GK": ["GK"],
        "RB": ["FB", "CB"], "LB": ["FB", "CB"], "RCB": ["CB"], "LCB": ["CB"],
        "DM": ["DM", "CM"], "RDM": ["DM", "CM"], "LDM": ["DM", "CM"],
        "RCM": ["CM", "AM", "DM"], "LCM": ["CM", "AM", "DM"],
        "AM": ["AM", "CM", "W"],
        "RW": ["W", "AM", "ST"], "LW": ["W", "AM", "ST"],
        "ST": ["ST", "W", "AM"]
}

## Skin tones the demo roster used, reused so real squads blend in.
const SKIN_TONES := [
        [1.0, 1.0, 1.0], [0.95, 0.9, 0.86], [0.9, 0.82, 0.76],
        [0.78, 0.66, 0.58], [0.62, 0.5, 0.42], [0.5, 0.4, 0.34]
]

## For clubs with fewer than 11 players in the shipped database (47 of 6272).
const FILLER_NAMES := [
        "A. Haddad", "B. Kamal", "C. Ramos", "D. Öztürk", "E. Kovač", "F. Mensah",
        "G. Almeida", "H. Traoré", "I. Barros", "J. Nakamura", "K. Adeyemi",
        "L. Santoro", "M. Farag", "N. Cissé", "O. Delgado", "P. Mirza",
        "R. Halim", "S. Bogdan", "T. Ferrer", "U. Nabil", "V. Ismail", "W. Salif"
]

var home_team: Dictionary = {}
var away_team: Dictionary = {}
var active := false
var _cfg: Dictionary = {}
var _roster: Dictionary = {}


## Quick Match calls this once both clubs are picked. Async: waits for the squad
## database warm-up (boot started it, so this is normally instant) then builds
## the cfg and roster the engine will consume.
func begin(home: Dictionary, away: Dictionary) -> void:
        home_team = home
        away_team = away
        active = true
        await _await_players()
        _cfg = _build_cfg()
        _roster = _build_roster()


## The engine asks for its data in _ready(); if no session is armed it falls
## back to the shipped demo files and behaves like the standalone project.
func consume_cfg(base_cfg: Dictionary) -> Dictionary:
        return _cfg if not _cfg.is_empty() else base_cfg


func consume_roster(base_roster: Dictionary) -> Dictionary:
        return _roster if not _roster.is_empty() else base_roster


func clear() -> void:
        home_team = {}
        away_team = {}
        _cfg = {}
        _roster = {}
        active = false


## Capped wait so a failed dataset can never hang a match start; fillers field
## the XI in that case and the match still plays.
func _await_players() -> void:
        if DataManager.players_loaded:
                return
        var waited := 0.0
        while not DataManager.players_loaded and waited < 30.0:
                await get_tree().create_timer(0.25).timeout
                waited += 0.25


func _build_cfg() -> Dictionary:
        var base: Variant = JSON.parse_string(FileAccess.get_file_as_string(BASE_CFG_PATH))
        if not base is Dictionary:
                push_error("P90 MatchSession: base match cfg unreadable")
                return {}
        var cfg: Dictionary = (base as Dictionary).duplicate(true)
        for team_index in 2:
                var source := home_team if team_index == 0 else away_team
                if source.is_empty():
                        continue
                var entry: Dictionary = cfg["teams"][team_index]
                entry["name"] = _display_name(source)
                entry["short"] = _short_name(source)
                # Kits stay the engine's broadcast set; only identity changes here.
        return cfg


func _build_roster() -> Dictionary:
        var base: Variant = JSON.parse_string(FileAccess.get_file_as_string(BASE_ROSTER_PATH))
        var roster: Dictionary = (base as Dictionary).duplicate(true) if base is Dictionary else {}
        if roster.is_empty():
                push_error("P90 MatchSession: base roster unreadable")
                return {}
        for team_index in 2:
                var source := home_team if team_index == 0 else away_team
                var order: Array = HOME_ORDER if team_index == 0 else AWAY_ORDER
                var side := "home" if team_index == 0 else "away"
                var squad := _ranked_squad(source)
                var taken := {}
                for slot_index in order.size():
                        var picked := _pick_for_slot(squad, String(order[slot_index]), taken)
                        roster["%s_%d" % [side, slot_index]] = _roster_entry(picked, slot_index, side)
        return roster


## Squad rows from the warmed database, most valuable first, so the strongest
## available player always takes each slot.
func _ranked_squad(source: Dictionary) -> Array:
        var squad := DataManager.get_squad(str(source.get("id", "")))
        squad.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
                return _market_value(a) > _market_value(b)
        )
        return squad


func _pick_for_slot(squad: Array, slot: String, taken: Dictionary) -> Dictionary:
        var wanted: Array = SLOT_BUCKETS.get(slot, ["CM"])
        for bucket in wanted:
                for i in squad.size():
                        if taken.has(i):
                                continue
                        var player: Dictionary = squad[i]
                        if POSITION_BUCKETS.get(str(player.get("position", "")), "CM") == bucket:
                                taken[i] = true
                                return player
        return {}


func _roster_entry(player: Dictionary, slot_index: int, side: String) -> Dictionary:
        var stable_seed: int
        if player.is_empty():
                stable_seed = hash(side) + slot_index * 7919
        else:
                stable_seed = hash(str(player.get("name", ""))) + slot_index
        var tone: Array = SKIN_TONES[absi(stable_seed) % SKIN_TONES.size()]
        # The home outfield wears P90_Player_01 (models/player_01.glb, the
        # P90_Character asset with its baked charcoal/gold kit); keepers and the
        # away team stay on the legacy texture-kitted avatars.
        var avatar := "01" if side == "home" and slot_index > 0 else ("03" if absi(stable_seed) % 2 == 1 else "02")
        var entry := {
                "avatar": avatar,
                "kit": "gk_home" if slot_index == 0 else side,
                "name": _short_display_name(str(player.get("name", ""))) if not player.is_empty() else FILLER_NAMES[(slot_index + absi(stable_seed)) % FILLER_NAMES.size()],
                "number": slot_index + 1,
                "skin": tone
        }
        return entry


## "Matteo Bignetti" -> "M. Bignetti"; single names pass through untouched.
func _short_display_name(full_name: String) -> String:
        var parts := full_name.strip_edges().split(" ", false)
        if parts.size() < 2:
                return full_name
        return "%s. %s" % [parts[0].left(1), parts[parts.size() - 1]]


## Broadcast-style 3 letters: "FC Bayern" -> "FCB", "Real Madrid" -> "REA".
func _short_name(source: Dictionary) -> String:
        var letters := str(source.get("name", "")).to_upper()
        var collected := ""
        for ch in letters:
                if ch.is_valid_identifier() and (ch < "0" or ch > "9"):
                        collected += ch
                if collected.length() >= 3:
                        break
        return collected.substr(0, 3) if collected.length() >= 3 else letters.substr(0, 3)


func _display_name(source: Dictionary) -> String:
        var club_name := str(source.get("name", "")).strip_edges()
        return club_name if not club_name.is_empty() else "P90 XI"


## "€25.00m" -> 25e6, "€600.0K" -> 600e3, "-" / "" -> 0.
func _market_value(player: Dictionary) -> float:
        var raw := str(player.get("market_value", "")).strip_edges().trim_prefix("€").strip_edges()
        if raw.is_empty() or raw == "-":
                return 0.0
        var scale := 1.0
        var suffix := raw.substr(maxi(0, raw.length() - 1)).to_lower()
        if suffix == "k":
                scale = 1e3
                raw = raw.substr(0, raw.length() - 1)
        elif suffix == "m":
                scale = 1e6
                raw = raw.substr(0, raw.length() - 1)
        var value := raw.to_float()
        return value * scale if value > 0.0 else 0.0
