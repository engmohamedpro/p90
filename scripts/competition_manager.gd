# Data-driven football world: clubs, national teams, squads, competitions and registration.
extends RefCounted

const SAVE_VERSION := 1

var world: Dictionary = {}
var competitions: Dictionary = {}
var transfer_history: Array[Dictionary] = []
var _next_fixture_id := 1

func setup(world_data: Dictionary) -> void:
	world = world_data.duplicate(true)
	competitions = {}
	transfer_history = []
	_next_fixture_id = 1
	for raw_comp in world.get("competitions", []):
		var comp: Dictionary = raw_comp.duplicate(true)
		var comp_id := String(comp.get("id", ""))
		if not comp_id.is_empty():
			competitions[comp_id] = comp

func get_team(team_id: String) -> Dictionary:
	for team in world.get("teams", []):
		if String(team.get("id", "")) == team_id:
			return team
	return {}

func get_competition(competition_id: String) -> Dictionary:
	return competitions.get(competition_id, {}).duplicate(true)

func validate_world() -> Array[String]:
	var errors: Array[String] = []
	var seen := {}
	for team in world.get("teams", []):
		var team_id := String(team.get("id", ""))
		if team_id.is_empty(): errors.append("Team is missing id")
		if seen.has(team_id): errors.append("Duplicate team id: " + team_id)
		seen[team_id] = true
		if not ["club", "national"].has(String(team.get("type", "club"))):
			errors.append("Invalid team type: " + team_id)
		var squad_seen := {}
		for player in team.get("squad", []):
			var player_id := String(player.get("id", ""))
			if player_id.is_empty(): errors.append("Squad entry missing player id: " + team_id)
			if squad_seen.has(player_id): errors.append("Duplicate player in squad: " + player_id)
			squad_seen[player_id] = true
	for comp_id in competitions:
		var comp: Dictionary = competitions[comp_id]
		for team_id in comp.get("team_ids", []):
			if not seen.has(String(team_id)): errors.append("Unknown competition team: " + String(team_id))
	return errors

func create_competition(definition: Dictionary) -> bool:
	var comp_id := String(definition.get("id", ""))
	if comp_id.is_empty() or competitions.has(comp_id): return false
	var comp := definition.duplicate(true)
	comp["fixtures"] = comp.get("fixtures", [])
	comp["standings"] = comp.get("standings", {})
	comp["status"] = String(comp.get("status", "scheduled"))
	competitions[comp_id] = comp
	return true

# Double round-robin with a circle-method fixture generator and a stable round order.
func generate_round_robin(competition_id: String, double_round: bool = true) -> bool:
	if not competitions.has(competition_id): return false
	var comp: Dictionary = competitions[competition_id]
	if String(comp.get("format", "league")) != "league": return false
	var ids: Array = comp.get("team_ids", []).duplicate()
	if ids.size() < 2: return false
	for team_id in ids:
		if get_team(String(team_id)).is_empty(): return false
	if ids.size() % 2 == 1: ids.append("BYE")
	var rounds := ids.size() - 1
	var half_size := ids.size() / 2
	var rotation := ids.duplicate()
	var fixtures: Array = []
	for round_index in rounds:
		for pair_index in half_size:
			var home_id := String(rotation[pair_index])
			var away_id := String(rotation[ids.size() - 1 - pair_index])
			if home_id == "BYE" or away_id == "BYE": continue
			if (round_index + pair_index) % 2 == 1:
				var swap := home_id
				home_id = away_id
				away_id = swap
			fixtures.append(_new_fixture(round_index + 1, home_id, away_id, false))
		var last: float = rotation.pop_back()
		rotation.insert(1, last)
	if double_round:
		var first_leg := fixtures.duplicate(true)
		for fixture in first_leg:
			fixtures.append(_new_fixture(int(fixture.round) + rounds, String(fixture.away_id), String(fixture.home_id), false))
	comp["fixtures"] = fixtures
	comp["standings"] = _empty_standings(ids)
	comp["status"] = "active"
	comp["round_count"] = rounds * (2 if double_round else 1)
	competitions[competition_id] = comp
	return true

