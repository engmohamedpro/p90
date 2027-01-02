# Deterministic football match: fixed step, one seeded RNG, no nodes, no rendering.
# Rig space: x along the pitch, y here is Vector2.y = z across it. Team-local
# coordinates are (u = towards the opponent goal, lat = + to the team's left).
extends RefCounted

const SimPlayer := preload("res://scripts/sim/sim_player.gd")
const Ball := preload("res://scripts/sim/ball.gd")
const Shape := preload("res://scripts/sim/shape.gd")
const Decisions := preload("res://scripts/sim/decisions.gd")
const Keeper := preload("res://scripts/sim/keeper.gd")
const Contact := preload("res://scripts/sim/contact.gd")
const TacticalAwareness := preload("res://scripts/sim/tactical_awareness.gd")
const MovementModel := preload("res://scripts/sim/movement_model.gd")
const Profiler := preload("res://scripts/sim/profiler.gd")
const FootPhysics := preload("res://scripts/sim/foot_physics.gd")

const HL := 52.5
const HW := 34.0
const SKILLS := ["stepover_l", "stepover_r", "feint_l", "feint_r", "dragback", "fake_shot"]
const ROLE_NAMES := ["GK", "CB", "FB", "DM", "CM", "AM", "W", "ST"]
const STAT_KEYS := ["goals", "shots", "on_target", "xg", "passes", "passes_ok", "crosses", "tackles",
	"interceptions", "fouls", "offsides", "corners", "saves", "possession", "takeons", "takeons_won", "duels", "falls", "stumbles"]
const ROLE_KEYS := ["minutes_ip", "u_ip", "w_ip", "minutes_oop", "u_oop", "w_oop", "distance", "sprint",
	"passes", "shots", "crosses", "dribbles", "tackles", "interceptions", "runs", "headers",
	"takeons", "takeons_won"]

var cfg: Dictionary
var tune: Dictionary
var meta: Dictionary       # animation timings from the asset build
var rng := RandomNumberGenerator.new()
var players: Array = []
var ball := Ball.new()
var net_hit := {}
var referee := SimPlayer.new()
var linesmen: Array = [SimPlayer.new(), SimPlayer.new()]   # assistant referees: [0] on the +z touchline, [1] on -z
var _ar_job: Array = [{}, {}]       # flag signal in progress per assistant
var referee_side := 1.0             # preferred side of the central referee diagonal
var shape := Shape.new()
var decisions := Decisions.new()
var keeper := Keeper.new()
var contact := Contact.new()
var feet := FootPhysics.new()   # procedural feet and every boot-ball contact; see foot_physics.gd
var user = null            # UserControl (human player) or null: see user_control.gd
var prof = null            # Profiler or null; set it to time the sections of step()

var phase := "restart"     # play, restart, goal, halftime, fulltime
var restart: Dictionary = {}
var phase_t := 0.0
var clock := 0.0           # match seconds
var _pending_flinch: Array = []      # scheduled face-ball flinches: {id, at}
var half := 1              # 1 or 2: which way the teams attack (extra time reuses 1 and 2)
var period := 1            # 1,2 normal time; 3,4 extra time
var knockout := false      # a drawn knockout match goes to extra time, then penalties
var shootout: Dictionary = {}   # {kicks:[[],[]], taker:int, t:float, winner:int}
var shootout_winner := -1
var score := [0, 0]
var attack_team := 0       # team currently regarded as in possession
var since_turnover := 10.0
var offside_ids: Array = []
var offside_spot := Vector2.ZERO
var ticks := 0
var events: Array = []     # [kind, text] consumed by the HUD
var stats: Array = []
var role_stats: Dictionary = {}
var ball_in_play := 0.0
var last_shot: Dictionary = {}
var pending_advantage: Dictionary = {}
var added_time_seconds := 0.0
var added_time_announced := false
var _variety := 0.0        # tuning.match_variety: how much one match differs from the next
var _opening_team := 0     # who kicked off; the other side starts the second half
var stoppage_seconds := 0.0
var substitutions_used := [0, 0]
var substitution_windows := [0, 0]
var substitution_window_open := [false, false]
var substituted_ids: Array[int] = []
var auto_sub_marks := [0, 0]     # how many scheduled substitution windows each team has used
# Bench: per team a list of {number, role, used}. Built from cfg.teams[t].bench.
var bench: Array = [[], []]
var substitution_log: Array = []     # {team, minute, slot, out_number, in_number}
var pending_subs: Array = [[], []]   # manual requests {out_id, bench_index}, done at the next stoppage
const BENCH_FALLBACK := {"CB": ["FB", "DM"], "FB": ["W", "CB", "DM"], "DM": ["CM", "CB", "AM"], "CM": ["DM", "AM"],
	"AM": ["CM", "W"], "W": ["AM", "FB", "ST"], "ST": ["W", "AM"]}

func setup(config: Dictionary, anim_meta: Dictionary, random_seed: int) -> void:
	cfg = config
	tune = cfg.tuning
	knockout = bool(cfg.get("knockout", false))
	meta = anim_meta
	rng.seed = random_seed
	_variety = float(tune.get("match_variety", 0.0))
	_opening_team = 0
	if _variety > 0.0:
		_opening_team = rng.randi() % 2                  # coin toss
		cfg = config.duplicate()
		cfg.teams = config.teams.duplicate(true)
		for team_cfg in cfg.teams:
			_vary_game_plan(team_cfg)
	if config.has("opening_team"):
		_opening_team = int(config.opening_team)      # a person playing starts the match
	ball.roll_resistance = tune.roll_resistance
	ball.set_surface(_resolve_surface())
	stats = []
	for t in 2:
		var s := {}
		for k in STAT_KEYS:
			s[k] = 0.0
		stats.append(s)
	for role in ROLE_NAMES:
		var s := {}
		for k in ROLE_KEYS:
			s[k] = 0.0
		role_stats[role] = s
	players = []
	for t in 2:
		var formation: Dictionary = cfg.formations[cfg.teams[t].formation]
		for slot in formation:
			var p := SimPlayer.new()
			p.id = players.size()
			p.team = t
			p.slot = slot
			p.shape = formation[slot]
			p.role = p.shape.role
			p.base_r = cfg.roles[p.role].duplicate(true)
			p.personality = String(cfg.teams[t].get("personalities", {}).get(slot, ""))
			_build_individual_profile(p)
			_vary_player(p)
			p.r = p.base_r.duplicate(true)
			p.is_gk = p.role == "GK"
			p.number = int(cfg.teams[t].get("numbers", {}).get(slot, p.id % 11 + 1))
			players.append(p)
	bench = [[], []]
	for t in 2:
		for entry in cfg.teams[t].get("bench", []):
			bench[t].append({"number": int(entry.number), "role": String(entry.role), "used": false})
	referee.role = "REF"
	referee.id = -9
	referee.pos = Vector2(-6, 8)
	for i in 2:
		var ar: SimPlayer = linesmen[i]
		ar.role = "REF"
		ar.id = -10 - i
		ar.pos = Vector2(0.0, (HW + 1.4) * (1.0 if i == 0 else -1.0))
		ar.target = ar.pos
		ar.face = Vector2(0.0, -1.0 if i == 0 else 1.0)
	shape.setup(self)
	for p in players:
		p.pos = shape.kickoff_position(self, p, _opening_team)
		p.target = p.pos
		p.face = Vector2(dir(p.team), 0)
	feet.setup(self, cfg)
	start_restart("kickoff", _opening_team, Vector2.ZERO)


# Read-only calibration snapshot for batch-simulation tooling and debug overlays.
# A single match is noisy; use many deterministic seeds before comparing with league baselines.
func quality_snapshot() -> Dictionary:
	var goals_total := 0
	var shots_total := 0.0
	var on_target_total := 0.0
	var xg_total := 0.0
	var passes_total := 0.0
	var passes_ok_total := 0.0
	var crosses_total := 0.0
	var tackles_total := 0.0
	var interceptions_total := 0.0
	var team_rows: Array = []
	for team in 2:
		var row: Dictionary = stats[team]
		goals_total += int(score[team])
		shots_total += float(row.get("shots", 0.0))
		on_target_total += float(row.get("on_target", 0.0))
		xg_total += float(row.get("xg", 0.0))
		passes_total += float(row.get("passes", 0.0))
		passes_ok_total += float(row.get("passes_ok", 0.0))
		crosses_total += float(row.get("crosses", 0.0))
		tackles_total += float(row.get("tackles", 0.0))
		interceptions_total += float(row.get("interceptions", 0.0))
		team_rows.append({
			"team": team,
			"goals": int(score[team]),
			"shots": float(row.get("shots", 0.0)),
			"on_target": float(row.get("on_target", 0.0)),
			"xg": float(row.get("xg", 0.0)),
			"passes": float(row.get("passes", 0.0)),
			"passes_ok": float(row.get("passes_ok", 0.0)),
			"pass_completion": float(row.get("passes_ok", 0.0)) / maxf(1.0, float(row.get("passes", 0.0)))
		})
	var minutes := maxf(clock / 60.0, 1.0)
	return {
		"elapsed_minutes": minutes,
		"goals": goals_total,
		"shots": shots_total,
		"shots_per_90": shots_total * 90.0 / minutes,
		"goals_per_90": float(goals_total) * 90.0 / minutes,
		"shot_conversion": float(goals_total) / maxf(1.0, shots_total),
		"on_target_rate": on_target_total / maxf(1.0, shots_total),
		"xg": xg_total,
		"xg_per_shot": xg_total / maxf(1.0, shots_total),
		"passes": passes_total,
		"pass_completion": passes_ok_total / maxf(1.0, passes_total),
		"crosses": crosses_total,
		"tackles": tackles_total,
		"interceptions": interceptions_total,
		"teams": team_rows
	}

# `tuning.pitch_surface` pins a surface; "auto" derives it from the Phase 9
# environment so rain / a wet pitch really change how the ball skids and rolls.
func _resolve_surface() -> String:
	var wanted := String(tune.get("pitch_surface", "auto"))
	if wanted != "auto":
		return wanted
	var env: Dictionary = cfg.get("environment", {})
	if String(env.get("weather", "clear")) == "rain" or float(env.get("moisture", 0.0)) >= 0.55:
		return "wet_grass"
	return "grass"

