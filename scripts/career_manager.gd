# Persistent career layer built on top of the Phase 12 football world.
# Match simulation remains independent; career records are synchronized at boundaries.
extends RefCounted

const SAVE_VERSION := 1
const DEFAULT_BUDGET := 25000000

var football_world = null
var career: Dictionary = {}
var selected_player_id := ""

func setup(world_manager, club_id: String = "falcons_fc") -> bool:
	if world_manager == null or world_manager.get_team(club_id).is_empty():
		return false
	football_world = world_manager
	career = {
		"version": SAVE_VERSION,
		"season": String(football_world.world.get("season", "2026/27")),
		"manager": {"club_id": club_id, "name": "New Manager", "reputation": 50.0, "job_security": 0.75, "objectives": []},
		"clubs": {},
		"training": {},
		"player_career": {},
		"financial_history": [],
		"free_agents": [],
		"week": 1,
		"season_number": 1
	}
	for team in football_world.world.get("teams", []):
		var team_id := String(team.get("id", ""))
		career.clubs[team_id] = {
			"balance": DEFAULT_BUDGET,
			"transfer_budget": 8000000,
			"wage_budget_weekly": 250000,
			"weekly_wages": 0,
			"squad_value": 0,
			"morale": 0.65,
			"objectives": [],
			"lineup": [],
			"staff": {"head_coach": 1, "fitness_coach": 1, "scout": 1}
		}
	return true

func seed_squads_from_match(players: Array, home_team_id: String = "falcons_fc", away_team_id: String = "lions_fc") -> int:
	if football_world == null:
		return 0
	var seeded := 0
	for team_index in 2:
		var team_id := home_team_id if team_index == 0 else away_team_id
		var team: Dictionary = football_world.get_team(team_id)
		if team.is_empty() or not team.get("squad", []).is_empty():
			continue
		var squad: Array = []
		for player in players:
			if int(player.team) != team_index:
				continue
			var record := {
				"id": "match_%d_%d" % [team_index, int(player.id)],
				"name": "%s %02d" % [String(player.role), int(player.number)],
				"position": String(player.role),
				"shirt_number": int(player.number),
				"age": int(player.age),
				"potential": float(player.potential),
				"technical": player.technical.duplicate(true),
				"physical": player.physical.duplicate(true),
				"mental": player.mental.duplicate(true),
				"individual": player.individual.duplicate(true),
				"form": float(player.form),
				"confidence": float(player.confidence),
				"morale": float(player.morale),
				"condition": float(player.condition),
				"development_xp": float(player.development_xp),
				"value": _estimate_value(int(player.age), float(player.potential), player.technical, player.physical, player.mental),
				"wage": 2500 + int(float(player.potential) * 35.0),
				"contract_years": 2,
				"contract_wage": 2500 + int(float(player.potential) * 35.0),
				"is_foreign": false,
				"injured": false
			}
			squad.append(record)
			seeded += 1
		football_world._replace_team(team_id, "squad", squad)
	return seeded

func select_manager_club(club_id: String, manager_name: String = "New Manager") -> bool:
	if football_world == null or football_world.get_team(club_id).is_empty():
		return false
	career.manager.club_id = club_id
	career.manager.name = manager_name.strip_edges() if not manager_name.strip_edges().is_empty() else "New Manager"
	return true

func set_club_objectives(club_id: String, objectives: Array) -> bool:
	if not career.clubs.has(club_id):
		return false
	career.clubs[club_id].objectives = objectives.duplicate(true)
	if String(career.manager.club_id) == club_id:
		career.manager.objectives = objectives.duplicate(true)
	return true

func get_finances(club_id: String) -> Dictionary:
	return career.get("clubs", {}).get(club_id, {}).duplicate(true)

func adjust_finances(club_id: String, amount: int, reason: String) -> bool:
	if not career.clubs.has(club_id) or reason.strip_edges().is_empty():
		return false
	var finances: Dictionary = career.clubs[club_id]
	if int(finances.balance) + amount < 0:
		return false
	finances.balance = int(finances.balance) + amount
	career.clubs[club_id] = finances
	career.financial_history.append({"season": career.season, "week": career.week, "club_id": club_id, "amount": amount, "reason": reason})
	return true