func create_knockout_round(competition_id: String, team_ids: Array, round_name: String = "Round of fixtures", seed: int = 12012) -> bool:
	if not competitions.has(competition_id) or team_ids.size() < 2: return false
	var comp: Dictionary = competitions[competition_id]
	if String(comp.get("format", "")) != "knockout": return false
	var ids := team_ids.duplicate()
	var draw_rng := RandomNumberGenerator.new()
	draw_rng.seed = seed
	for i in range(ids.size() - 1, 0, -1):
		var j := draw_rng.randi_range(0, i)
		var swap = ids[i]
		ids[i] = ids[j]
		ids[j] = swap
	var fixtures: Array = comp.get("fixtures", []).duplicate(true)
	var round_number := 1
	for existing_fixture in fixtures:
		round_number = maxi(round_number, int(existing_fixture.get("round", 0)) + 1)
	for i in range(0, ids.size() - 1, 2):
		fixtures.append(_new_fixture(round_number, String(ids[i]), String(ids[i + 1]), true, round_name))
	if ids.size() % 2 == 1:
		fixtures.append(_new_fixture(round_number, String(ids[ids.size() - 1]), "", true, round_name, true))
	comp["fixtures"] = fixtures
	comp["status"] = "active"
	competitions[competition_id] = comp
	return true

func record_result(competition_id: String, fixture_id: int, home_goals: int, away_goals: int, match_stats: Dictionary = {}, knockout_winner_id: String = "") -> bool:
	if not competitions.has(competition_id) or home_goals < 0 or away_goals < 0: return false
	var comp: Dictionary = competitions[competition_id]
	var fixtures: Array = comp.get("fixtures", [])
	for i in fixtures.size():
		var fixture: Dictionary = fixtures[i]
		if int(fixture.get("id", -1)) != fixture_id: continue
		if bool(fixture.get("played", false)) or bool(fixture.get("bye", false)): return false
		var knockout_winner := String(fixture.home_id) if home_goals > away_goals else String(fixture.away_id) if away_goals > home_goals else knockout_winner_id
		if String(comp.get("format", "league")) == "knockout" and knockout_winner != String(fixture.home_id) and knockout_winner != String(fixture.away_id): return false
		fixture["played"] = true
		fixture["home_goals"] = home_goals
		fixture["away_goals"] = away_goals
		fixture["stats"] = match_stats.duplicate(true)
		fixtures[i] = fixture
		comp["fixtures"] = fixtures
		_update_standings(comp, fixture)
		if String(comp.get("format", "league")) == "knockout":
			fixture["winner_id"] = knockout_winner
			fixtures[i] = fixture
			comp["fixtures"] = fixtures
		competitions[competition_id] = comp
		return true
	return false

func standings(competition_id: String) -> Array[Dictionary]:
	if not competitions.has(competition_id): return []
	var comp: Dictionary = competitions[competition_id]
	var rows: Array[Dictionary] = []
	for team_id in comp.get("team_ids", []):
		var row: Dictionary = comp.get("standings", {}).get(String(team_id), _standing_row(String(team_id)))
		rows.append(row.duplicate(true))
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.points) != int(b.points): return int(a.points) > int(b.points)
		if int(a.goal_difference) != int(b.goal_difference): return int(a.goal_difference) > int(b.goal_difference)
		if int(a.goals_for) != int(b.goals_for): return int(a.goals_for) > int(b.goals_for)
		return String(a.team_id) < String(b.team_id))
	return rows

func advance_knockout_winners(competition_id: String, round_name: String, seed: int = 12013) -> bool:
	if not competitions.has(competition_id): return false
	var comp: Dictionary = competitions[competition_id]
	if String(comp.get("format", "")) != "knockout": return false
	var latest: Array = []
	for fixture in comp.get("fixtures", []):
		if String(fixture.get("round_name", "")) == round_name:
			if not bool(fixture.get("played", false)): return false
			if String(fixture.get("winner_id", "")).is_empty(): return false
			latest.append(String(fixture.winner_id))
	if latest.size() < 2: return false
	var next_round := 1
	for fixture in comp.get("fixtures", []):
		next_round = maxi(next_round, int(fixture.get("round", 0)) + 1)
	return create_knockout_round(competition_id, latest, "Round " + str(next_round), seed)