# Phase 11: create a stable individual from role archetypes plus deterministic variation.
# Existing gameplay reads p.r, so technical/physical attributes are mapped into those
# established simulation fields rather than introducing a parallel unused rating set.
func _build_individual_profile(p, salt: int = 0) -> void:
	var seed_id: int = p.id + 1 + salt + p.team * 37
	var role: Dictionary = p.base_r
	var technical_keys := ["passing", "shooting", "dribbling", "control", "crossing", "tackling", "heading", "weak_foot"]
	var physical_keys := ["acceleration", "speed", "strength", "stamina", "agility", "balance", "jumping", "recovery"]
	p.technical = {}
	p.physical = {}
	for i in technical_keys.size():
		var key: String = technical_keys[i]
		var source_key := key
		if key == "shooting": source_key = "shooting"
		var fallback := float(role.get(source_key, role.get("control", 0.65)))
		if key == "crossing": fallback = clampf(float(role.get("cross_w", 0.5)) * 0.5 + 0.45, 0.0, 1.0)
		if key == "weak_foot": fallback = 0.55
		p.technical[key] = clampf(fallback + _profile_variation(seed_id, i) * 0.75, 0.05, 0.99)
	for i in physical_keys.size():
		var key: String = physical_keys[i]
		var fallback := 0.65
		match key:
			"acceleration": fallback = float(role.get("accel", 4.5)) / 7.0
			"speed": fallback = float(role.get("top_speed", 6.0)) / 10.0
			"strength": fallback = float(role.get("strength", 0.65))
			"balance": fallback = float(role.get("balance", 0.65))
			"stamina": fallback = 0.72
			"agility": fallback = clampf(float(role.get("balance", 0.65)) * 0.55 + float(role.get("accel", 4.5)) / 14.0, 0.0, 1.0)
			"jumping": fallback = clampf(float(role.get("height", 1.0)) * 0.55 + float(role.get("heading", 0.65)) * 0.45, 0.0, 1.0)
			"recovery": fallback = 0.68
		p.physical[key] = clampf(fallback + _profile_variation(seed_id, i + 19) * 0.65, 0.05, 0.99)
	# Map the new attributes to the existing simulation contract.
	p.base_r.passing = p.technical.passing
	p.base_r.shooting = p.technical.shooting
	p.base_r.dribbling = p.technical.dribbling
	p.base_r.control = p.technical.control
	p.base_r.tackling = p.technical.tackling
	p.base_r.heading = p.technical.heading
	p.base_r.shoot_w = lerpf(0.72, 1.28, p.technical.shooting)
	p.base_r.dribble_w = lerpf(0.72, 1.28, p.technical.dribbling)
	p.base_r.cross_w = lerpf(0.25, 1.25, p.technical.crossing)
	p.base_r.accel = lerpf(3.0, 7.0, p.physical.acceleration)
	p.base_r.top_speed = lerpf(5.2, 9.2, p.physical.speed)
	p.base_r.strength = p.physical.strength
	p.base_r.balance = p.physical.balance
	# `height` is body size only (stature / reference stature) because the view draws
	# the player at that scale. Leaping ability is its own factor; it used to be folded
	# into `height`, which made good jumpers up to 8% taller on screen.
	p.base_r.height = float(role.get("height", 1.0))
	p.base_r.aerial = lerpf(0.96, 1.08, p.physical.jumping)
	p.mental = _individual_mental_profile(p, salt)
	var age_variation := int(_profile_roll(seed_id, 41) * 9.0)
	p.age = int(cfg.get("player_development", {}).get("default_age", 25)) + age_variation - 4
	p.potential = clampf(67.0 + _profile_roll(seed_id, 42) * 30.0, 55.0, 97.0)
	p.form = clampf(0.48 + _profile_variation(seed_id, 43) * 0.25, 0.25, 0.75)
	p.confidence = clampf(0.62 + _profile_variation(seed_id, 44) * 0.2, 0.35, 0.9)
	p.morale = clampf(0.65 + _profile_variation(seed_id, 45) * 0.15, 0.4, 0.9)
	p.condition = 1.0
	p.individual = {
		"dominant_foot": "left" if _profile_variation(seed_id, 46) > 0.035 else "right",
		"preferred_position": p.role,
		"height": float(p.base_r.get("height", 1.0)) * lerpf(0.952, 1.045, _profile_roll(seed_id, 47)),   # about -9 to +8 cm round the role's mean (tall and short men both exist)
		"weight": float(p.base_r.get("mass", 72.0)) * lerpf(0.94, 1.06, _profile_roll(seed_id, 48)),
		"movement_style": "agile" if p.physical.agility > 0.76 else "powerful" if p.physical.strength > 0.78 else "balanced",
		"personality": p.personality
	}
	p.base_r.height = float(p.individual.height)
	p.base_r.mass = float(p.individual.weight)

# No two matches alike: each side turns up with its own take on its game plan, and every
# player has a day of his own. Drawn from the match RNG, so one seed still replays exactly.
func _vary_game_plan(team_cfg: Dictionary) -> void:
	var tactics: Dictionary = team_cfg.get("tactics", {})
	for key in ["passing_directness", "tempo", "width", "line_height", "pressing_intensity",
			"support_distance", "creative_freedom", "defensive_aggression", "attacking_runs"]:
		tactics[key] = clampf(float(tactics.get(key, 0.55)) + rng.randf_range(-0.18, 0.18) * _variety, 0.1, 0.95)
	if rng.randf() < 0.35 * _variety:
		tactics["mentality"] = ["balanced", "positive", "attacking", "cautious"][rng.randi() % 4]
	if rng.randf() < 0.3 * _variety:
		tactics["attacking_style"] = ["balanced", "possession", "direct", "counter"][rng.randi() % 4]
	team_cfg["tactics"] = tactics

# What he likes to do (shoot, dribble, cross, take risks) swings a lot from day to day;
# how well he does it only a little.
func _vary_player(p) -> void:
	if _variety <= 0.0:
		return
	for key in ["shoot_w", "dribble_w", "cross_w", "risk", "clear_w"]:
		if p.base_r.has(key):
			p.base_r[key] = float(p.base_r[key]) * (1.0 + rng.randf_range(-0.3, 0.3) * _variety)
	for key in ["passing", "shooting", "dribbling", "control"]:
		p.base_r[key] = clampf(float(p.base_r[key]) + rng.randf_range(-0.06, 0.06) * _variety, 0.05, 0.99)
	for key in ["flair", "creativity", "risk_taking", "aggression"]:
		if p.mental.has(key):
			p.mental[key] = clampf(float(p.mental[key]) + rng.randf_range(-0.2, 0.2) * _variety, 0.05, 0.99)
	p.form = clampf(p.form + rng.randf_range(-0.25, 0.25) * _variety, 0.2, 0.8)
	p.confidence = clampf(p.confidence + rng.randf_range(-0.2, 0.2) * _variety, 0.35, 0.9)

func _profile_variation(seed_id: int, channel: int) -> float:
	return sin(float(seed_id * 7919 + channel * 104729) * 0.0174533) * 0.055

func _profile_roll(seed_id: int, channel: int) -> float:
	return absf(sin(float(seed_id * 3571 + channel * 65537) * 0.013579))

# Dynamic match form/confidence influence actual skills, while the baseline remains
# unchanged so repeated refreshes cannot compound attribute modifiers.
func _refresh_player_performance(p) -> void:
	p.r = p.base_r.duplicate(true)
	var form_factor := lerpf(0.965, 1.035, p.form)
	var confidence_factor := lerpf(0.975, 1.025, p.confidence)
	var age_decline := lerpf(1.0, 0.91, clampf((float(p.age) - 30.0) / 12.0, 0.0, 1.0))
	var morale_factor := lerpf(0.99, 1.01, p.morale)
	var factor: float = form_factor * confidence_factor * morale_factor * p.condition * age_decline
	for key in ["passing", "shooting", "dribbling", "control", "tackling", "heading", "top_speed", "accel"]:
		if p.r.has(key):
			p.r[key] = float(p.r[key]) * factor

# Called by career/match-result systems between matches. Rating is 0..10.
func update_player_form(player_id: int, rating: float, confidence_delta: float = 0.0) -> void:
	if player_id < 0 or player_id >= players.size(): return
	var p = players[player_id]
	p.form = clampf(lerpf(p.form, clampf(rating / 10.0, 0.0, 1.0), 0.28), 0.0, 1.0)
	p.confidence = clampf(p.confidence + confidence_delta, 0.0, 1.0)
	p.morale = clampf(lerpf(p.morale, p.form, 0.12), 0.0, 1.0)

# Between-match recovery. Hours are elapsed real/career hours, not simulation ticks.
func recover_player(player_id: int, hours: float) -> void:
	if player_id < 0 or player_id >= players.size(): return
	var p = players[player_id]
	var recovery_rate := float(p.physical.get("recovery", 0.68))
	p.condition = clampf(p.condition + maxf(0.0, hours) / 36.0 * recovery_rate, 0.0, 1.0)
	p.fatigue = maxf(0.0, p.fatigue - maxf(0.0, hours) / 24.0 * recovery_rate * 0.12)

# Off-season growth is bounded by potential and age. Focus: technical, physical, mental.
func develop_player(player_id: int, focus: String, training_points: float) -> void:
	if player_id < 0 or player_id >= players.size(): return
	var p = players[player_id]
	var age_factor := clampf((30.0 - float(p.age)) / 12.0, 0.0, 1.0)
	var headroom := maxf(0.0, (p.potential - _overall_rating(p)) / 100.0)
	var gain := clampf(training_points, 0.0, 100.0) * 0.0008 * age_factor * headroom
	var target: Dictionary = {}
	if focus == "technical":
		target = p.technical
	elif focus == "physical":
		target = p.physical
	elif focus == "mental":
		target = p.mental
	else:
		return
	for key in target:
		target[key] = clampf(float(target[key]) + gain, 0.0, 1.0)
	p.development_xp += training_points
	if focus == "technical":
		p.base_r.passing = p.technical.get("passing", p.base_r.passing)
		p.base_r.shooting = p.technical.get("shooting", p.base_r.shooting)
		p.base_r.dribbling = p.technical.get("dribbling", p.base_r.dribbling)
		p.base_r.control = p.technical.get("control", p.base_r.control)
		p.base_r.tackling = p.technical.get("tackling", p.base_r.tackling)
		p.base_r.heading = p.technical.get("heading", p.base_r.heading)
		p.base_r.shoot_w = lerpf(0.72, 1.28, p.technical.get("shooting", 0.65))
		p.base_r.dribble_w = lerpf(0.72, 1.28, p.technical.get("dribbling", 0.65))
		p.base_r.cross_w = lerpf(0.25, 1.25, p.technical.get("crossing", 0.5))
	elif focus == "physical":
		p.base_r.top_speed = lerpf(5.2, 9.2, p.physical.get("speed", 0.65))
		p.base_r.accel = lerpf(3.0, 7.0, p.physical.get("acceleration", 0.65))
		p.base_r.strength = p.physical.get("strength", p.base_r.strength)
		p.base_r.balance = p.physical.get("balance", p.base_r.balance)

# Advance one career season. Development is applied before age-related decline.
func advance_player_season(player_id: int, focus: String, training_points: float) -> void:
	if player_id < 0 or player_id >= players.size(): return
	var p = players[player_id]
	develop_player(player_id, focus, training_points)
	p.age += 1
	if p.age > int(cfg.get("player_development", {}).get("physical_decline_age", 30)):
		var decline := minf(0.012, 0.0012 * float(p.age - 30))
		for key in p.physical:
			p.physical[key] = maxf(0.2, float(p.physical[key]) - decline)
		p.base_r.top_speed = lerpf(5.2, 9.2, p.physical.speed)
		p.base_r.accel = lerpf(3.0, 7.0, p.physical.acceleration)
	# Form and confidence naturally regress toward a neutral baseline over a season.
	p.form = lerpf(p.form, 0.5, 0.18)
	p.confidence = lerpf(p.confidence, 0.6, 0.12)

func _overall_rating(p) -> float:
	var total := 0.0
	var count := 0
	for group in [p.technical, p.physical, p.mental]:
		for value in group.values():
			total += float(value)
			count += 1
	return total / maxf(1.0, float(count)) * 100.0

# Role archetypes provide the baseline; a small deterministic per-player
# variation prevents eleven players from sharing identical mental profiles.
func _individual_mental_profile(p, salt: int = 0) -> Dictionary:
	var profiles: Dictionary = cfg.get("mental_profiles", {})
	var base: Dictionary = profiles.get(p.role, {})
	var keys := [
		"vision", "decisions", "anticipation", "composure", "positioning",
		"teamwork", "leadership", "flair", "work_rate", "aggression", "creativity",
		"concentration", "awareness", "tactical_discipline", "reactions",
		"risk_taking", "attack_bias"
	]
	var result: Dictionary = {}
	for i in keys.size():
		var key: String = keys[i]
		var fallback := 0.65
		if key == "creativity":
			fallback = float(base.get("flair", 0.5))
		elif key == "awareness":
			fallback = (float(base.get("vision", 0.65)) + float(base.get("anticipation", 0.65))) * 0.5
		elif key == "concentration" or key == "tactical_discipline":
			fallback = float(base.get("decisions", 0.65))
		elif key == "reactions":
			fallback = float(base.get("anticipation", 0.65))
		elif key == "risk_taking" or key == "attack_bias":
			fallback = 0.5                    # neutral until a personality moves it
		var baseline := float(base.get(key, fallback))
		var variation := sin(float((p.id + 1 + salt) * 17 + i * 31) * 12.9898) * 0.035
		result[key] = clampf(baseline + variation, 0.05, 0.99)
	# Personality (Phase 2.9): a named, data-driven set of deltas on top of the role
	# archetype, so two centre-backs or two midfielders no longer think alike.
	var trait_set: Dictionary = personality_deltas(p.personality)
	for key in trait_set:
		result[key] = clampf(float(result.get(key, 0.5)) + float(trait_set[key]), 0.03, 0.99)
	return result

# Deltas for a personality name; unknown or empty names change nothing.
func personality_deltas(name: String) -> Dictionary:
	if name == "":
		return {}
	var table: Dictionary = cfg.get("personalities", {})
	if not table.has(name):
		push_warning("Unknown personality '%s' in match.json" % name)
		return {}
	return table[name]

# ------------------------------------------------------------------ geometry
# True for the one outfield player a person is controlling right now.
func user_controls(p) -> bool:
	return user != null and user.controls(p)

func dir(team: int) -> float:
	return 1.0 if (team == 0) == (half == 1) else -1.0

func local(p: Vector2, team: int) -> Vector2:
	return p * dir(team)

func world(u: float, lat: float, team: int) -> Vector2:
	return Vector2(u, lat) * dir(team)