func offer_transfer(player_id: String, from_team: String, to_team: String, fee: int, weekly_wage: int, contract_years: int = 3) -> bool:
	if fee < 0 or weekly_wage < 0 or contract_years < 1 or not career.clubs.has(to_team):
		return false
	var player := get_player(player_id, from_team)
	if player.is_empty() or player.has("loan_from") or not career.clubs.has(from_team) or fee > int(career.clubs[to_team].transfer_budget) or fee > int(career.clubs[to_team].balance):
		return false
	var asking := int(player.get("asking_price", player.get("value", 0)))
	if fee < int(float(asking) * 0.65):
		return false
	var old_wage := int(player.get("wage", 0))	
	if weekly_wage < int(float(old_wage) * 0.85):
		return false
	if _weekly_payroll(to_team) + weekly_wage > int(career.clubs[to_team].wage_budget_weekly):
		return false
	if not football_world.transfer_player(player_id, from_team, to_team, fee):
		return false
	var moved := get_player(player_id, to_team)
	moved.contract_wage = weekly_wage
	moved.wage = weekly_wage
	moved.contract_years = contract_years
	moved.contract_status = "active"
	moved.value = maxi(asking, fee)
	_update_player(to_team, moved)
	career.clubs[to_team].balance -= fee
	career.clubs[to_team].transfer_budget -= fee
	career.clubs[from_team].balance += fee
	career.clubs[from_team].transfer_budget += int(float(fee) * 0.25)
	return true

func sign_free_agent(player_data: Dictionary, club_id: String, weekly_wage: int, contract_years: int = 2) -> bool:
	if not career.clubs.has(club_id) or weekly_wage < 0 or contract_years < 1:
		return false
	if _weekly_payroll(club_id) + weekly_wage > int(career.clubs[club_id].wage_budget_weekly):
		return false
	var player := player_data.duplicate(true)
	player["wage"] = weekly_wage
	player["contract_wage"] = weekly_wage
	player["contract_years"] = contract_years
	player["contract_status"] = "active"
	if not football_world.register_player(club_id, player):
		return false
	var free_agents: Array = career.get("free_agents", [])
	for i in range(free_agents.size() - 1, -1, -1):
		if String(free_agents[i].get("id", "")) == String(player.get("id", "")):
			free_agents.remove_at(i)
	career.free_agents = free_agents
	return true

func renew_contract(player_id: String, club_id: String, weekly_wage: int, years: int, signing_bonus: int = 0) -> bool:
	if weekly_wage < 0 or years < 1 or signing_bonus < 0 or not career.clubs.has(club_id):
		return false
	var player := get_player(player_id, club_id)
	if player.is_empty() or player.has("loan_from") or signing_bonus > int(career.clubs[club_id].balance):
		return false
	var current_wage := int(float(player.get("contract_wage", player.get("wage", 0))) * float(player.get("loan_wage_share", 1.0)))
	if _weekly_payroll(club_id) - current_wage + weekly_wage > int(career.clubs[club_id].wage_budget_weekly):
		return false
	player.contract_wage = weekly_wage
	player.wage = weekly_wage
	player.contract_years = years
	player.contract_status = "active"
	player.signing_bonus = signing_bonus
	_update_player(club_id, player)
	career.clubs[club_id].balance -= signing_bonus
	career.financial_history.append({"season": career.season, "week": career.week, "club_id": club_id, "amount": -signing_bonus, "reason": "Contract signing bonus: " + player_id})
	return true

func release_player(player_id: String, club_id: String, compensation_multiplier: float = 0.5) -> bool:
	if not career.clubs.has(club_id) or compensation_multiplier < 0.0:
		return false
	var player := get_player(player_id, club_id)
	if player.is_empty() or player.has("loan_from"):
		return false
	var compensation := int(float(player.get("contract_wage", player.get("wage", 0))) * 52.0 * float(player.get("contract_years", 0)) * compensation_multiplier)
	if compensation > int(career.clubs[club_id].balance):
		return false
	var squad: Array = football_world.get_team(club_id).get("squad", []).duplicate(true)
	for i in squad.size():
		if String(squad[i].get("id", "")) == player_id:
			squad.remove_at(i)
			football_world._replace_team(club_id, "squad", squad)
			career.clubs[club_id].balance -= compensation
			var free_agents: Array = career.get("free_agents", [])
			free_agents.append(player.duplicate(true))
			career.free_agents = free_agents
			career.financial_history.append({"season": career.season, "week": career.week, "club_id": club_id, "amount": -compensation, "reason": "Contract termination: " + player_id})
			return true
	return false