# Move the bottom clubs down and the top clubs up between two league divisions.
func apply_league_movement(upper_id: String, lower_id: String, promotion_places: int, relegation_places: int) -> bool:
	if not competitions.has(upper_id) or not competitions.has(lower_id): return false
	var upper: Dictionary = competitions[upper_id]
	var lower: Dictionary = competitions[lower_id]
	if String(upper.get("format", "")) != "league" or String(lower.get("format", "")) != "league": return false
	var upper_table := standings(upper_id)
	var lower_table := standings(lower_id)
	if upper_table.size() <= relegation_places or lower_table.size() < promotion_places or promotion_places < 0 or relegation_places < 0: return false
	var relegated: Array[String] = []
	var promoted: Array[String] = []
	for i in range(maxi(0, upper_table.size() - relegation_places), upper_table.size()): relegated.append(String(upper_table[i].team_id))
	for i in mini(promotion_places, lower_table.size()): promoted.append(String(lower_table[i].team_id))
	var upper_ids: Array = upper.get("team_ids", []).duplicate()
	var lower_ids: Array = lower.get("team_ids", []).duplicate()
	for team_id in relegated: upper_ids.erase(team_id); lower_ids.append(team_id)
	for team_id in promoted: lower_ids.erase(team_id); upper_ids.append(team_id)
	upper.team_ids = upper_ids; lower.team_ids = lower_ids
	upper.fixtures = []; lower.fixtures = []
	upper.standings = {}; lower.standings = {}
	upper.status = "scheduled"; lower.status = "scheduled"
	competitions[upper_id] = upper; competitions[lower_id] = lower
	return true

func team_statistics(competition_id: String, team_id: String) -> Dictionary:
	if not competitions.has(competition_id): return {}
	var comp: Dictionary = competitions[competition_id]
	var result := {"played": 0, "wins": 0, "draws": 0, "losses": 0, "goals_for": 0, "goals_against": 0, "points": 0}
	for fixture in comp.get("fixtures", []):
		if not bool(fixture.get("played", false)): continue
		var is_home := String(fixture.home_id) == team_id
		if not is_home and String(fixture.away_id) != team_id: continue
		var gf := int(fixture.home_goals if is_home else fixture.away_goals)
		var ga := int(fixture.away_goals if is_home else fixture.home_goals)
		result.played += 1
		result.goals_for += gf
		result.goals_against += ga
		if gf > ga: result.wins += 1; result.points += int(comp.get("points_win", 3))
		elif gf == ga: result.draws += 1; result.points += int(comp.get("points_draw", 1))
		else: result.losses += 1
	return result

func register_player(team_id: String, player_data: Dictionary) -> bool:
	var team := get_team(team_id)
	if team.is_empty(): return false
	var player_id := String(player_data.get("id", ""))
	if player_id.is_empty(): return false
	var squad: Array = team.get("squad", [])
	if not _can_add_to_squad(squad, player_data): return false
	squad.append(player_data.duplicate(true))
	return _replace_team(team_id, "squad", squad)

func transfer_player(player_id: String, from_team: String, to_team: String, fee: int = 0) -> bool:
	if from_team == to_team or fee < 0: return false
	var source := get_team(from_team)
	var destination := get_team(to_team)
	if source.is_empty() or destination.is_empty(): return false
	var squad: Array = source.get("squad", []).duplicate(true)
	var moved: Dictionary = {}
	for i in squad.size():
		if String(squad[i].get("id", "")) == player_id:
			moved = squad[i]
			squad.remove_at(i)
			break
	if moved.is_empty(): return false
	var destination_squad: Array = destination.get("squad", []).duplicate(true)
	if not _can_add_to_squad(destination_squad, moved): return false
	if not _replace_team(from_team, "squad", squad): return false
	destination_squad.append(moved)
	_replace_team(to_team, "squad", destination_squad)
	transfer_history.append({"player_id": player_id, "from": from_team, "to": to_team, "fee": fee, "type": "transfer"})
	return true

func loan_player(player_id: String, from_team: String, to_team: String, seasons: int = 1) -> bool:
	if seasons < 1 or from_team == to_team: return false
	var source := get_team(from_team)
	var destination := get_team(to_team)
	if source.is_empty() or destination.is_empty(): return false
	var squad: Array = source.get("squad", []).duplicate(true)
	var moved: Dictionary = {}
	for i in squad.size():
		if String(squad[i].get("id", "")) == player_id:
			moved = squad[i]
			squad.remove_at(i)
			break
	if moved.is_empty(): return false
	var destination_squad: Array = destination.get("squad", []).duplicate(true)
	if not _can_add_to_squad(destination_squad, moved): return false
	moved["loan_from"] = from_team
	moved["loan_seasons"] = seasons
	if not _replace_team(from_team, "squad", squad): return false
	destination_squad.append(moved)
	_replace_team(to_team, "squad", destination_squad)
	transfer_history.append({"player_id": player_id, "from": from_team, "to": to_team, "fee": 0, "type": "loan", "seasons": seasons})
	return true