func goal_of(team: int) -> Vector2:          # the goal this team attacks
	return Vector2(HL * dir(team), 0)

# Team style knob (possession / transition profile), default neutral.
func style(team: int, key: String) -> float:
	var st: Dictionary = cfg.teams[team].get("style", {})
	return float(st.get(key, 1.0))

func team_players(team: int) -> Array:
	var active: Array = []
	for p in players:
		if p.team == team and not p.dismissed:
			active.append(p)
	active.sort_custom(func(a, b): return (a.is_gk and not b.is_gk) or (a.is_gk == b.is_gk and a.id < b.id))
	return active

func team_player(team: int, index: int) -> SimPlayer:
	var active: Array = team_players(team)
	if active.is_empty():
		return players[clampi(team * 11, 0, players.size() - 1)]
	return active[clampi(index, 0, active.size() - 1)]

func nearest_distance(at: Vector2, team: int) -> float:
	var best := 1e9
	for p in team_players(team):
		best = minf(best, p.pos.distance_squared_to(at))
	return sqrt(best)

# Deepest position an opponent of `team` may be passed to without being offside (team-local u).
func offside_line(team: int) -> float:
	var first := -1e9
	var second := -1e9
	for q in team_players(1 - team):
		var u: float = local(q.pos, team).x
		if u > first:
			second = first
			first = u
		elif u > second:
			second = u
	return maxf(maxf(second, local(ball.ground(), team).x), 0.0)

func gauss(sigma: float) -> float:
	return rng.randfn(0.0, sigma)

# ------------------------------------------------------------------ actions
func start_action(p: SimPlayer, name: String, rate: float, data: Dictionary = {}) -> void:
	var info: Dictionary = meta[name]
	p.action = name
	p.act_t = 0.0
	p.act_rate = rate
	p.act_len = float(info.length) / rate
	p.act_contact = float(info.contact) / rate
	p.act_fired = false
	p.act = data
	p.act_serial += 1
	if feet.enabled and name in FootPhysics.KICKS:
		feet.begin_kick_action(self, p, name, data)

func end_action(p: SimPlayer) -> void:
	feet.end_action(p)
	p.action = ""
	p.act = {}
	p.ik_weight = 0.0

# ------------------------------------------------------------------ possession
func give_ball(p: SimPlayer, in_hands: bool = false) -> void:
	if ball.owner == p.id:
		return
	handball(p)
	if phase != "play":
		return
	var passed := ball.kind in ["pass", "cross", "throw", "header", "clear"]
	if passed and offside_ids.has(p.id):
		call_offside(p)
		return
	offside_ids = []
	if passed and ball.from_id >= 0 and ball.from_id != p.id:
		if players[ball.from_id].team == p.team:
			if ball.kind in ["pass", "cross"]:
				stats[players[ball.from_id].team].passes_ok += 1
		else:
			stats[p.team].interceptions += 1
			role_stats[p.role].interceptions += 1
	if p.team != attack_team:
		attack_team = p.team
		since_turnover = 0.0
	var incoming := ball.vel
	p.arrived_kind = String(ball.kind)
	p.arrived_pace = Vector2(incoming.x, incoming.z).length()
	ball.owner = p.id
	ball.held = in_hands
	# A first touch cushions the ball but never kills it: what is left of its pace
	# (more when it arrives hard, high or at a poor receiver) carries it away.
	var soft := Vector2.ZERO
	if not in_hands:
		var arriving := Vector2(incoming.x, incoming.z) - p.vel
		var control: float = p.r.control
		var absorb := clampf(0.985 - 0.2 * (1.0 - control) - 0.003 * arriving.length() - (0.05 if ball.pos.y > 0.5 else 0.0), 0.6, 0.985)
		var left := arriving * (1.0 - absorb)
		left = left.rotated(gauss(0.08 * (1.1 - control) * (1.0 + arriving.length() / 18.0)))
		soft = p.vel + left
	ball.vel = Vector3(soft.x, 0.0, soft.y)
	ball.last_id = p.id
	ball.last_team = p.team
	ball.kind = "loose"
	ball.target_id = -1
	ball.from_id = -1
	keeper.cancel_shot(self)
	decisions.on_gain(self, p, incoming)

# Lets the ball go with velocity `v`.
func release(p: SimPlayer, v: Vector3, kind: String, target_id: int = -1, check_offside: bool = true,
		turn: Vector3 = Vector3.INF) -> void:
	ball.owner = -1
	ball.held = false
	if phase == "restart" and String(restart.get("type", "")) == "throwin":
		ball.pos.x = clampf(ball.pos.x, -HL + 0.15, HL - 0.15)
		ball.pos.z = clampf(ball.pos.z, -HW + 0.20, HW - 0.20)
		if absf(ball.pos.z) >= HW - 1.0 and v.z * ball.pos.z > 0.0:
			v.z = -v.z
	if feet.enabled and p.action in FootPhysics.KICKS and not p.is_gk and kind in ["pass", "through", "cross", "shot", "long", "clear"]:
		v = feet.strike(self, p, v)      # a real boot, a real impulse (speed capped by the leg)
	ball.vel = v
	if turn.is_finite():
		ball.spin = turn
	else:
		ball.spin = ball.rolling_spin(v) if ball.pos.y < Ball.R + 0.05 and v.y < 0.6 else Vector3.ZERO
	ball.woodwork = 0.0
	ball.struck(v.length())
	ball.kind = kind
	ball.from_id = p.id
	ball.last_id = p.id
	ball.last_team = p.team
	ball.target_id = target_id
	ball.flight += 1
	ball.age = 0.0
	p.touch_cd = 0.45
	offside_ids = []
	if check_offside and kind in ["pass", "cross", "header", "clear"]:
		var limit := offside_line(p.team)
		for q in team_players(p.team):
			if q != p and local(q.pos, p.team).x > limit + 0.25:
				offside_ids.append(q.id)
	# Phase 5: the receiver does not adjust the instant the ball leaves the boot - a
	# pass played to him is met after the expected-band reaction delay (adjust steps,
	# open body, cushion), and a pass that arrives from outside his view is a surprise
	# and uses the slower band. While frozen, the shape layer keeps his last target.
	if target_id >= 0 and target_id != p.id and target_id < players.size():
		var r: SimPlayer = players[target_id]
		r.react_freeze = clock
		r.react_blind = false
		if not r.down() and not r.busy() and not r.is_gk:
			var seen := TacticalAwareness.ball_seen(self, r)
			var band: Array = tune.get("react_expected", [0.25, 0.15]) if seen else tune.get("react_surprise", [0.40, 0.25])
			r.react_freeze = clock + TacticalAwareness.reaction_delay(self, r, band)
			r.react_blind = not seen
	shape.invalidate()
	if phase == "restart":
		if not waiting_for_kickoff():
			stoppage_seconds += minf(phase_t, 45.0)
		phase = "play"
		substitution_window_open = [false, false]
	if kind == "shot":
		keeper.on_shot(self, p)

func loose(p: SimPlayer, v: Vector3) -> void:
	release(p, v, "loose", -1, false)

# A touch that changes who played the ball last without controlling it.
# Phase 4: the touch is a physical impulse on the ball (new velocity minus the
# velocity it arrived with, and a spin change), applied through Ball.apply_impulse
# so every foot contact shares one path, releases possession and feeds the
# impact signal that the view uses.
func deflect(p: SimPlayer, v: Vector3) -> void:
	var spin_after := ball.spin * 0.25 + Vector3(gauss(9.0), gauss(9.0), gauss(9.0))
	ball.apply_impulse(v - ball.vel, spin_after - ball.spin)
	_after_touch(p)
	_surprise(ball.ground(), p.id)

# A deflection or a body block is a surprise (PLAYER_REALISM_PLAN Phase 5): within ~12 m
# everyone who did not see it coming holds his run for the surprise reaction band; those
# with their back to it are also excluded from loose-ball chaser selection until it lifts.
# The toucher himself is exempt — he felt it.
func _surprise(at: Vector2, toucher_id: int) -> void:
	var band: Array = tune.get("react_surprise", [0.40, 0.25])
	for q in players:
		if q.id == toucher_id or q.down() or q.busy() or q.is_gk:
			continue
		if q.pos.distance_to(at) > 12.0:
			continue
		q.react_freeze = clock + TacticalAwareness.reaction_delay(self, q, band)
		q.react_blind = not TacticalAwareness.ball_seen(self, q)

# A shot or pass hitting a body (block, shin, thigh). The body is a solid column
# of BODY_RADIUS: the ball is reflected off it in the frame of the moving player
# with Ball.rebound, so the direction depends on where the ball hit, not on a dice
# roll. `vertical_kick` adds the random lift of a ball glancing off a limb.
const BODY_RADIUS := 0.35
func body_rebound(p: SimPlayer, restitution: float, vertical_kick: float = 0.0) -> void:
	var incoming_speed: float = ball.vel.length()
	var away: Vector2 = ball.ground() - p.pos
	if away.length_squared() < 0.0001:
		away = Vector2(ball.vel.x, ball.vel.z) * -1.0
	if away.length_squared() < 0.0001:
		away = -p.face
	away = away.normalized()
	var surface: Vector2 = p.pos + away * (BODY_RADIUS + Ball.R)
	ball.pos = Vector3(surface.x, ball.pos.y, surface.y)
	var body := Vector3(p.vel.x, 0.0, p.vel.y)
	ball.vel -= body                     # work in the frame of the player
	var hit: float = ball.rebound(Vector3(away.x, 0.0, away.y), restitution, 0.7)
	ball.vel += body
	if hit > 0.0:
		ball.vel.y = absf(ball.vel.y) * restitution
	ball.vel.y += rng.randf() * vertical_kick
	ball.owner = -1
	ball.held = false
	if hit <= 0.0:
		ball.struck(ball.vel.length())  # grazed it: still a touch
	_after_touch(p)
	_surprise(ball.ground(), p.id)
	# A ball striking head/face height (PLAYER_REALISM_PLAN Phase 5): after the face-band
	# delay the struck man flinches — head turned away, arms up. The rebound above is
	# immediate physics; the wince is a human reaction, so it is scheduled, not instant.
	if ball.pos.y > 1.35 and incoming_speed > 8.0 and not p.down() and not p.is_gk:
		var band: Array = tune.get("react_face", [0.25, 0.15])
		_pending_flinch.append({"id": p.id, "at": clock + TacticalAwareness.reaction_delay(self, p, band)})

func _after_touch(p: SimPlayer) -> void:
	ball.last_id = p.id
	ball.last_team = p.team
	ball.kind = "loose"
	ball.from_id = -1
	ball.target_id = -1
	ball.flight += 1
	ball.age = 0.0
	p.touch_cd = 0.4
	offside_ids = []
	keeper.cancel_shot(self)
	shape.invalidate()

# ------------------------------------------------------------------ rules
func call_offside(p: SimPlayer) -> void:
	_flag_offside(p.pos)
	offside_ids = []
	stats[p.team].offsides += 1
	events.append(["offside", "OFFSIDE - INDIRECT FREE KICK"])
	referee.face = (p.pos - referee.pos).normalized()
	start_action(referee, "ref_signal", 1.0, {"variant": "indirect", "face": referee.face})
	start_restart("freekick", 1 - p.team, p.pos, true)

func foul(offender: SimPlayer, victim: SimPlayer, severity: float = 0.25) -> void:
	stats[offender.team].fouls += 1
	var spot: Vector2 = victim.pos
	var can_play_advantage: bool = phase == "play" and pending_advantage.is_empty() and ball.owner >= 0 and players[ball.owner].team == victim.team
	if can_play_advantage and nearest_distance(ball.ground(), 1 - victim.team) > 1.8:
		pending_advantage = {"team": victim.team, "offender": offender.id, "victim": victim.id,
			"spot": spot, "remaining": 2.4, "severity": severity, "progressed": true}
		events.append(["advantage", "ADVANTAGE"])
		referee.face = (spot - referee.pos).normalized()
		start_action(referee, "ref_signal", 1.0, {"variant": "advantage", "face": referee.face})
	else:
		_award_foul(offender, victim, spot, severity)
	var way := victim.pos - offender.pos
	var shove: Vector2 = way.normalized() * 1.5 if way.length() > 0.01 else victim.face
	# Only a sliding challenge puts a man on the grass; other fouls just unbalance him.
	if offender.action == "slide":
		knock_down(victim, shove)
	else:
		stagger(victim, shove)

