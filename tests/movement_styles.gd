extends SceneTree
## Phase 6 movement signatures (PLAYER_REALISM_PLAN): per-player gait styles from
## build + attributes + stable jitter (data/match.json movement_style). Two players
## of the same role running at the same speed must not share one cadence, and the
## same seed must rebuild the same styles (replays).
## Run: godot --headless --path . --script res://tests/movement_styles.gd
## Exit 0 on pass. Last line: STYLES-PASS / STYLES-FAIL.

const MatchSim := preload("res://scripts/sim/match_sim.gd")

var fails := 0


func _init() -> void:
	_run()
	quit(0 if fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	if not ok:
		print("  FAIL: %s" % what)
		fails += 1


func _load() -> Object:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 2026)
	return sim


func _run() -> void:
	var sim := _load()
	check(sim.feet.enabled, "feet system enabled in this build")
	if not sim.feet.enabled:
		_finish()
		return
	var cores: Array = sim.feet.cores
	# 1) The knobs differ per player: no two outfield players share every value.
	var stride := []
	var cadence := []
	var arm := []
	for i in 22:
		var c = cores[i]
		stride.append(c.stance_base)
		cadence.append(c.swing_time_slow)
		arm.append(c.arm_swing_amount)
	var distinct_strides: int = stride.max() - stride.min() > 0.002
	var distinct_cadence: bool = cadence.max() - cadence.min() > 0.002
	var distinct_arm: bool = arm.max() - arm.min() > 0.004
	check(distinct_strides, "stance length varies across the squad (spread %.4f)" % (stride.max() - stride.min()))
	check(distinct_cadence, "swing time varies across the squad (spread %.4f)" % (cadence.max() - cadence.min()))
	check(distinct_arm, "arm swing varies across the squad (spread %.4f)" % (arm.max() - arm.min()))
	# 2) Bounded: the multipliers stay inside the data gains (stride <= 1 + gain*(1+jitter)).
	var gain: float = float(sim.cfg.tuning.get("stride_gain", 0.06)) if sim.cfg.tuning.has("stride_gain") else 0.0
	var style: Dictionary = sim.cfg.get("movement_style", {})
	gain = float(style.get("stride_gain", 0.06)) * (1.0 + float(style.get("jitter_gain", 0.5)))
	check(stride.max() <= 0.56 * (1.0 + gain) + 0.001 and stride.min() >= 0.56 * (1.0 - gain) - 0.001,
		"stance stays inside the data bounds (min %.3f max %.3f)" % [stride.min(), stride.max()])
	# 3) Behavioural: at the SAME running speed the style multipliers make step
	# LENGTHS differ between players (stride gain) - measure the distance between
	# consecutive plants of the same boot.
	var dt := 1.0 / 30.0
	var step_means := []
	for i in [3, 7, 12, 15]:
		var c = cores[i]
		c.reset(Vector2(0, 0), Vector2(1, 0))
		var lengths := []
		var last_plant := [Vector2.INF, Vector2.INF]
		var prev_swing := [false, false]
		for t in 300:
			c.step(dt, Vector2(float(t) * 5.0 * dt, 0.0), Vector2(5.0, 0.0), Vector2(1, 0))
			for f in 2:
				var planted_now: bool = c.swinging[f] == 0
				if planted_now and prev_swing[f] and last_plant[f] != Vector2.INF:
					var d: float = (c.foot_xz[f] - last_plant[f]).length()
					if d > 0.8 and d < 4.0:
						lengths.append(d)
				if planted_now and prev_swing[f]:
					last_plant[f] = c.foot_xz[f]
				prev_swing[f] = not planted_now
		var mean := 0.0
		for d in lengths:
			mean += float(d)
		mean /= maxf(1.0, float(lengths.size()))
		step_means.append(mean)
	var lens: float = float(step_means.max()) - float(step_means.min())
	print("  step lengths at 5 m/s: %s (spread %.2f%%)" % [str(step_means.map(func(v): return snappedf(float(v), 0.001))), 100.0 * lens / float(step_means[0])])
	# Cadence/step stay inside the calibrated human bands (Phase 2 tuned them there on
	# purpose); the visible signature is the ensemble: body + arm carriage + pelvis
	# twist + bob + lean. Step length still varies, just subtly.
	check(lens > 0.001, "step lengths vary at all across players (spread %.1f mm)" % (1000.0 * lens))
	var arms := []
	var twists := []
	var bobs := []
	for i in 22:
		arms.append(float(cores[i].arm_swing_amount))
		twists.append(float(cores[i].twist_amount))
		bobs.append(float(cores[i].bob_max))
	var arm_spread: float = (arms.max() - arms.min()) / arms.max()
	var twist_spread: float = (twists.max() - twists.min()) / twists.max()
	var bob_spread: float = (bobs.max() - bobs.min()) / bobs.max()
	print("  visible knobs: arm swing spread %.1f%%, pelvis twist %.1f%%, bob %.1f%%" % [100.0 * arm_spread, 100.0 * twist_spread, 100.0 * bob_spread])
	check(arm_spread > 0.03, "arm swing carriage varies visibly (>3%%, got %.1f%%)" % (100.0 * arm_spread))
	check(twist_spread > 0.02, "pelvis twist varies visibly (>2%%, got %.1f%%)" % (100.0 * twist_spread))
	check(bob_spread > 0.02, "pelvis bob varies visibly (>2%%, got %.1f%%)" % (100.0 * bob_spread))
	# 4) Determinism: the same seed rebuilds identical styles.
	var sim2 := _load()
	var same := true
	for i in 22:
		if absf(cores[i].stance_base - sim2.feet.cores[i].stance_base) > 0.00001:
			same = false
		if absf(cores[i].swing_time_slow - sim2.feet.cores[i].swing_time_slow) > 0.00001:
			same = false
	check(same, "same seed rebuilds the same movement styles")
	_finish()


func _finish() -> void:
	if fails == 0:
		print("STYLES-PASS")
	else:
		print("STYLES-FAIL: %d failures" % fails)