func loan_player(player_id: String, from_team: String, to_team: String, seasons: int = 1, wage_share: float = 0.5) -> bool:
	if wage_share < 0.0 or wage_share > 1.0 or seasons < 1 or not career.clubs.has(to_team) or not career.clubs.has(from_team):
		return false
	var source_player := get_player(player_id, from_team)
	if source_player.is_empty() or source_player.has("loan_from"):
		return false
	var loan_wage := int(float(source_player.get("contract_wage", source_player.get("wage", 0))) * wage_share)
	if _weekly_payroll(to_team) + loan_wage > int(career.clubs[to_team].wage_budget_weekly):
		return false
	if not football_world.loan_player(player_id, from_team, to_team, seasons):
		return false
	var player := get_player(player_id, to_team)
	player.loan_wage_share = wage_share
	_update_player(to_team, player)
	return true

func set_training_focus(player_id: String, club_id: String, focus: String, intensity: float = 1.0) -> bool:
	if not ["technical", "physical", "mental", "tactical", "recovery"].has(focus) or not career.clubs.has(club_id):
		return false
	if get_player(player_id, club_id).is_empty():
		return false
	career.training[player_id] = {"club_id": club_id, "focus": focus, "intensity": clampf(intensity, 0.25, 1.5)}
	return true

func run_weekly_training() -> int:
	var trained := 0
	for player_id in career.training:
		var assignment: Dictionary = career.training[player_id]
		var club_id := String(assignment.club_id)
		var player := get_player(String(player_id), club_id)
		if player.is_empty() or bool(player.get("injured", false)):
			continue
		var focus := String(assignment.focus)
		var intensity := float(assignment.intensity)
		if focus == "recovery":
			player.condition = clampf(float(player.get("condition", 1.0)) + 0.12 * intensity, 0.0, 1.0)
		else:
			var group_key := focus if ["technical", "physical", "mental"].has(focus) else "mental"
			var group: Dictionary = player.get(group_key, {}).duplicate(true)
			var age_factor := clampf((30.0 - float(player.get("age", 25))) / 12.0, 0.0, 1.0)
			var average := _average_attributes(player)
			var headroom := maxf(0.0, (float(player.get("potential", 75.0)) - average) / 100.0)
			var gain := 0.0015 * intensity * age_factor * headroom
			for key in group:
				group[key] = clampf(float(group[key]) + gain, 0.0, 1.0)
			player[group_key] = group
			player.development_xp = float(player.get("development_xp", 0.0)) + 10.0 * intensity
		player.condition = clampf(float(player.get("condition", 1.0)) - 0.025 * intensity, 0.0, 1.0)
		_update_player(club_id, player)
		trained += 1
	return trained

func set_lineup(club_id: String, player_ids: Array) -> bool:
	if not career.clubs.has(club_id) or player_ids.size() != 11:
		return false
	var unique := {}
	for player_id in player_ids:
		var key := String(player_id)
		if unique.has(key) or get_player(key, club_id).is_empty():
			return false
		unique[key] = true
	career.clubs[club_id].lineup = player_ids.duplicate()
	return true

func record_match_performance(club_id: String, player_ratings: Dictionary, team_result: String) -> bool:
	if not career.clubs.has(club_id) or not ["win", "draw", "loss"].has(team_result):
		return false
	for player_id in player_ratings:
		var player := get_player(String(player_id), club_id)
		if player.is_empty():
			continue
		var rating := clampf(float(player_ratings[player_id]), 0.0, 10.0)
		player.form = clampf(lerpf(float(player.get("form", 0.5)), rating / 10.0, 0.28), 0.0, 1.0)
		player.confidence = clampf(float(player.get("confidence", 0.65)) + (0.025 if team_result == "win" else -0.015 if team_result == "loss" else 0.005), 0.0, 1.0)
		player.morale = clampf(lerpf(float(player.get("morale", 0.65)), player.form, 0.12), 0.0, 1.0)
		_update_player(club_id, player)
	return true

func pay_weekly_wages(club_id: String) -> bool:
	if not career.clubs.has(club_id):
		return false
	var total := _weekly_payroll(club_id)
	if total > int(career.clubs[club_id].balance):
		return false
	career.clubs[club_id].balance -= total
	career.clubs[club_id].weekly_wages = total
	career.financial_history.append({"season": career.season, "week": career.week, "club_id": club_id, "amount": -total, "reason": "Weekly wages"})
	return true