func _award_foul(offender: SimPlayer, victim: SimPlayer, spot: Vector2, severity: float) -> void:
	events.append(["foul", "FOUL"])
	var referee_look: Vector2 = spot - referee.pos
	if referee_look.length_squared() > 0.04:
		referee.face = referee_look.normalized()
		var players_look := -referee_look.normalized()
		offender.face = players_look
		victim.face = players_look
	var event_start := events.size()
	_apply_discipline(offender, severity)
	var l: Vector2 = local(spot, victim.team)
	if l.x > 36.0 and absf(l.y) < 20.16:
		events.append(["penalty", "PENALTY!"])
		start_restart("penalty", victim.team, world(41.5, 0.0, victim.team))
	else:
		start_restart("freekick", victim.team, spot)
	var award_dir := Vector2(float(dir(victim.team)), 0.0)
	var left_of_referee := Vector2(-referee.face.y, referee.face.x)
	var forward_component := referee.face.dot(award_dir)
	var lateral_component := left_of_referee.dot(award_dir)
	var direction := "forward"
	if absf(forward_component) >= absf(lateral_component):
		direction = "forward" if forward_component >= 0.0 else "back"
	else:
		direction = "left" if lateral_component >= 0.0 else "right"
	var signal_variant := "whistle_" + direction
	for i in range(event_start, events.size()):
		if events[i][0] == "yellow":
			signal_variant = "yellow"
		elif events[i][0] == "red":
			signal_variant = "red"
	# A card is shown slowly enough for the captured gesture (about 2.3 s); whistles keep the quick signal.
	start_action(referee, "ref_signal", 0.42 if signal_variant in ["yellow", "red"] else 1.0, {"variant": signal_variant, "face": referee.face})

func _apply_discipline(offender: SimPlayer, severity: float) -> void:
	if offender.dismissed:
		return
	var aggression: float = float(offender.r.get("aggression", 0.5))
	var danger: float = clampf(severity + aggression * 0.08, 0.0, 1.0)
	if danger > 0.94 and rng.randf() < 0.12:
		_send_off(offender, "RED CARD")
		return
	var yellow_chance: float = clampf(0.06 + danger * 0.48, 0.06, 0.58)
	if rng.randf() < yellow_chance:
		_book_yellow(offender)

func _book_yellow(offender: SimPlayer) -> void:
	if offender.dismissed:
		return
	offender.yellow_cards += 1
	if offender.yellow_cards >= 2:
		_send_off(offender, "SECOND YELLOW - RED CARD")
	else:
		events.append(["yellow", "YELLOW CARD"])

func _send_off(p: SimPlayer, message: String) -> void:
	if ball.owner == p.id:
		loose(p, ball.vel)
	p.red_card = true
	p.dismissed = true
	p.action = ""
	p.act = {}
	p.vel = Vector2.ZERO
	p.pending = {}
	p.touch_prep = 0.0
	p.pos = world(-60.0, 40.0 + float(p.team) * 4.0, p.team)
	p.target = p.pos
	if p.is_gk:
		var active: Array = team_players(p.team)
		if not active.is_empty():
			var replacement: SimPlayer = active[0]
			replacement.is_gk = true
			replacement.role = "GK"
			replacement.r = cfg.roles.get("GK", replacement.r).duplicate(true)
			replacement.shape = replacement.shape.duplicate(true)
			replacement.shape["role"] = "GK"
			replacement.personality = ""
			replacement.mental = _individual_mental_profile(replacement)
			end_action(replacement)
			replacement.pending = {}
			replacement.vel = Vector2.ZERO
			replacement.target = world(-50.5, 0.0, replacement.team)
	events.append(["red", message])

func _update_advantage(dt: float) -> void:
	if pending_advantage.is_empty():
		return
	pending_advantage.remaining = float(pending_advantage.remaining) - dt
	var team: int = int(pending_advantage.team)
	if ball.owner >= 0 and players[ball.owner].team != team:
		var offender: SimPlayer = players[int(pending_advantage.offender)]
		var victim: SimPlayer = players[int(pending_advantage.victim)]
		var spot: Vector2 = pending_advantage.spot
		var severity: float = float(pending_advantage.severity)
		pending_advantage = {}
		_award_foul(offender, victim, spot, severity)
	elif float(pending_advantage.remaining) <= 0.0:
		var offender: SimPlayer = players[int(pending_advantage.offender)]
		var severity: float = float(pending_advantage.severity)
		pending_advantage = {}
		_apply_discipline(offender, severity)
		events.append(["advantage_played", "ADVANTAGE PLAYED"])

func _restore_advantage() -> bool:
	if pending_advantage.is_empty():
		return false
	var offender: SimPlayer = players[int(pending_advantage.offender)]
	var victim: SimPlayer = players[int(pending_advantage.victim)]
	var spot: Vector2 = pending_advantage.spot
	var severity: float = float(pending_advantage.severity)
	pending_advantage = {}
	_award_foul(offender, victim, spot, severity)
	return true

func handball(p: SimPlayer) -> void:
	if phase != "play" or p.is_gk or ball.last_team == p.team or ball.from_id < 0:
		return
	if ball.pos.y < 0.72 or ball.pos.y > 1.85 or ball.vel.length() < 5.0:
		return
	if rng.randf() > 0.012:
		return
	var opponent: SimPlayer = players[ball.from_id]
	events.append(["handball", "HANDBALL - DIRECT FREE KICK"])
	stats[p.team].fouls += 1
	_award_foul(p, opponent, p.pos, 0.2)

# External match-management hook. The visual identity stays attached to the slot;
# the replacement receives a fresh role profile and the outgoing player is recorded.
func begin_substitution_window(team: int) -> bool:
	if team < 0 or team > 1 or substitution_windows[team] >= 3 or substitution_window_open[team] or not phase in ["restart", "halftime", "goal"]:
		return false
	substitution_windows[team] += 1
	substitution_window_open[team] = true
	events.append(["sub_window", "SUBSTITUTION WINDOW"])
	return true

func end_substitution_window(team: int) -> void:
	if team >= 0 and team <= 1:
		substitution_window_open[team] = false

# Index in bench[team] of the substitute who suits `role`, or -1 when nobody is left.
# Exact role first, then the closest neighbouring roles; a keeper only for a keeper.
func pick_bench(team: int, role: String) -> int:
	var order: Array = [role] + BENCH_FALLBACK.get(role, [])
	for want in order:
		for i in bench[team].size():
			if not bench[team][i].used and bench[team][i].role == want:
				return i
	if role == "GK":
		return -1
	for i in bench[team].size():
		if not bench[team][i].used and bench[team][i].role != "GK":
			return i
	return -1

func make_substitution(team: int, outgoing_id: int, incoming_profile: Dictionary = {}, bench_index: int = -1) -> bool:
	if team < 0 or team > 1 or substitutions_used[team] >= 5 or not substitution_window_open[team]:
		return false
	if outgoing_id < team * 11 or outgoing_id >= team * 11 + 11:
		return false
	if substituted_ids.has(outgoing_id):
		return false
	var p: SimPlayer = players[outgoing_id]
	if p.dismissed:
		return false
	# A configured bench is the only source of replacements; without one (old data)
	# the slot just gets a fresh player with no shirt change.
	var chosen := bench_index
	if not bench[team].is_empty():
		if chosen < 0 or chosen >= bench[team].size() or bench[team][chosen].used:
			chosen = pick_bench(team, p.role)
		if chosen < 0:
			return false
		if (bench[team][chosen].role == "GK") != p.is_gk:
			return false
	var out_number := p.number
	p.base_r = (incoming_profile if not incoming_profile.is_empty() else cfg.roles.get(p.role, p.base_r)).duplicate(true)
	# The player coming on is a different person: fresh individual attributes and state.
	p.personality = ""
	_build_individual_profile(p, 100 + 7 * int(substitutions_used[team]) + p.sub_serial * 13)
	p.r = p.base_r.duplicate(true)
	p.form = 0.5
	p.confidence = 0.62
	p.morale = 0.65
	_vary_player(p)
	p.r = p.base_r.duplicate(true)
	p.condition = 1.0
	p.injured = false
	p.injury_timer = 0.0
	p.yellow_cards = 0
	p.red_card = false
	p.run_dist = 0.0
	p.fatigue = 0.0
	p.vel = Vector2.ZERO
	p.pending = {}
	p.touch_prep = 0.0
	end_action(p)
	if chosen >= 0:
		bench[team][chosen].used = true
		p.number = int(bench[team][chosen].number)
	p.sub_serial += 1
	substitutions_used[team] += 1
	substituted_ids.append(outgoing_id)
	stoppage_seconds += 20.0
	substitution_log.append({"team": team, "minute": int(clock) / 60, "slot": p.slot, "out_number": out_number, "in_number": p.number})
	events.append(["substitution", "SUBSTITUTION  %s  #%d OFF  #%d ON" % [cfg.teams[team].name, out_number, p.number]])
	return true

# A manager's request (for the UI): carried out at the next stoppage when a window
# can be opened. Returns false for an impossible request.
func request_substitution(team: int, outgoing_id: int, bench_index: int) -> bool:
	if team < 0 or team > 1 or bench_index < 0 or bench_index >= bench[team].size() or bench[team][bench_index].used:
		return false
	if outgoing_id < team * 11 or outgoing_id >= team * 11 + 11 or substituted_ids.has(outgoing_id) or players[outgoing_id].dismissed:
		return false
	if substitutions_used[team] + pending_subs[team].size() >= 5:
		return false
	for r in pending_subs[team]:
		if r.out_id == outgoing_id or r.bench_index == bench_index:
			return false
	if (bench[team][bench_index].role == "GK") != players[outgoing_id].is_gk:
		return false
	pending_subs[team].append({"out_id": outgoing_id, "bench_index": bench_index})
	return true

func _process_requested_substitutions() -> void:
	for team in 2:
		if pending_subs[team].is_empty() or substitutions_used[team] >= 5:
			continue
		if not begin_substitution_window(team):
			continue
		for r in pending_subs[team]:
			make_substitution(team, int(r.out_id), {}, int(r.bench_index))
		pending_subs[team].clear()
		end_substitution_window(team)

# Scheduled substitutions: a coach acts at a stoppage once a window is due.
# Injured players go first, then the most tired (distance run, bookings).
func _auto_substitutions() -> void:
	var rules: Dictionary = cfg.get("substitutions", {})
	if phase != "restart":
		return
	_process_requested_substitutions()
	if not bool(rules.get("enabled", false)):
		return
	var marks: Array = rules.get("windows", [])
	var total := float(tune.half_minutes) * 120.0
	for team in 2:
		var due := 0
		for m in marks:
			if clock >= float(m) * total:
				due += 1
		var injured_waiting := false
		for q in team_players(team):
			if q.injured and not q.is_gk and not substituted_ids.has(q.id):
				injured_waiting = true
		var scheduled: bool = due > auto_sub_marks[team]
		if not scheduled and not (injured_waiting and substitution_windows[team] < 2):
			continue
		if substitutions_used[team] >= 5 or not begin_substitution_window(team):
			continue
		if scheduled:
			auto_sub_marks[team] = due
		var candidates: Array = []
		for q in team_players(team):
			if q.is_gk or substituted_ids.has(q.id):
				continue
			var tired: float = q.run_dist / 13000.0 + 0.12 * q.yellow_cards
			if q.injured:
				tired += 10.0
			if tired > 0.18 or q.injured:
				candidates.append([tired, q.id])
		candidates.sort_custom(func(a, b): return a[0] > b[0])
		var limit := mini(int(rules.get("max_per_window", 2)), 5 - substitutions_used[team])
		for i in mini(limit, candidates.size()):
			make_substitution(team, int(candidates[i][1]))
		end_substitution_window(team)

# Floored: forwards when the force comes from behind, otherwise onto the back.
func knock_down(p: SimPlayer, push: Vector2) -> void:
	if p.down():
		return
	var along := push.dot(p.face)
	# A runner who is tripped pitches forward unless he is met head on.
	var forward := along + p.vel.dot(p.face) * 0.35 > -0.2
	var momentum := p.vel * 0.7 + push
	if ball.owner == p.id and phase == "play":
		p.touch_cd = 1.5
		loose(p, ball.vel * 0.8 + Vector3(push.x, 0.0, push.y) * 0.6)
	p.pending = {}
	p.touch_prep = 0.0
	p.vel = momentum.limit_length(5.5)
	stats[p.team].falls += 1
	if not p.injured and rng.randf() < 0.012:
		p.injured = true
		p.injury_timer = rng.randf_range(90.0, 210.0)
		stoppage_seconds += rng.randf_range(12.0, 28.0)
		events.append(["injury", "INJURY - PLAYER NEEDS ATTENTION"])
	start_action(p, "fall" if forward else "fall_back", 1.0)