func save_state(path: String) -> bool:
	var payload := {"version": SAVE_VERSION, "world": world, "competitions": competitions, "transfer_history": transfer_history, "next_fixture_id": _next_fixture_id}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify(payload, "\t"))
	return file.get_error() == OK

func load_state(path: String) -> bool:
	if not FileAccess.file_exists(path): return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or int(parsed.get("version", -1)) != SAVE_VERSION: return false
	world = parsed.get("world", {}).duplicate(true)
	competitions = parsed.get("competitions", {}).duplicate(true)
	transfer_history = parsed.get("transfer_history", []).duplicate(true)
	_next_fixture_id = int(parsed.get("next_fixture_id", 1))
	return validate_world().is_empty()

func _new_fixture(round_number: int, home_id: String, away_id: String, knockout: bool, round_name: String = "", bye: bool = false) -> Dictionary:
	var fixture := {"id": _next_fixture_id, "round": round_number, "home_id": home_id, "away_id": away_id, "played": bye, "bye": bye, "knockout": knockout, "home_goals": 0, "away_goals": 0, "stats": {}}
	_next_fixture_id += 1
	if not round_name.is_empty(): fixture["round_name"] = round_name
	if bye: fixture["winner_id"] = home_id
	return fixture

func _empty_standings(ids: Array) -> Dictionary:
	var table := {}
	for team_id in ids:
		if String(team_id) != "BYE": table[String(team_id)] = _standing_row(String(team_id))
	return table

func _standing_row(team_id: String) -> Dictionary:
	return {"team_id": team_id, "played": 0, "wins": 0, "draws": 0, "losses": 0, "goals_for": 0, "goals_against": 0, "goal_difference": 0, "points": 0}

func _update_standings(comp: Dictionary, fixture: Dictionary) -> void:
	if String(comp.get("format", "league")) != "league": return
	var table: Dictionary = comp.get("standings", {})
	var home_id := String(fixture.home_id)
	var away_id := String(fixture.away_id)
	if not table.has(home_id): table[home_id] = _standing_row(home_id)
	if not table.has(away_id): table[away_id] = _standing_row(away_id)
	var home: Dictionary = table[home_id]
	var away: Dictionary = table[away_id]
	var hg := int(fixture.home_goals)
	var ag := int(fixture.away_goals)
	for row in [home, away]: row.played += 1
	home.goals_for += hg; home.goals_against += ag
	away.goals_for += ag; away.goals_against += hg
	if hg > ag: home.wins += 1; home.points += int(comp.get("points_win", 3)); away.losses += 1
	elif ag > hg: away.wins += 1; away.points += int(comp.get("points_win", 3)); home.losses += 1
	else: home.draws += 1; away.draws += 1; home.points += int(comp.get("points_draw", 1)); away.points += int(comp.get("points_draw", 1))
	home.goal_difference = home.goals_for - home.goals_against
	away.goal_difference = away.goals_for - away.goals_against
	table[home_id] = home; table[away_id] = away
	comp["standings"] = table

func _can_add_to_squad(squad: Array, player_data: Dictionary) -> bool:
	var player_id := String(player_data.get("id", ""))
	if player_id.is_empty() or squad.size() >= int(world.get("registration_rules", {}).get("max_squad_size", 30)):
		return false
	var foreign_count := 0
	for existing in squad:
		if String(existing.get("id", "")) == player_id: return false
		if bool(existing.get("is_foreign", false)): foreign_count += 1
	if bool(player_data.get("is_foreign", false)) and foreign_count >= int(world.get("registration_rules", {}).get("max_foreign_players", 99)):
		return false
	return true

func _replace_team(team_id: String, key: String, value) -> bool:
	var teams: Array = world.get("teams", [])
	for i in teams.size():
		if String(teams[i].get("id", "")) == team_id:
			teams[i][key] = value
			world["teams"] = teams
			return true
	return false