func advance_week() -> bool:
	if career.is_empty():
		return false
	# Validate every payroll before mutating any balance.
	var payrolls := {}
	for club_id in career.clubs:
		var total := _weekly_payroll(String(club_id))
		if total > int(career.clubs[club_id].balance):
			return false
		payrolls[String(club_id)] = total
	for club_id in payrolls:
		pay_weekly_wages(String(club_id))	
	career.week += 1
	if career.week > 52:
		career.week = 1
	return true

func advance_season() -> bool:
	if career.is_empty():
		return false
	# Expired loans return to their parent clubs before age and contract updates.
	for team in football_world.world.get("teams", []):
		var loan_club_id := String(team.get("id", ""))
		var loan_squad: Array = team.get("squad", []).duplicate(true)
		for i in range(loan_squad.size() - 1, -1, -1):
			var loan_player: Dictionary = loan_squad[i]
			if not loan_player.has("loan_from"):
				continue
			loan_player.loan_seasons = int(loan_player.get("loan_seasons", 1)) - 1
			if int(loan_player.loan_seasons) <= 0:
				var parent_id := String(loan_player.get("loan_from", ""))
				loan_squad.remove_at(i)
				football_world._replace_team(loan_club_id, "squad", loan_squad)
				var parent_squad: Array = football_world.get_team(parent_id).get("squad", []).duplicate(true)
				loan_player.erase("loan_from")
				loan_player.erase("loan_seasons")
				loan_player.erase("loan_wage_share")
				parent_squad.append(loan_player)
				football_world._replace_team(parent_id, "squad", parent_squad)
			else:
				loan_squad[i] = loan_player
		football_world._replace_team(loan_club_id, "squad", loan_squad)
	for team in football_world.world.get("teams", []):
		var club_id := String(team.get("id", ""))
		var squad: Array = team.get("squad", []).duplicate(true)
		for i in range(squad.size() - 1, -1, -1):
			var player: Dictionary = squad[i]
			player.age = int(player.get("age", 25)) + 1
			player.contract_years = maxi(0, int(player.get("contract_years", 0)) - 1)
			if int(player.contract_years) == 0:
				var free_agents: Array = career.get("free_agents", [])
				free_agents.append(player.duplicate(true))
				career.free_agents = free_agents
				squad.remove_at(i)
				continue
			if int(player.age) > 30:
				var decline := minf(0.012, 0.0012 * float(int(player.age) - 30))
				var physical: Dictionary = player.get("physical", {}).duplicate(true)
				for key in physical:
					physical[key] = maxf(0.2, float(physical[key]) - decline)
				player.physical = physical
			player.form = lerpf(float(player.get("form", 0.5)), 0.5, 0.18)
			player.confidence = lerpf(float(player.get("confidence", 0.65)), 0.6, 0.12)
			squad[i] = player
		football_world._replace_team(club_id, "squad", squad)
	career.season_number += 1
	if not career.player_career.is_empty():
		career.player_career.career_seasons = int(career.player_career.get("career_seasons", 0)) + 1
	career.season = _next_season(String(career.season))
	career.week = 1
	career.manager.job_security = clampf(float(career.manager.job_security) + 0.03, 0.0, 1.0)
	return true

func evaluate_manager_objectives(competition_id: String = "") -> Dictionary:
	var club_id := String(career.get("manager", {}).get("club_id", ""))
	if club_id.is_empty() or not career.clubs.has(club_id):
		return {"completed": 0, "total": 0, "job_security": 0.0}
	var objectives: Array = career.manager.get("objectives", career.clubs[club_id].get("objectives", [])).duplicate(true)
	var completed := 0
	for i in objectives.size():
		var objective: Dictionary = objectives[i]
		var objective_type := String(objective.get("type", ""))
		var success := false
		if objective_type == "budget":
			success = int(career.clubs[club_id].balance) >= int(objective.get("target_balance", 0))
		elif objective_type == "squad_size":
			success = football_world.get_team(club_id).get("squad", []).size() >= int(objective.get("target", 0))
		elif objective_type == "league_position" and not competition_id.is_empty():
			var table: Array =  football_world.standings(competition_id)
			for rank in table.size():
				if String(table[rank].team_id) == club_id:
					success = rank + 1 <= int(objective.get("target_position", 1))
					break
		objective["completed"] = success
		objectives[i] = objective
		if success:
			completed += 1
	career.manager.objectives = objectives
	career.clubs[club_id].objectives = objectives.duplicate(true)
	if not objectives.is_empty():
		var ratio := float(completed) / float(objectives.size())
		career.manager.job_security = clampf(float(career.manager.job_security) + (ratio - 0.5) * 0.08, 0.0, 1.0)
	return {"completed": completed, "total": objectives.size(), "job_security": career.manager.job_security}