# Knocked off balance but still on the feet.
func stagger(p: SimPlayer, push: Vector2) -> void:
	if p.down() or p.action.begins_with("stumble"):
		return
	var along := push.dot(p.face)
	var left := push.dot(Vector2(-p.face.y, p.face.x))
	var clip := "stumble_r" if left < 0.0 else "stumble_l"
	if absf(along) > absf(left):
		clip = "stumble_fwd" if along > 0.0 else "stumble_back"
	if ball.owner == p.id:
		p.pending = {}
		p.touch_prep = 0.0
		if phase == "play" and rng.randf() < 0.35:
			p.touch_cd = 0.8
			loose(p, ball.vel + Vector3(push.x, 0.0, push.y) * 0.5)
	p.vel += push * 0.4
	stats[p.team].stumbles += 1
	start_action(p, clip, 1.2)

func start_restart(type: String, team: int, spot: Vector2, indirect: bool = false) -> void:
	if not shootout.is_empty() and bool(shootout.get("live", false)) and type != "penalty":
		_shootout_result(false)
		return
	# The ball stays where it went dead and is fetched, except between halves and in a shoot-out.
	var dead_pos := ball.pos
	var dead_vel := ball.vel
	var fetched: bool = phase != "halftime" and shootout.is_empty()
	phase = "restart"
	phase_t = 0.0
	spot.x = clampf(spot.x, -HL, HL)
	spot.y = clampf(spot.y, -HW, HW)
	if type == "freekick" or type == "throwin":
		attack_team = team
	restart = {"type": type, "team": team, "spot": spot, "indirect": indirect}
	pending_advantage = {}
	ball.owner = -1
	ball.held = false
	ball.vel = Vector3.ZERO
	ball.spin = Vector3.ZERO
	ball.woodwork = 0.0
	fetched = fetched and Vector2(dead_pos.x, dead_pos.z).distance_to(spot) > 0.8
	if fetched:
		ball.pos = dead_pos
		ball.vel = dead_vel
	else:
		ball.pos = Vector3(spot.x, Ball.R, spot.y)
	ball.kind = "loose"
	ball.from_id = -1
	offside_ids = []
	keeper.cancel_shot(self)
	for p in players:
		p.run_t = 0.0
		p.celebrate = false
		p.pending = {}
		p.touch_prep = 0.0
		if p.action in ["pass", "shot", "cross", "punt", "tackle", "header", "throw_in", "gk_throw", "control", "chest", "stumble_l", "stumble_r", "stumble_fwd", "stumble_back"] or p.action in SKILLS:
			end_action(p)
	restart["taker"] = shape.choose_taker(self, type, team, spot)
	restart["stage"] = "fetch" if fetched else "retreat"
	restart["stage_t"] = 0.0
	attack_team = team
	shape.invalidate()
	_flag_restart(type, team, spot)

func check_lines(before: Vector3) -> void:
	var p := ball.pos
	if absf(p.x) > HL + Ball.R:
		var end := signf(p.x)
		var t := clampf((HL + Ball.R - absf(before.x)) / maxf(0.001, absf(p.x) - absf(before.x)), 0.0, 1.0)
		var cross := before.lerp(p, t)
		var scoring := 0 if dir(0) == end else 1
		if absf(cross.z) < 3.66 and cross.y < 2.44:
			if not pending_advantage.is_empty():
				if scoring != int(pending_advantage.team):
					_restore_advantage()
					return
				var advantage_offender: SimPlayer = players[int(pending_advantage.offender)]
				_apply_discipline(advantage_offender, float(pending_advantage.severity))
				pending_advantage = {}
			score_goal(scoring)
		elif not pending_advantage.is_empty():
			_restore_advantage()
			return
		elif ball.last_team == scoring:
			if not last_shot.is_empty() and last_shot.team == scoring and absf(cross.z) < 12.0:
				players[last_shot.shooter].despair = 2.6
			start_restart("goalkick", 1 - scoring, Vector2(end * (HL - 5.5), signf(cross.z + 0.001) * 5.0))
		else:
			stats[scoring].corners += 1
			events.append(["corner", "CORNER"])
			start_restart("corner", scoring, Vector2(end * (HL - 0.3), signf(cross.z + 0.001) * (HW - 0.3)))
	elif absf(p.z) > HW:
		if absf(before.z) > HW and ball.vel.z * p.z < 0.0:
			return
		if not pending_advantage.is_empty():
			_restore_advantage()
			return
		start_restart("throwin", 1 - ball.last_team, Vector2(p.x, signf(p.z) * HW))

# The goal net is soft: the ball stretches it, is slowed like by a loose spring that
# swallows most of the energy, slides down the cords and drops. It never pulls.
const NET_DEPTH := 2.2        # behind the line, the same as the drawn net
const NET_BACK_H := 2.28
const NET_STIFF := 46.0       # rad/s of the ball against the cords
const NET_DAMP := 0.6        # damping ratio

var _net_touching := false

# A dead ball in or around the goal: fine steps so the net contact is smooth.
func _ball_in_net(dt: float) -> void:
	var steps := 10
	for i in steps:
		ball.integrate(dt / steps)
		_net(dt / steps)

func _net(h: float) -> void:
	var depth := absf(ball.pos.x) - HL
	var half := Ball.POST_Z
	# Only a ball that is inside the goal mouth meets the inside of the net.
	if depth <= 0.0 or absf(ball.pos.z) > half + 0.7 or ball.pos.y > Ball.BAR_Y + 0.6:
		_net_touching = false
		return
	var side := signf(ball.pos.x)
	var roof := lerpf(Ball.BAR_Y, NET_BACK_H, clampf(depth / NET_DEPTH, 0.0, 1.0))
	var panels := [
		[Vector3(side, 0, 0), depth - (NET_DEPTH - Ball.R)],
		[Vector3(0, 0, signf(ball.pos.z)), absf(ball.pos.z) - (half - Ball.R)],
		[Vector3(0, 1, 0), ball.pos.y - (roof - Ball.R)],
	]
	var touching := false
	var hit := 0.0
	for panel in panels:
		var n: Vector3 = panel[0]
		var pen: float = panel[1]
		if pen <= 0.0:
			continue
		touching = true
		var into := ball.vel.dot(n)
		hit = maxf(hit, into)
		# Loose cord gives back far less than it took: the spring is weak on the way out.
		var spring: float = NET_STIFF * NET_STIFF * pen * (1.0 if into > 0.0 else 0.05)
		var push := maxf(0.0, spring + 2.0 * NET_DAMP * NET_STIFF * maxf(into, 0.0))
		ball.vel -= n * push * h
		# The cords grip: the ball loses its slide and spin and runs down them.
		var along := ball.vel - n * ball.vel.dot(n)
		ball.vel -= along * minf(1.0, 4.0 * h)
		ball.spin *= maxf(0.0, 1.0 - 9.0 * h)
		if pen > 0.6:
			ball.pos -= n * (pen - 0.6)
	if touching and not _net_touching and hit > 1.5:
		net_hit = {"at": ball.pos, "speed": hit, "serial": int(net_hit.get("serial", 0)) + 1}
	_net_touching = touching

const CELEBRATE_END := 7.0

# Play restarts only once nobody is still celebrating and every outfield player is back
# in his own half (the scoring side walks back from the corner flag).
func _goal_reset_ready() -> bool:
	for p in players:
		if p.is_gk:
			continue
		if p.celebrate or local(p.pos, p.team).x > 0.5:
			return false
	return true

func score_goal(team: int) -> void:
	if not shootout.is_empty():
		_shootout_result(bool(shootout.get("live", false)) and ball.last_team == team and team == int(shootout.team))
		return
	score[team] += 1
	stats[team].goals += 1
	if not last_shot.is_empty() and last_shot.team == team:
		if not last_shot.counted:
			stats[team].on_target += 1
			last_shot.counted = true
	var scorer := ball.last_id if players[ball.last_id].team == team else -1
	events.append(["goal", "GOAL!  %s" % cfg.teams[team].name])
	referee.face = Vector2(-signf(ball.pos.x), 0.0)
	start_action(referee, "ref_signal", 1.0, {"variant": "goal", "face": referee.face})
	phase = "goal"
	phase_t = 0.0
	restart = {"type": "kickoff", "team": 1 - team, "scorer": scorer, "scoring": team}
	ball.kind = "loose"
	offside_ids = []
	keeper.cancel_shot(self)

# ------------------------------------------------------------------ main step
# One fixed step. The feet follow the bodies and the ball after everything else has moved.
func step(dt: float) -> void:
	var ball_before: Vector3 = ball.pos
	_step_inner(dt)
	_shootout_watch(dt)
	feet.step(self, dt, ball_before)

func _step_inner(dt: float) -> void:
	ticks += 1
	# Form, confidence, morale, age and condition move over minutes, yet this deep-copied every
	# player's whole attribute dictionary on every tick. Each player is refreshed every 6th tick
	# (0.2 s), staggered so the work is spread out.
	for p in players:
		if (ticks + p.id) % 6 == 0:
			_refresh_player_performance(p)
	phase_t += dt
	since_turnover += dt
	for p in players:
		if p.despair > 0.0:
			p.despair = maxf(0.0, p.despair - dt)
		if p.flinch > 0.0:
			p.flinch = maxf(0.0, p.flinch - dt)
	while not _pending_flinch.is_empty() and clock >= float(_pending_flinch[0]["at"]):
		var entry: Dictionary = _pending_flinch.pop_front()
		var hit_p: SimPlayer = players[int(entry["id"])]
		if not hit_p.down() and not hit_p.busy():
			hit_p.flinch = 0.45
			hit_p.flinch_serial += 1
	if phase == "fulltime":
		_move(dt)
		return
	if phase == "halftime":
		if phase_t > 6.0:
			period += 1
			half = ((period - 1) % 2) + 1
			var ko_team := _opening_team if period == 3 else 1 - _opening_team
			for p in players:
				p.pos = shape.kickoff_position(self, p, ko_team)
				p.vel = Vector2.ZERO
				end_action(p)
			added_time_seconds = 0.0
			added_time_announced = false
			stoppage_seconds = 0.0
			start_restart("kickoff", ko_team, Vector2.ZERO)
		return
	if phase == "shootout":
		_step_shootout(dt)
		return
	if not waiting_for_kickoff():
		clock += dt                          # the clock starts when the person kicks off
	_update_advantage(dt)
	for p in players:
		if p.injury_timer > 0.0:
			p.injury_timer = maxf(0.0, p.injury_timer - dt)
			if p.injury_timer == 0.0:
				p.injured = false
	var limit: float = _period_limit()
	if clock >= limit and not added_time_announced:
		added_time_seconds = clampf(stoppage_seconds * 0.45, 30.0, 180.0)
		added_time_announced = true
		var added_minutes: int = maxi(1, ceili(added_time_seconds / 60.0))
		events.append(["added_time", "ADDED TIME +%d" % added_minutes])
	if shootout.is_empty() and clock >= limit + added_time_seconds and phase != "goal" and absf(ball.pos.x) < 30.0:
		var tied: bool = int(score[0]) == int(score[1])
		if period == 1:
			phase = "halftime"
			phase_t = 0.0
			events.append(["half", "HALF TIME"])
		elif period == 2 and knockout and tied:
			phase = "halftime"
			phase_t = 0.0
			events.append(["extra_time", "EXTRA TIME"])
		elif period == 3:
			phase = "halftime"
			phase_t = 0.0
			events.append(["et_half", "EXTRA TIME  HALF TIME"])
		elif period == 4 and knockout and tied:
			_begin_shootout()
		else:
			phase = "fulltime"
			phase_t = 0.0
			events.append(["full", "FULL TIME"])
		ball.owner = -1
		ball.vel = Vector3.ZERO
		return

	if ticks % 3 == 0 or shape.dirty:
		if prof:
			prof.begin("shape")
		shape.update(self, dt * 3.0)
		if prof:
			prof.end("shape")

	match phase:
		"play":
			ball_in_play += dt
			stats[attack_team].possession += dt
			if prof:
				prof.begin("decisions")
			if user != null:
				user.update(self, dt)
			decisions.update(self, dt)
			if prof:
				prof.end("decisions")
				prof.begin("keeper")
			keeper.update(self, dt)
			if prof:
				prof.end("keeper")
				prof.begin("actions")
			_update_actions(dt)
			if user != null:
				user.apply(self, dt)
			if prof:
				prof.end("actions")
				prof.begin("movement")
			_move(dt)
			if prof:
				prof.end("movement")
			# A foul or offside above may already have stopped play.
			if phase == "play":
				if prof:
					prof.begin("ball")
				_update_ball(dt)
				if prof:
					prof.end("ball")
		"restart":
			_auto_substitutions()
			keeper.update_motion_only(self, dt)
			_update_actions(dt)
			if phase == "restart":
				_move(dt)
				_update_restart(dt)
			else:
				_move(dt)
		"goal":
			_ball_in_net(dt)
			ball.woodwork = 0.0
			keeper.update_motion_only(self, dt)
			_update_actions(dt)
			_move(dt)
			if phase_t > CELEBRATE_END + 0.5 and (_goal_reset_ready() or phase_t > 35.0):
				start_restart("kickoff", restart.team, Vector2.ZERO)
	if ticks % 3 == 0:
		_record(dt * 3.0)


# End of the period in match seconds: two normal halves, then two extra-time halves
# of a third of a normal half each.
func _period_limit() -> float:
	var hm: float = float(tune.half_minutes) * 60.0
	if period <= 2:
		return hm * period
	return hm * 2.0 + (hm / 3.0) * float(period - 2)

# ---------------------------------------------------------------- penalty shootout
# Level after extra time. Five kicks each, alternating, ending early once one side cannot
# be caught, then sudden death. Each kick is resolved from the taker's composure and
# finishing against the keeper, and announced through the same event stream.
func _begin_shootout() -> void:
	phase = "shootout"
	phase_t = 0.0
	shootout = {"kicks": [[], []], "taker": 0, "t": 0.0, "winner": -1, "next": [0, 0], "live": false}
	events.append(["shootout", "PENALTY SHOOTOUT"])
	for p in players:
		end_action(p)
		p.vel = Vector2.ZERO
	ball.owner = -1
	ball.vel = Vector3.ZERO

func shootout_score(team: int) -> int:
	var n := 0
	for k in shootout.get("kicks", [[], []])[team]:
		if bool(k):
			n += 1
	return n

func _shootout_decided() -> int:
	var kicks: Array = shootout.kicks
	var a: int = shootout_score(0)
	var b: int = shootout_score(1)
	var ta: int = kicks[0].size()
	var tb: int = kicks[1].size()
	if ta >= 5 and tb >= 5:
		if ta == tb and a != b:
			return 0 if a > b else 1
		return -1
	var left_a: int = 5 - ta
	var left_b: int = 5 - tb
	if a > b + left_b:
		return 0
	if b > a + left_a:
		return 1
	return -1

func _shootout_taker(team: int) -> SimPlayer:
	var order: Array = []
	for p in players:
		if p.team == team and not p.is_gk and not p.dismissed:
			order.append(p)
	if order.is_empty():
		return players[0]
	var idx: int = int(shootout.next[team]) % order.size()
	shootout.next[team] = int(shootout.next[team]) + 1
	return order[idx]

func _step_shootout(dt: float) -> void:
	# Between kicks: the ball settles in the net, everyone else waits in the centre circle.
	_ball_in_net(dt)
	ball.woodwork = 0.0
	keeper.update_motion_only(self, dt)
	_update_actions(dt)
	_move(dt)
	_park_shootout_players(-1)
	shootout.t += dt
	if int(shootout.winner) >= 0:
		if shootout.t > 3.0:
			phase = "fulltime"
			phase_t = 0.0
			events.append(["full", "FULL TIME"])
		return
	if shootout.t > 3.5:
		_shootout_setup(int(shootout.taker))

# Everyone but the taker and the defending keeper stands in the centre circle.
func _park_shootout_players(taker_id: int) -> void:
	var kicking: int = int(shootout.get("team", int(shootout.taker)))
	var i := 0
	for p in players:
		if p.id == taker_id or (p.is_gk and p.team != kicking):
			continue
		var slot := Vector2((-6.0 if p.team == 0 else 6.0), -8.0 + 1.6 * float(i % 11))
		if p.is_gk:
			slot = Vector2((-14.0 if p.team == 0 else 14.0), 0.0)
		i += 1
		p.pos = slot
		p.vel = Vector2.ZERO
		p.target = slot
		p.face = Vector2(float(dir(1 - p.team)), 0.0)

func _shootout_setup(team: int) -> void:
	var taker: SimPlayer = _shootout_taker(team)
	for p in players:
		end_action(p)
	var spot: Vector2 = world(41.5, 0.0, team)
	shootout["team"] = team
	start_restart("penalty", team, spot)
	restart["taker"] = taker.id
	taker.pos = spot - Vector2(float(dir(team)) * 4.0, 0.0)
	taker.vel = Vector2.ZERO
	shootout["taker_id"] = taker.id
	shootout["live"] = true
	shootout["released"] = false
	shootout["kick_t"] = 0.0
	shootout["since_release"] = 0.0
	_park_shootout_players(taker.id)

# Called after every step: spots the outcome of the kick that is in flight.
func _shootout_watch(dt: float) -> void:
	if shootout.is_empty() or not bool(shootout.get("live", false)):
		return
	_park_shootout_players(int(shootout.taker_id))
	var team: int = int(shootout.team)
	shootout.kick_t += dt
	var speed: float = ball.vel.length()
	if speed > 5.0:
		shootout.released = true
	if bool(shootout.released):
		shootout.since_release += dt
		if ball.owner >= 0 and players[ball.owner].team != team:
			_shootout_result(false)
		elif speed < 1.2 and ball.pos.y < 0.5 and shootout.since_release > 0.5:
			_shootout_result(false)
		elif shootout.since_release > 5.0:
			_shootout_result(false)
	elif shootout.kick_t > 16.0:
		_shootout_result(false)   # the kick was never taken

func _shootout_result(scored: bool) -> void:
	if shootout.is_empty() or not bool(shootout.get("live", false)):
		return
	shootout["live"] = false
	var team: int = int(shootout.team)
	shootout.kicks[team].append(scored)
	var tm: Array = cfg.teams
	events.append(["shootout_kick", "%s %s" % [String(tm[team].get("short", "")), "SCORES" if scored else "MISSES"]])
	if scored:
		events.append(["goal", "GOAL!  %s" % tm[team].name])
	var w: int = _shootout_decided()
	shootout.taker = 1 - team
	shootout.t = 0.0
	if w >= 0:
		shootout.winner = w
		shootout_winner = w
	phase = "shootout"
	phase_t = 0.0

func _update_actions(dt: float) -> void:
	for p in players:
		p.tackle_cd = maxf(0.0, p.tackle_cd - dt)
		p.touch_cd = maxf(0.0, p.touch_cd - dt)
		p.protect = maxf(0.0, p.protect - dt)
		p.skill_cd = maxf(0.0, p.skill_cd - dt)
		if p.action == "":
			continue
		p.act_t += dt
		if not p.act_fired and p.act_contact > 0.0 and p.act_t >= p.act_contact:
			p.act_fired = true
			if p.act.has("dead_ball"):
				pass                                # picking up or placing: the restart handles it
			elif p.is_gk and p.action.begins_with("gk_") and p.action != "gk_throw":
				keeper.contact(self, p)
			else:
				decisions.contact(self, p)
		if p.action != "" and p.act_t >= p.act_len:
			if p.action.begins_with("fall"):
				# Back to the feet; the nimble are quicker up.
				start_action(p, "getup" + p.action.trim_prefix("fall"), 0.9 + 0.3 * float(p.r.balance))
			else:
				end_action(p)
	# The central referee is not in the outfield player array, but its one-shot signals
	# use the same action clock and must return to locomotion after the gesture.
	if referee.action != "":
		referee.act_t += dt
		if not referee.act_fired and referee.act_contact > 0.0 and referee.act_t >= referee.act_contact:
			referee.act_fired = true
		if referee.act_t >= referee.act_len:
			end_action(referee)

func _update_ball(dt: float) -> void:
	if ball.owner >= 0:
		var p: SimPlayer = players[ball.owner]
		decisions.carry_ball(self, p, dt)
		var q := ball.pos
		if absf(q.x) > HL + Ball.R or absf(q.z) > HW:
			ball.owner = -1
			ball.held = false
			check_lines(Vector3(clampf(q.x, -HL, HL), q.y, clampf(q.z, -HW, HW)))
		return
	var before := ball.pos
	ball.integrate(dt)
	if ball.woodwork > 0.0:
		ball.woodwork = 0.0
		ball.kind = "loose"
		ball.flight += 1
		keeper.cancel_shot(self)
		shape.invalidate()
		events.append(["post", "OFF THE WOODWORK!"])
	decisions.contest_ball(self, before)
	if phase == "play" and ball.owner < 0:
		check_lines(before)

# A kick-off that is the person's to take: nothing runs on while he decides.
func waiting_for_kickoff() -> bool:
	return phase == "restart" and String(restart.get("type", "")) == "kickoff" \
			and user != null and user.enabled and int(restart.get("team", -1)) == user.team

# ---- the dead ball: fetch it, carry it to the spot, put it down, step back -----------------------
const RUNUP_STOP := {"corner": 1.1, "freekick": 0.55, "penalty": 0.55, "goalkick": 0.55}   # where the run-up ends
const PICKUP_RATE := 1.4

# Where the taker is heading at this moment of the restart.
func dead_ball_target(taker: SimPlayer) -> Vector2:
	var type: String = restart.type
	var spot: Vector2 = restart.spot
	var stand := shape.taker_stand(self, type, taker.team, spot)
	match String(restart.get("stage", "ready")):
		"fetch", "pickup":
			return ball.ground()
		"carry", "place":
			if type != "throwin":     # close enough to set it on the spot
				return spot - (shape.restart_look(self, type, taker.team, spot) - spot).normalized() * 0.45
	return stand

func _restart_stage(stage: String) -> void:
	restart["stage"] = stage
	restart["stage_t"] = 0.0

func _dead_ball(taker: SimPlayer, type: String, spot: Vector2, delay: float, users_kickoff: bool, dt: float) -> void:
	var stage: String = restart.stage
	restart["stage_t"] = float(restart.stage_t) + dt
	var late: bool = float(restart.stage_t) > 10.0           # never let a restart hang
	# The loose ball rolls to rest by itself, held in by the boards and the net.
	if stage == "fetch" or stage == "pickup":
		if absf(ball.pos.x) > HL and absf(ball.pos.z) < Ball.POST_Z + 0.1:
			_ball_in_net(dt)
		else:
			ball.integrate(dt)
		var held_in := Vector2(clampf(ball.pos.x, -HL - 1.9, HL + 1.9), clampf(ball.pos.z, -HW - 1.4, HW + 1.4))
		if held_in != ball.ground():
			ball.pos.x = held_in.x
			ball.pos.z = held_in.y
			ball.vel = Vector3(0.0, ball.vel.y, 0.0)
	var target := dead_ball_target(taker)
	var away := taker.pos.distance_to(target)
	taker.target = target
	taker.pace = 1.5
	taker.hurry = 5.5 if stage != "retreat" else 1.5
	taker.sprint = away > 4.0 and stage != "retreat"
	match stage:
		"fetch":
			if (away < 0.8 and ball.pos.y < 1.0 and not taker.busy()) or late:
				if late:
					taker.pos = target
				taker.vel = Vector2.ZERO
				if away > 0.05:
					taker.face = (target - taker.pos).normalized()
				start_action(taker, "gk_scoop", PICKUP_RATE, {"dead_ball": true, "variant": "dead_ball"})
				_restart_stage("pickup")
		"pickup":
			if taker.act_t >= taker.act_contact or taker.action != "gk_scoop":
				ball.owner = taker.id
				ball.held = true
				ball.vel = Vector3.ZERO
				ball.spin = Vector3.ZERO
				_restart_stage("carry")
		"carry":
			if (away < 0.6 and not taker.busy()) or late:
				if late:
					taker.pos = target
				taker.vel = Vector2.ZERO
				if type == "throwin":
					_restart_stage("retreat")
				else:
					taker.face = (spot - taker.pos).normalized()
					start_action(taker, "gk_scoop", PICKUP_RATE, {"dead_ball": true, "variant": "dead_ball"})
					_restart_stage("place")
		"place":
			if taker.act_t >= taker.act_contact or taker.action != "gk_scoop":
				ball.owner = -1
				ball.held = false
				ball.pos = Vector3(spot.x, Ball.R, spot.y)
				_restart_stage("retreat")
		"retreat":
			if (away < 0.75 and not taker.busy()) or float(restart.stage_t) > 6.5:
				taker.pos = target
				taker.vel = Vector2.ZERO
				ball.owner = taker.id
				ball.held = type == "throwin"
				if type != "throwin":
					ball.pos = Vector3(spot.x, Ball.R, spot.y)
				ball.last_team = taker.team
				ball.last_id = taker.id
				restart["ready_at"] = maxf(delay, phase_t + 0.45)
				_restart_stage("ready")
				if users_kickoff:
					user.clear_commands()         # nothing pressed earlier may start the game
	if ball.held and ball.owner == taker.id:
		var hold: Vector2 = taker.pos + taker.face * 0.36
		ball.pos = Vector3(hold.x, 1.15 * float(taker.r.height), hold.y)
	if stage == "retreat" and String(restart.stage) == "retreat" and type != "throwin" and away > 0.3:
		taker.face = (spot - taker.pos).normalized()         # backs off with his eyes on the ball