func start_player_career(player_id: String, club_id: String, objective: String = "Become a first-team regular") -> bool:
	if get_player(player_id, club_id).is_empty():
		return false
	selected_player_id = player_id
	career.player_career = {"player_id": player_id, "club_id": club_id, "objective": objective, "reputation": 10.0, "appearances": 0, "goals": 0, "assists": 0, "career_seasons": 0, "milestones": []}
	return true

func update_player_career(appearances: int, goals: int, assists: int, reputation_delta: float = 0.0) -> bool:
	if career.player_career.is_empty() or appearances < 0 or goals < 0 or assists < 0:
		return false
	career.player_career.appearances += appearances
	career.player_career.goals += goals
	career.player_career.assists += assists
	career.player_career.reputation = clampf(float(career.player_career.reputation) + reputation_delta, 0.0, 100.0)
	return true

func get_player(player_id: String, club_id: String) -> Dictionary:
	if football_world == null:
		return {}
	var team: Dictionary = football_world.get_team(club_id)
	for player in team.get("squad", []):
		if String(player.get("id", "")) == player_id:
			return player.duplicate(true)
	return {}

func save_state(path: String) -> bool:
	if football_world == null or career.is_empty():
		return false
	var world_path := path + ".world.json"
	if not football_world.save_state(world_path):
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"version": SAVE_VERSION, "career": career, "selected_player_id": selected_player_id, "world_path": world_path}, "\t"))
	return file.get_error() == OK

func load_state(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or int(parsed.get("version", -1)) != SAVE_VERSION:
		return false
	if football_world == null or not football_world.load_state(String(parsed.get("world_path", ""))):
		return false
	career = parsed.get("career", {}).duplicate(true)
	selected_player_id = String(parsed.get("selected_player_id", ""))
	return not career.is_empty() and football_world.validate_world().is_empty()

func _update_player(club_id: String, player: Dictionary) -> void:
	var squad: Array = football_world.get_team(club_id).get("squad", []).duplicate(true)
	for i in squad.size():
		if String(squad[i].get("id", "")) == String(player.get("id", "")):
			squad[i] = player.duplicate(true)
			football_world._replace_team(club_id, "squad", squad)
			return

func _weekly_payroll(club_id: String) -> int:
	var total := 0
	for player in football_world.get_team(club_id).get("squad", []):
		total += int(float(player.get("contract_wage", player.get("wage", 0))) * float(player.get("loan_wage_share", 1.0)))
	# The parent club remains responsible for the unpaid share of outgoing loans.
	for team in football_world.world.get("teams", []):
		var other_id := String(team.get("id", ""))
		if other_id == club_id:
			continue
		for player in team.get("squad", []):
			if String(player.get("loan_from", "")) == club_id:
				var share := float(player.get("loan_wage_share", 0.5))
				total += int(float(player.get("contract_wage", player.get("wage", 0))) * (1.0 - share))
	return total

func _average_attributes(player: Dictionary) -> float:
	var total := 0.0
	var count := 0
	for group_name in ["technical", "physical", "mental"]:
		var group: Dictionary = player.get(group_name, {})
		for value in group.values():
			total += float(value) * 100.0
			count += 1
	return total / maxf(1.0, float(count))

func _estimate_value(age: int, potential: float, technical: Dictionary, physical: Dictionary, mental: Dictionary) -> int:
	var average := 0.0
	var count := 0
	for group in [technical, physical, mental]:
		for value in group.values():
			average += float(value)
			count += 1
	average = average / maxf(1.0, float(count))
	var age_factor := clampf(1.0 - absf(float(age) - 26.0) * 0.025, 0.45, 1.0)
	return int(100000.0 + average * potential * 8000.0 * age_factor)

func _next_season(current: String) -> String:
	var parts := current.split("/")
	if parts.size() != 2:
		return current
	var start_year := int(parts[0]) + 1
	var end_year := (int(parts[1]) + 1) % 100
	return "%d/%02d" % [start_year, end_year]