func _update_restart(dt: float) -> void:
	var taker: SimPlayer = players[restart.taker]
	var spot: Vector2 = restart.spot
	var type: String = restart.type
	var users_kickoff: bool = type == "kickoff" and user != null and user.enabled and user.team == taker.team and not taker.is_gk
	if users_kickoff:
		user.active_id = taker.id             # the man on the ball is the man you play
	var delay: float = {"kickoff": 1.2, "throwin": 2.2, "goalkick": 3.5, "corner": 4.5, "freekick": 4.0, "penalty": 5.0}[type]
	if String(restart.stage) != "ready":
		_dead_ball(taker, type, spot, delay, users_kickoff, dt)
		return
	if ball.held:
		ball.pos = Vector3(taker.pos.x - taker.face.x * 0.1, 2.05, taker.pos.y - taker.face.y * 0.1)
	var look := shape.restart_look(self, type, taker.team, spot)
	if not taker.busy():
		taker.face = (look - taker.pos).normalized()
		if phase_t >= restart.ready_at:
			if RUNUP_STOP.has(type) and not bool(restart.get("runup_started", false)):
				# The taker has waited behind the ball; now make a short approach before striking.
				var runup_to := spot - (look - spot).normalized() * float(RUNUP_STOP[type])
				restart["runup_started"] = true
				taker.target = runup_to
				start_action(taker, "corner_runup", 1.0, {"face": taker.face, "runup_to": runup_to})
			elif users_kickoff:
				user.take_kickoff(self, taker)     # waits for the person, however long
			else:
				decisions.take_restart(self, taker, type)

# ------------------------------------------------------------------ movement
func _move(dt: float) -> void:
	for p in players:
		_move_player(p, dt)
	_update_referee_position(dt)
	_move_player(referee, dt)
	_update_linesmen(dt)
	var referee_look := ball.ground() - referee.pos
	if referee.action == "" and referee_look.length_squared() > 0.25:
		_turn(referee, referee_look.normalized(), 5.0 * dt)
	contact.update(self, dt)

# The referee works on a diagonal behind play, adjusting to the ball's direction and
# touchline without running through the passing lane or standing on top of the action.
# ------------------------------------------------------------------ assistant referees
# Each assistant works one touchline and one half (diagonal system): he runs along the line level with
# the second-last defender of the goal in his half, facing the pitch. Flag: up when the ball is out or
# a man is offside, then it points the way the game goes. Held until play restarts.
func person(i: int) -> SimPlayer:
	if i < 22:
		return players[i]
	return referee if i == 22 else linesmen[i - 23]

func _ar_half(i: int) -> float:
	return 1.0 if i == 0 else -1.0

func _ar_line_x(i: int) -> float:
	var h := _ar_half(i)
	# second-last man of the side defending the goal at x = h * HL
	var best := -1e9
	var second := -1e9
	for q in players:
		if q.dismissed or (dir(q.team) == h):        # q attacks that goal: he is not a defender there
			continue
		var u: float = q.pos.x * h
		if u > best:
			second = best
			best = u
		elif u > second:
			second = u
	return clampf(second, 0.0, HL) * h if second > -1e8 else 0.0

func _flag_job(i: int, final: String, lat: float, up_time: float) -> void:
	_ar_job[i] = {"final": final, "lat": lat, "t": 0.0, "up": up_time, "free": 0.0, "shown": ""}

func _flag_offside(at: Vector2) -> void:
	var i := 0 if at.x >= 0.0 else 1
	var ar: SimPlayer = linesmen[i]
	# Which part of the pitch the man is in, seen from the assistant: near = flag down, level = across, far = up.
	var gap := absf(at.y - ar.pos.y)
	var final := "off_near" if gap < 23.0 else ("off_mid" if gap < 46.0 else "off_far")
	_flag_job(i, final, 0.0, 1.2)

func _flag_restart(type: String, team: int, spot: Vector2) -> void:
	if type not in ["throwin", "goalkick", "corner"]:
		return
	var atk: float = float(dir(team))
	if type == "throwin":
		var i := 0 if spot.y >= 0.0 else 1
		var ar: SimPlayer = linesmen[i]
		# Points along the touchline the way the throwing team attacks.
		var left := Vector2(-ar.face.y, ar.face.x)
		_flag_job(i, "flag_throw", signf(left.dot(Vector2(atk, 0.0))), 0.7)
	elif type == "goalkick":
		_flag_job(0 if spot.x >= 0.0 else 1, "flag_goalkick", 0.0, 0.7)
	else:
		_flag_job(0 if spot.x >= 0.0 else 1, "flag_corner", 0.0, 0.5)

func _update_linesmen(dt: float) -> void:
	for i in 2:
		var ar: SimPlayer = linesmen[i]
		var side := 1.0 if i == 0 else -1.0
		var y: float = (HW + 1.4) * side
		var x: float = _ar_line_x(i)
		var job: Dictionary = _ar_job[i]
		if phase == "goal":
			x = 0.0                                   # to the halfway line
		elif not job.is_empty() and job.final == "flag_corner":
			x = HL * _ar_half(i)                      # to the corner flag
		elif not job.is_empty() and job.final in ["off_near", "off_mid", "off_far", "flag_throw", "flag_goalkick"]:
			x = ar.pos.x                              # stays put while signalling
		ar.target = Vector2(clampf(x, -HL, HL), y)
		var dist := ar.pos.distance_to(ar.target)
		ar.sprint = dist > 7.0
		ar.hurry = 1.5 if dist > 2.0 else 0.0
		if not job.is_empty():
			job["t"] += dt
			var want: String = "flag_up" if float(job.t) < float(job.up) else String(job.final)
			if job.shown != want:
				job["shown"] = want
				start_action(ar, "flag_signal", 1.0, {"variant": want, "lat": job.lat})
				ar.act_len = 1e9
			if phase == "play":
				job["free"] += dt
				if float(job.free) > 0.6 and float(job.t) > float(job.up):
					end_action(ar)
					_ar_job[i] = {}
			else:
				job["free"] = 0.0
		if ar.action != "":
			ar.act_t += dt
		_move_player(ar, dt)
		if dist < 1.2 and ar.vel.length() < 0.6:
			_turn(ar, Vector2(0.0, -side), 6.0 * dt)

# ------------------------------------------------------------------ referee
# Works the diagonal: on the side of the pitch away from the assistant covering that half, behind the
# play, a good way off the ball and out of the central channel, so nothing he does is in a passing or
# shooting lane. Restarts have their own spots (beside the taker, at the edge of the box, at the centre).
var _ref_goal := Vector2(-6.0, 8.0)        # smoothed target so he glides instead of twitching with the ball

func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(a + ab * t)

# Moves `at` sideways out of the way of the segment a-b until it is `margin` clear of it.
func _clear_of_segment(at: Vector2, a: Vector2, b: Vector2, margin: float) -> Vector2:
	var d := _dist_to_segment(at, a, b)
	if d >= margin:
		return at
	var ab := (b - a).normalized()
	var n := Vector2(-ab.y, ab.x)
	var side := signf((at - a).dot(n))
	if side == 0.0:
		side = referee_side
	return at + n * side * (margin - d + 0.5)

func _update_referee_position(dt: float = 1.0 / 30.0) -> void:
	var bpos := ball.ground()
	var bvel := Vector2(ball.vel.x, ball.vel.z)
	var bspeed := bvel.length()
	var focus := bpos + bvel.limit_length(14.0) * 0.5
	var atk := signf(bvel.x) if absf(bvel.x) > 2.0 else float(dir(attack_team))
	var target := referee.pos
	var rtype := String(restart.get("type", "")) if phase == "restart" else ""
	var spot: Vector2 = restart.get("spot", bpos) if phase == "restart" else bpos
	if phase == "goal" or phase == "halftime" or phase == "fulltime":
		target = Vector2(0.0, 9.0 * referee_side) if phase == "goal" else referee.pos
	elif rtype == "kickoff":
		target = Vector2(0.0, 12.0 * referee_side)
	elif rtype == "penalty":
		var g := Vector2(signf(spot.x) * HL, 0.0)
		target = Vector2(g.x - signf(spot.x) * 16.5, 20.5 * referee_side)        # corner of the box, side-on to the kick
	elif rtype == "goalkick":
		target = Vector2(signf(spot.x) * 26.0, 10.0 * referee_side)
	elif rtype == "corner":
		var gx := signf(spot.x)
		target = Vector2(gx * (HL - 17.0), -signf(spot.y) * 13.0)               # level with the edge of the box, far side
	elif rtype == "throwin":
		target = Vector2(spot.x - atk_for_restart() * 9.0, spot.y - signf(spot.y) * 13.0)
	elif rtype == "freekick":
		var to_goal := (Vector2(float(dir(int(restart.get("team", 0)))) * HL, 0.0) - spot).normalized()
		target = spot - to_goal * 6.0 + Vector2(-to_goal.y, to_goal.x) * 11.0 * referee_side   # beside the wall/taker line
	else:
		# Diagonal: opposite touchline to the assistant of the ball's half.
		if absf(focus.x) > 6.0:
			referee_side = -1.0 if focus.x > 0.0 else 1.0
		var y := focus.y + referee_side * 15.0
		if signf(focus.y) == referee_side and absf(focus.y) > 14.0:
			y = focus.y - referee_side * 13.0               # ball on his wing: come inside, not onto the line
		if absf(y) < 9.0:
			y = referee_side * 9.0                           # keep out of the central channel
		target = Vector2(focus.x - atk * 11.0, y)
		if absf(target.x) > 36.0:
			target.y = referee_side * maxf(absf(target.y), 22.0)   # not in front of goal, stay outside the box
		# never close to the ball
		var away := target - bpos
		if away.length() < 16.0:
			var u := away.normalized() if away.length() > 0.1 else Vector2(0.0, referee_side)
			target = bpos + u * 16.0
		# out of the lane the ball is travelling along, and the lane from the ball to the goal
		if bspeed > 4.0:
			target = _clear_of_segment(target, bpos, bpos + bvel.normalized() * 50.0, 6.0)
		var gl := goal_of(attack_team)
		target = _clear_of_segment(target, bpos, gl, 7.0)
	target = Vector2(clampf(target.x, -HL + 3.0, HL - 3.0), clampf(target.y, -HW + 4.0, HW - 4.0))
	_ref_goal = _ref_goal.lerp(target, 1.0 - exp(-dt * (1.4 if phase == "play" else 2.5)))
	referee.target = _ref_goal
	# A ball coming his way: step out of its line now, quickly.
	if phase == "play" and bspeed > 5.0 and referee.action == "":
		var line_end := bpos + bvel.normalized() * 40.0
		var toward := (referee.pos - bpos).dot(bvel.normalized())
		if toward > 0.0 and toward / bspeed < 2.2 and _dist_to_segment(referee.pos, bpos, line_end) < 3.2:
			var n := Vector2(-bvel.y, bvel.x).normalized()
			var side := signf((referee.pos - bpos).dot(n))
			if side == 0.0:
				side = referee_side
			referee.target = referee.pos + n * side * 6.0
			_ref_goal = referee.target
			referee.sprint = true
			referee.hurry = 3.0
			return
	# Play has come right up to him: back off now, away from the ball and from the side it is moving.
	if phase == "play" and referee.action == "" and referee.pos.distance_to(bpos) < 11.5:
		var out := referee.pos - bpos
		var u := out.normalized() if out.length() > 0.1 else Vector2(0.0, referee_side)
		var carry := bvel.normalized() * 0.6 if bspeed > 1.0 else Vector2.ZERO
		referee.target = referee.pos + (u + carry).normalized() * 10.0
		referee.target = Vector2(clampf(referee.target.x, -HL + 3.0, HL - 3.0), clampf(referee.target.y, -HW + 4.0, HW - 4.0))
		_ref_goal = referee.target
		referee.sprint = true
		referee.hurry = 3.0
		return
	var distance := referee.pos.distance_to(referee.target)
	referee.sprint = distance > 14.0 and referee.action == ""
	referee.hurry = 1.5 if distance > 5.0 else 0.0

func atk_for_restart() -> float:
	return float(dir(int(restart.get("team", attack_team))))

func _move_player(p: SimPlayer, dt: float) -> void:
	if p.dismissed:
		p.vel = Vector2.ZERO
		return
	var has_ball := ball.owner == p.id
	if p.action != "" and p.action != "flag_signal":
		if p.is_gk and p.act.has("move_to"):
			return        # the keeper module drives the dive
		if p.action == "corner_runup":
			# Accelerate through a short, two/three-step approach and arrive just behind the ball.
			var runup_to: Vector2 = p.act.get("runup_to", p.pos)
			var runup_dir := runup_to - p.pos
			var desired := runup_dir.normalized() * 3.0 if runup_dir.length() > 0.08 else Vector2.ZERO
			p.vel = p.vel.move_toward(desired, 8.0 * dt)
			p.pos += p.vel * dt
			if p.act.has("face"):
				_turn(p, p.act.face, 10.0 * dt)
			return
		var drag := 2.2
		if p.action == "slide":
			drag = 2.0 * ball.surface_roll
		elif p.action.begins_with("fall"):
			drag = 3.8 * ball.surface_roll   # sliding further on slick grass
		elif p.action.begins_with("getup"):
			drag = 9.0
		elif p.action == "stumble_fwd" or p.action == "stumble_back":
			drag = 2.0
		elif p.action in ["pass", "shot", "cross", "punt"]:
			drag = 3.6 if p.action in ["shot", "cross"] else 5.0
		elif p.action == "header":
			drag = 1.2
		elif p.action == "control" or p.action == "chest" or p.action.begins_with("stumble"):
			drag = 2.5
		elif p.action in SKILLS:
			drag = 1.5
		p.vel = p.vel.move_toward(Vector2.ZERO, drag * dt)
		p.pos += p.vel * dt
		if p.act.has("face"):
			var rate := 12.0
			if p.action in decisions.KICKS or p.action == "control" or p.action == "chest":
				rate = 7.5 if p.act.has("recv") else 4.1     # a receiver turns to meet the ball
			elif p.action in SKILLS:
				rate = 6.0
			_turn(p, p.act.face, rate * dt)
		return
	if p.drive != Vector2.ZERO:
		_move_driven(p, dt, has_ball and not ball.held)
		return
	if has_ball and not ball.held:
		_move_carrier(p, dt)
		return

	var to := p.target - p.pos
	var d := to.length()
	var top: float = (p.r.get("top_speed", 6.0) if p.role != "REF" else 5.5) * (1.0 - p.fatigue)
	var accel: float = p.r.get("accel", 4.0) if p.role != "REF" else 3.5
	var speed := 0.0
	if p.injured:
		top *= 0.72
		p.sprint = false
	if p.sprint:
		speed = top
	elif d > 16.0:
		speed = 4.8
	elif d > 8.0:
		speed = 3.1
	elif d > 3.0:
		speed = 2.0
	elif d > 0.35:
		speed = 1.15
	if not p.sprint:
		speed *= p.pace
		if d > 0.6:
			speed = maxf(speed, p.hurry)
	if d < 0.35 and not has_ball:
		speed = 0.0
	# If chasing a nearby loose ball that is off-angle, brake to turn onto it instead of orbiting.
	if not has_ball and ball.owner < 0 and d < 3.5 and ball.ground().distance_to(p.pos) < 3.5:
		var ang := absf(p.face.angle_to(to)) if d > 0.05 else 0.0
		if ang > 0.55:
			speed = minf(speed, 2.4)
	if not p.sprint or d < 2.5:
		speed = minf(speed, MovementModel.braking_speed(d, 5.0, 0.1) + (1.5 if p.sprint or p.hurry > 0.0 else 0.0))
	var want := to / d * speed if d > 0.001 else Vector2.ZERO
	# Orientation and momentum constrain acceleration: a player must turn before
	# reaching full speed in the opposite direction.
	if want.length_squared() > 0.001:
		want *= MovementModel.directional_speed_scale(p.face, want, p.vel.length())
	var faster := want.length_squared() > p.vel.length_squared()
	var balance := lerpf(float(p.r.get("balance", 0.65)), float(p.physical.get("agility", 0.65)), 0.35)
	var accel_limit := MovementModel.turn_rate(accel if faster else 7.5, p.vel.length(), balance)
	if not has_ball and ball.owner < 0 and d < 2.8:
		accel_limit = maxf(accel_limit, 14.0)
	p.vel = p.vel.move_toward(want, accel_limit * dt)
	p.pos += p.vel * dt
	p.pos.x = clampf(p.pos.x, -HL - 2.0, HL + 2.0)
	p.pos.y = clampf(p.pos.y, -HW - 1.5, HW + 1.5)

	# Face travel when running hard, otherwise watch the ball while shuffling or backing off.
	var s := p.vel.length()
	var look := ball.ground() - p.pos
	if s > 4.2 or p.celebrate:
		look = p.vel
	elif s > 1.5 and p.vel.dot(look) > 0.2 * s * look.length():
		look = p.vel
	elif s > 3.0 and p.vel.dot(look) > -0.6 * s * look.length():
		look = p.vel
	if look.length_squared() > 0.04:
		_turn(p, look.normalized(), (9.0 if s < 3.0 else 6.5) * dt)

# The man on the ball runs where he faces: he turns in an arc that tightens as he
# slows, and goes after the ball when a touch has taken it away from him.
# A person steers him: velocity follows the stick almost directly, so he starts,
# stops and turns quickly. Fatigue, injury and the ball still cost a little.
const DRIVE_ACCEL := 13.0
const DRIVE_BRAKE := 18.0
const DRIVE_TURN := 13.0
func _move_driven(p: SimPlayer, dt: float, carrying: bool) -> void:
	var stick: Vector2 = p.drive
	p.drive = Vector2.ZERO
	var sp := minf(stick.length(), 1.0)
	var top: float = p.r.get("top_speed", 6.0) * (0.72 if p.injured else 1.0) * (1.0 - p.fatigue)
	var jog := minf(top, 4.9)
	var speed := lerpf(1.4, jog, clampf((sp - 0.15) / 0.6, 0.0, 1.0))
	if p.sprint and sp > 0.5 and not p.injured:
		speed = top
	if carrying:
		var skill: float = p.r.dribbling
		speed *= clampf(0.93 + 0.08 * skill, 0.9, 1.0)
	var way := stick.normalized()
	var want := way * speed
	var back := clampf(-p.face.dot(way), 0.0, 1.0)
	want *= 1.0 - 0.25 * back
	var lim := DRIVE_ACCEL if want.length_squared() > p.vel.length_squared() else DRIVE_BRAKE
	p.vel = p.vel.move_toward(want, lim * dt)
	p.pos += p.vel * dt
	p.pos.x = clampf(p.pos.x, -HL - 2.0, HL + 2.0)
	p.pos.y = clampf(p.pos.y, -HW - 1.5, HW + 1.5)
	var s := p.vel.length()
	var look := p.vel
	if not carrying and s < 1.5:
		look = ball.ground() - p.pos
	if look.length_squared() > 0.04:
		_turn(p, look.normalized(), DRIVE_TURN * dt)

func _move_carrier(p: SimPlayer, dt: float) -> void:
	var rel := ball.ground() - p.pos
	var bd := rel.length()
	var to := p.target - p.pos
	var d := to.length()
	var top: float = p.r.top_speed * (0.72 if p.injured else 1.0) * (1.0 - p.fatigue)
	var skill: float = p.r.dribbling
	var opp_space := nearest_distance(p.pos, 1 - p.team)
	var traffic := lerpf(0.76, 1.0, clampf((opp_space - 1.0) / 2.2, 0.0, 1.0))
	var cap := top * (float(tune.carry_speed) + 0.16 * skill) * traffic
	var speed := 0.0
	if p.sprint:
		speed = top
	elif d > 16.0:
		speed = 4.8
	elif d > 8.0:
		speed = 3.1
	elif d > 3.0:
		speed = 2.0
	elif d > 0.35:
		speed = 1.15
	if not p.sprint:
		speed *= p.pace
		if d > 0.6:
			speed = maxf(speed, p.hurry)
	speed = minf(speed, cap)
	# Holding a marker off: only turn the back when the marker is actually pressing from ahead.
	if p.shield and d < 0.7 and p.pending.is_empty() and p.contact_id >= 0:
		var marker: SimPlayer = players[p.contact_id]
		if (marker.pos - p.pos).dot(Vector2(dir(p.team), 0.0)) > 0.1:
			var away: Vector2 = (p.pos - marker.pos).normalized()
			_turn(p, away, 2.6 * dt)
	if not p.sprint or d < 2.5:
		speed = minf(speed, MovementModel.braking_speed(d, 5.0, 0.1) + (1.5 if p.sprint or p.hurry > 0.0 else 0.0))
	if d < 0.35:
		speed = 0.0
	var way := to / d if d > 0.35 else p.face
	var behind_ball := bd > 0.65 and rel.dot(p.face) < 0.25 * bd
	if bd > 0.85 or behind_ball:
		var rolling := Vector2(ball.vel.x, ball.vel.z)
		way = (rel + rolling * 0.12).normalized()
		if behind_ball:
			# Slow down and pivot cleanly onto the ball instead of running a circle around it.
			speed = minf(speed, 2.3)
		else:
			speed = minf(cap, maxf(speed, rolling.length() + (bd - 0.6) * 2.0 + 0.8))
	var diff := p.face.angle_to(way)
	var v := p.vel.length()
	var agility := float(p.physical.get("agility", 0.65))
	var turn := lerpf(4.4, 2.0, clampf((v - 1.0) / 5.5, 0.0, 1.0)) * (0.72 + 0.22 * skill + 0.18 * agility)
	if behind_ball:
		turn = maxf(turn, 5.8)
	# The body eases into and out of a turn.
	turn = minf(turn, 0.8 + absf(diff) * 3.5)
	if speed > 0.0 or not p.pending.is_empty() or behind_ball:
		_turn(p, way, turn * dt)
	speed *= clampf(1.0 - (absf(diff) - 0.3) / 1.7, 0.12, 1.0)
	var next := move_toward(v, speed, (float(p.r.accel) if speed > v else 7.5) * dt)
	p.vel = p.vel.move_toward(p.face * next, 10.0 * dt)
	p.pos += p.vel * dt
	p.pos.x = clampf(p.pos.x, -HL - 2.0, HL + 2.0)
	p.pos.y = clampf(p.pos.y, -HW - 1.5, HW + 1.5)

func _turn(p: SimPlayer, wanted: Vector2, max_angle: float) -> void:
	var a := p.face.angle_to(wanted)
	p.face = p.face.rotated(clampf(a, -max_angle, max_angle)).normalized()

func _record(dt: float) -> void:
	var minutes := dt / 60.0
	for p in players:
		var s: Dictionary = role_stats[p.role]
		var speed: float = p.vel.length()
		p.run_dist += speed * dt
		var exertion := (0.0000045 * speed * speed + (0.000006 if p.sprint else 0.0)) / maxf(0.45, float(p.physical.get("stamina", 0.72)))
		var recovery := 0.0000025 * float(p.physical.get("recovery", 0.68)) if speed < 1.2 else 0.0000007 * float(p.physical.get("recovery", 0.68))
		p.condition = clampf(p.condition - exertion * dt * 0.08, 0.72, 1.0)
		p.fatigue = clampf(p.fatigue + (exertion - recovery) * dt, 0.0, float(tune.get("fatigue_max", 0.18)))
		s.distance += speed * dt
		if speed > 5.5:
			s.sprint += speed * dt
		if phase != "play":
			continue
		var l := local(p.pos, p.team)
		var key := "ip" if p.team == attack_team else "oop"
		s["minutes_" + key] += minutes
		s["u_" + key] += l.x * minutes
		s["w_" + key] += absf(l.y) * minutes

# Compact fingerprint for determinism checks.
func state_hash() -> int:
	var a := PackedFloat32Array([clock, ball.pos.x, ball.pos.y, ball.pos.z, score[0], score[1]])
	for p in players:
		a.append(p.pos.x)
		a.append(p.pos.y)
	return hash(a.to_byte_array())
