extends SceneTree
## Headless gait metrics for the procedural locomotion core (roadmap items 1-2 in
## documentation/procedural_football_locomotion.md).
##
## Steps scripts/locomotion_core.gd at the match simulation rate (30 Hz). The body is driven the
## way match_sim.gd drives a player: velocity moves toward a wanted velocity with a bounded
## acceleration, and the facing is either the direction of travel (running) or held (a player
## watching the ball while shuffling), so strafing and backpedalling are covered too.
## No nodes, no rendering, nothing is added to the game.
##
## Run from the project root:
##   godot --headless --path . --script res://tests/gait_metrics.gd
## Exit code 0 on pass, 1 on any hard failure. Last line: GAIT-METRICS-PASS or GAIT-METRICS-FAIL.
##
## FAIL (hard): NaN, planted-foot drift, ANY planted or swinging ankle beyond 1.05
## leg lengths, double swing for more than 5% of walking ticks, no steps while moving,
## steps while idle, non-deterministic replay.
## WARN (look at it): cadence bands and secondary plausibility metrics. Those bands are estimates
## from general gait biomechanics, not a cited dataset. A WARN is "measure, then decide".
##
## Columns: stretch_p = worst hip-to-ankle distance of a PLANTED foot in leg lengths (the core
## solves the pelvis from planted feet, so this should stay near 1.0); stretch_s = same for a
## SWINGING foot (the view's two-bone IK clamps reach at 0.995, so more than that is a foot the
## IK cannot reach).

const Core := preload("res://scripts/locomotion_core.gd")
const DT := 1.0 / 30.0
const REFERENCE_HEIGHT := 1.82
const SKIP_KEYS := ["enabled", "passive_contacts", "restitution", "friction", "strike_friction", "leg_length", "ankle_height", "hip_half_width"]
const ACCEL_UP := 5.0      # m/s^2, typical role "accel" in data/match.json
const ACCEL_DOWN := 7.5    # m/s^2, the sim's braking / turning value
const FACE_TURN_RATE := 7.0 # rad/s, how fast the body turns toward its travel direction

# speed (m/s) -> [min, max] steps per second, both feet counted.
const CADENCE_BANDS := {
	1.4: [1.7, 2.2],
	3.0: [2.3, 3.1],
	5.0: [2.7, 3.7],
	7.5: [3.4, 4.8],
}

var _tuning: Dictionary = {}
var _failures := 0
var _warnings := 0


func _init() -> void:
	_load_tuning()
	print("== P90 gait metrics (dt = %.4f s) ==" % DT)
	var c := _make_core()
	print("leg_length=%.3f m, tuning keys loaded=%d" % [c.leg_length, _tuning.size()])
	print("%-22s %5s %6s %6s %6s %5s %9s %9s %8s %8s %6s" % ["scenario", "steps", "step/s", "step_m", "dswing%", "air%", "stretch_p", "stretch_s", "reach_xz", "drift_m", "evenCV"])
	for sp in [0.0, 1.0, 1.4, 3.0, 5.0, 7.5]:
		_check_steady(float(sp))
	_check_overlap_ab()
	_check_overlap_ab_dynamic()
	_check_start_stop()
	_check_cut("cut 90 deg at 4 m/s", PI * 0.5)
	_check_cut("reverse 180 at 4 m/s", PI)
	_check_celebration_pivot()
	_check_fixed_face("strafe 1.4 m/s", Vector2(0.0, 1.4), 0.0)
	_check_fixed_face("strafe 3.0 m/s", Vector2(0.0, 3.0), 0.0)
	_check_fixed_face("backpedal 2.0 m/s", Vector2(-2.0, 0.0), 0.0)
	_check_shuffle()
	_check_touch_surfaces()
	_check_determinism()
	print("failures=%d warnings=%d" % [_failures, _warnings])
	print("GAIT-METRICS-PASS" if _failures == 0 else "GAIT-METRICS-FAIL")
	quit(0 if _failures == 0 else 1)


# ---- setup ------------------------------------------------------------------------------------
func _load_tuning() -> void:
	var f := FileAccess.open("res://data/match.json", FileAccess.READ)
	if f == null:
		_fail("cannot open res://data/match.json")
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		var section: Variant = (parsed as Dictionary).get("procedural_locomotion", {})
		if section is Dictionary:
			_tuning = section


# Same construction as scripts/sim/foot_physics.gd: data tuning, then leg proportions from stature.
func _make_core() -> Core:
	var c := Core.new()
	c.debug_metrics_enabled = true
	for key in _tuning:
		if key in SKIP_KEYS:
			continue
		if key in c:
			c.set(key, _tuning[key])
	c.leg_length = REFERENCE_HEIGHT * 0.44
	c.ankle_height = REFERENCE_HEIGHT * 0.047
	c.hip_half_width = REFERENCE_HEIGHT * 0.048
	c.stance_half_width = c.hip_half_width * 1.1
	return c


# ---- scenario runner ---------------------------------------------------------------------------
# want_fn(t) -> Vector2: velocity the player wants. face_fn(t, vel, face) -> Vector2: facing for
# this tick. Velocity follows the wanted velocity with ACCEL_UP when it has to speed up, ACCEL_DOWN
# otherwise, like match_sim.gd does.
func _run(duration: float, want_fn: Callable, face_fn: Callable, window_start: float) -> Dictionary:
	var c := _make_core()
	c.debug_gate_trace_enabled = true
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var face: Vector2 = face_fn.call(0.0, vel, Vector2.RIGHT)
	c.reset(pos, face)
	var r := {
		"state_trace": [],
		"ticks": 0, "dswing": 0, "air": 0, "nan": false, "stretch_p": 0.0, "stretch_s": 0.0,
		"drift": 0.0, "reach_xz_p": 0.0, "landings": 0, "land_times": [], "landing_events": [], "swing_start_events": [], "max_foot_speed": 0.0,
		"max_pelvis_acc": 0.0, "max_planted_yaw": 0.0, "yaw_peak_time": 0.0, "yaw_peak_foot": -1, "yaw_peak_foot_yaw": 0.0, "yaw_peak_face": 0.0, "yaw_peak_partner_swing": false, "yaw_peak_partner_phase": -1.0, "last_land": -1.0, "dist": 0.0,
		"peak_ratio": 0.0, "peak_kind": "", "peak_foot": -1, "peak_time": 0.0,
		"peak_horizontal": 0.0, "peak_vertical": 0.0, "peak_pelvis": 0.0, "peak_foot_h": 0.0,
		"peak_partner_phase": -1.0, "peak_body": Vector2.ZERO, "peak_foot_xz": Vector2.ZERO,
		"peak_start_xz": Vector2.ZERO, "peak_land_xz": Vector2.ZERO, "peak_vel": Vector2.ZERO,
		"peak_fwd": Vector2.RIGHT, "peak_phase": 0.0, "peak_duration": 0.0,
		"peak_reach_limit": 0.0, "peak_bob_floor": 0.0,
	}
	var prev_swing := [0, 0]
	var prev_xz := [c.foot_xz[0], c.foot_xz[1]]
	var prev_vy: float = c.pelvis_vy
	var steps := int(round(duration / DT))
	for n in steps:
		var t := (n + 1) * DT
		var want: Vector2 = want_fn.call(t)
		var rate := ACCEL_UP if want.length() > vel.length() else ACCEL_DOWN
		vel = vel.move_toward(want, rate * DT)
		pos += vel * DT
		face = face_fn.call(t, vel, face)
		var counted := t >= window_start
		# Keep diagnostics inside the same measurement window as stretch/cadence metrics.
		# The core records blocked-reach events during step(), so set this before stepping.
		c.debug_metrics_enabled = counted
		c.step(DT, pos, vel, face)
		# Keep the full trace from simulation start; the measurement window begins later.
		(r["state_trace"] as Array).append([
			c.pos, c.vel, c.fwd, c.foot_xz[0], c.foot_xz[1],
			c.foot_h[0], c.foot_h[1], c.foot_yaw[0], c.foot_yaw[1],
			c.swinging[0], c.swinging[1], c.swing_t[0], c.swing_t[1],
			c.swing_T[0], c.swing_T[1], c.since_land[0], c.since_land[1], c.pelvis_h
		])
		for i in 2:
			var sw: int = c.swinging[i]
			# Drift: a foot that was planted last tick and is planted now must not have moved.
			if prev_swing[i] == 0 and sw == 1 and counted:
				var partner := 1 - i
				var partner_phase := c.swing_t[partner] / maxf(c.swing_T[partner], 0.001) if c.swinging[partner] != 0 else -1.0
				(r["swing_start_events"] as Array).append({
						"time": t, "foot": i, "swing_T": c.swing_T[i],
						"since_land": c.since_land[i], "partner_swing": c.swinging[partner] != 0,
						"partner_phase": partner_phase
				})
			if prev_swing[i] == 0 and sw == 0 and counted:
				r["drift"] += (c.foot_xz[i] - prev_xz[i]).length()
			if prev_swing[i] == 1 and sw == 0 and counted:
				r["landings"] += 1
				(r["land_times"] as Array).append(t)
				var partner := 1 - i
				var partner_phase := c.swing_t[partner] / maxf(c.swing_T[partner], 0.001) if c.swinging[partner] != 0 else -1.0
				(r["landing_events"] as Array).append({
						"time": t, "foot": i, "swing_T": c.swing_T[i],
						"partner_swing": c.swinging[partner] != 0,
						"partner_phase": partner_phase,
						"x": c.foot_xz[i].x, "z": c.foot_xz[i].y
				})
				r["last_land"] = t
			prev_swing[i] = sw
			prev_xz[i] = c.foot_xz[i]
		if not _finite(c):
			r["nan"] = true
		if not counted:
			prev_vy = c.pelvis_vy
			continue
		r["ticks"] += 1
		r["dist"] += vel.length() * DT
		if c.swinging[0] != 0 and c.swinging[1] != 0:
			r["dswing"] += 1
		if c.airborne:
			r["air"] += 1
		var left := Vector2(-face.y, face.x)
		for i in 2:
			var side := 1.0 if i == 0 else -1.0
			var hip := pos + left * c.hip_half_width * side
			var dxz: float = hip.distance_to(c.foot_xz[i])
			var dy: float = c.pelvis_h - (c.foot_h[i] + c.ankle_height)
			var ratio := sqrt(dxz * dxz + dy * dy) / c.leg_length
			if ratio > float(r["peak_ratio"]):
				r["peak_ratio"] = ratio
				r["peak_kind"] = "swing" if c.swinging[i] != 0 else "planted"
				r["peak_foot"] = i
				r["peak_time"] = t
				r["peak_horizontal"] = dxz
				r["peak_vertical"] = dy
				r["peak_pelvis"] = c.pelvis_h
				r["peak_foot_h"] = c.foot_h[i]
				var partner := 1 - i
				r["peak_partner_phase"] = c.swing_t[partner] / maxf(c.swing_T[partner], 0.001) if c.swinging[partner] != 0 else -1.0
				r["peak_body"] = pos
				r["peak_foot_xz"] = c.foot_xz[i]
				r["peak_start_xz"] = c.start_xz[i]
				r["peak_land_xz"] = c.land_xz[i]
				r["peak_vel"] = vel
				r["peak_fwd"] = c.fwd
				r["peak_phase"] = c.swing_t[i] / maxf(c.swing_T[i], 0.001) if c.swinging[i] != 0 else 0.0
				r["peak_duration"] = c.swing_T[i]
				r["peak_reach_limit"] = c.pelvis_reach_limit
				r["peak_bob_floor"] = c.stand_height() - c.crouch_fast * smoothstep(0.3, 7.0, c.speed) - c.bob_max
			if c.swinging[i] == 0:
				r["stretch_p"] = maxf(r["stretch_p"], ratio)
				var core_hip := pos + Vector2(-c.fwd.y, c.fwd.x) * c.hip_half_width * side
				r["reach_xz_p"] = maxf(r["reach_xz_p"], core_hip.distance_to(c.foot_xz[i]) / c.leg_length)
				var off := absf(wrapf(c.foot_yaw[i] - face.angle(), -PI, PI))
				if off > float(r["max_planted_yaw"]):
					r["max_planted_yaw"] = off
					r["yaw_peak_time"] = t
					r["yaw_peak_foot"] = i
					r["yaw_peak_foot_yaw"] = c.foot_yaw[i]
					r["yaw_peak_face"] = face.angle()
					var partner := 1 - i
					r["yaw_peak_partner_swing"] = c.swinging[partner] != 0
					r["yaw_peak_partner_phase"] = c.swing_t[partner] / maxf(c.swing_T[partner], 0.001) if c.swinging[partner] != 0 else -1.0
			else:
				r["stretch_s"] = maxf(r["stretch_s"], ratio)
			r["max_foot_speed"] = maxf(r["max_foot_speed"], c.foot_vel[i].length())
		r["max_pelvis_acc"] = maxf(r["max_pelvis_acc"], absf(c.pelvis_vy - prev_vy) / DT)
		prev_vy = c.pelvis_vy
	r["core"] = c
	r["window"] = float(r["ticks"]) * DT
	return r


func _finite(c: Core) -> bool:
	var vals := [c.pelvis_h, c.pelvis_vy, c.sway, c.pelvis_yaw, c.lean_fwd, c.lean_side, c.elbow,
			c.foot_xz[0].x, c.foot_xz[0].y, c.foot_xz[1].x, c.foot_xz[1].y,
			c.foot_h[0], c.foot_h[1], c.arm_swing[0], c.arm_swing[1]]
	for v in vals:
		if is_nan(float(v)) or is_inf(float(v)):
			return false
	return true


# Coefficient of variation of the gaps between consecutive landings (0 = perfectly even).
func _even_cv(times: Array) -> float:
	if times.size() < 4:
		return -1.0
	var gaps: Array = []
	for k in range(1, times.size()):
		gaps.append(float(times[k]) - float(times[k - 1]))
	var mean := 0.0
	for g in gaps:
		mean += float(g)
	mean /= gaps.size()
	var var_sum := 0.0
	for g in gaps:
		var_sum += (float(g) - mean) * (float(g) - mean)
	return sqrt(var_sum / gaps.size()) / maxf(mean, 0.0001)


func _row(label: String, r: Dictionary) -> void:
	var win: float = maxf(r["window"], 0.0001)
	var steps: int = r["landings"]
	var ticks: float = maxf(float(r["ticks"]), 1.0)
	print("%-22s %5d %6.2f %6.2f %6.1f %5.1f %9.3f %9.3f %8.3f %8.4f %6.3f" % [
			label, steps, float(steps) / win, float(r["dist"]) / maxf(float(steps), 1.0),
			100.0 * float(r["dswing"]) / ticks, 100.0 * float(r["air"]) / ticks,
			r["stretch_p"], r["stretch_s"], r["reach_xz_p"], r["drift"], _even_cv(r["land_times"])])
	var debug_core: Core = r["core"]
	if debug_core.debug_land_hip_reach_max > 0.0 or debug_core.debug_pelvis_bob_clamp_max > 0.0:
		print("   landing prediction: max_hip_reach=%.3fL max_body_offset=%.3fm" % [
				debug_core.debug_land_hip_reach_max, debug_core.debug_land_body_offset_max])
		print("   pelvis floor clamp: max_blocked_drop=%.3fm best=%.3fm floor=%.3fm pelvis_before=%.3fm" % [
				debug_core.debug_pelvis_bob_clamp_max, debug_core.debug_pelvis_best_at_clamp,
				debug_core.debug_pelvis_floor_at_clamp, debug_core.debug_pelvis_height_at_clamp])
	if float(r["max_planted_yaw"]) > 0.8:
		print("   planted-yaw peak: t=%.2f foot=%d foot_yaw=%.2f body_yaw=%.2f partner_swing=%s partner_phase=%.2f" % [
				r["yaw_peak_time"], r["yaw_peak_foot"], r["yaw_peak_foot_yaw"], r["yaw_peak_face"],
				str(r["yaw_peak_partner_swing"]), r["yaw_peak_partner_phase"]])
	if label.begins_with("steady 5.0") or label.begins_with("steady 7.5"):
		var gaps: Array = []
		var times: Array = r["land_times"]
		var events: Array = r["landing_events"]
		for k in range(1, times.size()):
			gaps.append(snappedf(float(times[k]) - float(times[k - 1]), 0.001))
		print("   landing gaps (s): ", gaps)
		var sequence: Array = []
		for event in events:
			sequence.append("%d@%.3f/T%.3f" % [event["foot"], event["time"], event["swing_T"]])
		print("   foot landings (foot@time/swing_T): ", sequence)
		var starts: Array = []
		for event in r["swing_start_events"]:
			starts.append("%d@%.3f/T%.3f partner_phase=%.3f stance=%.3f" % [
					event["foot"], event["time"], event["swing_T"],
					event["partner_phase"], event["since_land"]])
		print("   swing starts (foot@time/T partner_phase stance_age): ", starts)
	if label.begins_with("reverse 180") and not debug_core.debug_yaw_attempts.is_empty():
		print("   yaw recovery attempts (last %d; blocked/released):" % debug_core.debug_yaw_attempts.size())
		for event in debug_core.debug_yaw_attempts:
			print("      t=%.3f foot=%d yaw=%.3f urg=%.2f partner=%d phase=%.3f gate=%.3f reach=%.3fL hip=%.3f lag=%.3f stance=%.3f -> %s" % [
					event["time"], event["foot"], event["yaw_off"], event["yaw_urgency"],
					event["partner"], event["partner_phase"], event["gate"],
					event["hip_reach"] / maxf(debug_core.leg_length, 0.001),
					event["hip_d"], event["lag"], event["since_land"], event["decision"]])
	if debug_core.debug_phase_blocks > 0:
		print("   anti-phase blocks=%d pre_solve_reach=%.3fL post_solve_blocked_reach=%.3fL post_solve_reach_requests=%d max_partner_phase=%.2f yaw_requests=%d yaw_releases=%d release_yaw=%.2frad release_phase=%.2f release_speed=%.2f yaw_max=%.2frad yaw_phase_at_max=%.2f yaw_speed_at_max=%.2f yaw_forced_at_max=%s yaw_gate_at_max=%.2f displacement_requests=%d" % [
				debug_core.debug_phase_blocks, debug_core.debug_blocked_reach_max, debug_core.debug_blocked_actual_reach_max,
				debug_core.debug_blocked_actual_reach_requests, debug_core.debug_blocked_partner_phase_max,
				debug_core.debug_blocked_yaw_requests, debug_core.debug_yaw_recovery_releases, debug_core.debug_yaw_release_max_off, debug_core.debug_yaw_release_phase, debug_core.debug_yaw_release_speed, debug_core.debug_blocked_yaw_max,
				debug_core.debug_blocked_yaw_phase_max, debug_core.debug_blocked_yaw_speed_at_max, str(debug_core.debug_blocked_yaw_forced_at_max), debug_core.debug_blocked_yaw_gate_at_max, debug_core.debug_blocked_displacement_requests])
	if float(r["peak_ratio"]) > 1.05:
		print("   peak: %s foot=%d t=%.2f pelvis=%.3f horiz=%.3f vert=%.3f foot_h=%.3f partner_phase=%.2f" % [
				r["peak_kind"], r["peak_foot"], r["peak_time"], r["peak_pelvis"], r["peak_horizontal"],
				r["peak_vertical"], r["peak_foot_h"], r["peak_partner_phase"]])
		print("   trajectory: body=(%.2f,%.2f) foot=(%.2f,%.2f) start=(%.2f,%.2f) land=(%.2f,%.2f)" % [
				r["peak_body"].x, r["peak_body"].y, r["peak_foot_xz"].x, r["peak_foot_xz"].y,
				r["peak_start_xz"].x, r["peak_start_xz"].y, r["peak_land_xz"].x, r["peak_land_xz"].y])
		print("   motion: vel=(%.2f,%.2f) face=(%.2f,%.2f) phase=%.2f/%.2f reach_limit=%.3f bob_floor=%.3f" % [
				r["peak_vel"].x, r["peak_vel"].y, r["peak_fwd"].x, r["peak_fwd"].y,
				r["peak_phase"], r["peak_duration"], r["peak_reach_limit"], r["peak_bob_floor"]])


# Face the direction of travel while running; otherwise keep the previous facing.
func _face_travel(_t: float, vel: Vector2, face: Vector2) -> Vector2:
	if vel.length() > 1.5:
		var d := wrapf(vel.angle() - face.angle(), -PI, PI)
		var m := FACE_TURN_RATE * DT
		return Vector2.from_angle(face.angle() + clampf(d, -m, m))
	return face


# ---- checks -----------------------------------------------------------------------------------
# Invariants that hold in every scenario. `steady` runs also hard-fail on a stretched planted leg.
func _check_common(label: String, r: Dictionary, steady: bool) -> void:
	if r["nan"]:
		_fail("%s: NaN or inf in core outputs" % label)
	if float(r["drift"]) > 0.01:
		_fail("%s: planted foot drifted %.3f m in total" % [label, r["drift"]])
	var sp: float = r["stretch_p"]
	if sp > 1.05:
		_fail("%s: planted leg stretched to %.3f leg lengths (IK limit 0.995)" % [label, sp])
	var ss: float = r["stretch_s"]
	if ss > 1.05:
		_fail("%s: swinging foot target %.3f leg lengths from the hip (IK limit 0.995)" % [label, ss])


func _check_steady(speed: float) -> void:
	var label := "steady %.1f m/s" % speed
	var want_fn := func(_t: float) -> Vector2: return Vector2(speed, 0.0)
	var face_fn := func(_t: float, _v: Vector2, _f: Vector2) -> Vector2: return Vector2.RIGHT
	var r := _run(13.0, want_fn, face_fn, 3.0)
	_row(label, r)
	_check_common(label, r, true)
	var rate: float = float(r["landings"]) / maxf(float(r["window"]), 0.0001)
	if speed <= 0.0:
		if int(r["landings"]) != 0:
			_fail("%s: %d steps while standing still" % [label, r["landings"]])
		return
	if int(r["landings"]) == 0:
		_fail("%s: moving but no step ever landed" % label)
		return
	if speed < 2.2:
		var frac := float(r["dswing"]) / maxf(float(r["ticks"]), 1.0)
		if frac > 0.05:
			_fail("%s: both feet swinging for %.1f%% of ticks at walking pace" % [label, 100.0 * frac])
		elif int(r["dswing"]) > 0:
			_warn("%s: both feet swinging for %d tick(s) at walking pace" % [label, r["dswing"]])
		if int(r["air"]) > 0:
			_warn("%s: airborne for %d tick(s) at walking pace" % [label, r["air"]])
	if CADENCE_BANDS.has(speed):
		var band: Array = CADENCE_BANDS[speed]
		if rate < float(band[0]) or rate > float(band[1]):
			_warn("%s: cadence %.2f steps/s outside plausibility band %.1f-%.1f" % [label, rate, band[0], band[1]])
	var cv := _even_cv(r["land_times"])
	if cv > 0.12:
		_warn("%s: uneven stepping, landing-gap CV %.3f (long/short step alternation)" % [label, cv])


# Compare the production overlap floor against a diagnostic candidate without changing match.json.
# Both variants use identical deterministic scenarios and report cadence, phase timing and support.
func _check_overlap_ab() -> void:
	var original := float(_tuning.get("overlap_start", 0.55))
	for speed in [5.0, 7.5]:
		var want_fn := func(_t: float) -> Vector2: return Vector2(speed, 0.0)
		var face_fn := func(_t: float, _v: Vector2, _f: Vector2) -> Vector2: return Vector2.RIGHT
		_tuning["overlap_start"] = original
		var baseline := _run(13.0, want_fn, face_fn, 3.0)
		_tuning["overlap_start"] = 0.70
		var candidate := _run(13.0, want_fn, face_fn, 3.0)
		_compare_overlap_runs(speed, baseline, candidate)
		_print_overlap_variant(speed, "A floor=%.2f" % original, baseline)
		_print_overlap_variant(speed, "B floor=0.70", candidate)
		_print_gate_attempts(speed, "A", baseline)
		_print_gate_attempts(speed, "B", candidate)
	_tuning["overlap_start"] = original


func _compare_overlap_runs(speed: float, a: Dictionary, b: Dictionary) -> void:
	var ta: Array = a["state_trace"]
	var tb: Array = b["state_trace"]
	var count := mini(ta.size(), tb.size())
	for i in count:
		if ta[i] != tb[i]:
			print("   A/B STATE DIVERGENCE %.1f m/s tick=%d time=%.3f" % [speed, i, (i + 1) * DT])
			print("      A=", ta[i])
			print("      B=", tb[i])
			return
	if ta.size() != tb.size():
		print("   A/B TRACE LENGTH MISMATCH %.1f m/s A=%d B=%d" % [speed, ta.size(), tb.size()])
	else:
		print("   A/B STATE IDENTICAL %.1f m/s ticks=%d" % [speed, count])


func _print_overlap_variant(speed: float, label: String, r: Dictionary) -> void:
	var starts: Array = []
	for event in r["swing_start_events"]:
		starts.append(float(event["time"]))
	var land_rate := float(r["landings"]) / maxf(float(r["window"]), 0.0001)
	print("   overlap A/B %.1f m/s %-12s cadence=%.3f landing_CV=%.3f start_CV=%.3f dswing=%.1f%% air=%.1f%% stretch_p=%.3f stretch_s=%.3f reach_xz=%.3f drift=%.4f" % [
			speed, label, land_rate, _even_cv(r["land_times"]), _even_cv(starts),
			100.0 * float(r["dswing"]) / maxf(float(r["ticks"]), 1.0),
			100.0 * float(r["air"]) / maxf(float(r["ticks"]), 1.0),
			r["stretch_p"], r["stretch_s"], r["reach_xz_p"], r["drift"]])


func _print_gate_attempts(speed: float, variant: String, r: Dictionary) -> void:
	var c: Core = r["core"]
	var events: Array = c.debug_gate_attempts
	var blocked: Array = []
	var min_margin := INF
	for event in events:
		var margin := float(event["partner_phase"]) - float(event["gate"])
		min_margin = minf(min_margin, margin)
		if bool(event["blocked"]):
			blocked.append(event)
	print("   gate trace %.1f m/s %s attempts=%d blocked=%d passed=%d min_phase_minus_gate=%.3f overlap_per_speed=%.3f overlap_start=%.2f" % [
		speed, variant, events.size(), blocked.size(), events.size() - blocked.size(),
		min_margin if not events.is_empty() else 0.0, c.overlap_per_speed, c.overlap_start])
	var count := mini(blocked.size(), 12)
	for i in count:
		var e: Dictionary = blocked[i]
		print("      BLOCK t=%.3f foot=%d phase=%.3f gate=%.3f margin=%.3f urg=%.3f [reach=%.3f yaw=%.3f total=%.3f] hip=%.3fL reach=%.3fL yaw=%.3f stance=%.3f" % [
			e["time"], e["foot"], e["partner_phase"], e["gate"],
			float(e["partner_phase"]) - float(e["gate"]), e["recovery_urgency"],
			e["reach_urgency"], e["yaw_urgency"], e["total_reach_urgency"],
			e["hip_d_ratio"], e["reach_ratio"], e["yaw_off"], e["since_land"]])

# Repeat the overlap-floor A/B on non-steady movement. This remains diagnostic only:
# match.json and production locomotion code are never modified by this harness.
func _check_overlap_ab_dynamic() -> void:
	var original := float(_tuning.get("overlap_start", 0.55))
	var fixed_face := func(_t: float, _v: Vector2, _f: Vector2) -> Vector2: return Vector2.RIGHT

	var start_stop := func(t: float) -> Vector2:
		return Vector2(5.0, 0.0) if (t >= 1.0 and t < 5.5) else Vector2.ZERO
	_run_overlap_ab_case("start-stop 0-5-0", 10.0, start_stop, _face_travel, 0.0, original)

	var cut_90 := func(t: float) -> Vector2:
		return Vector2(4.0, 0.0) if t < 4.0 else Vector2.from_angle(PI * 0.5) * 4.0
	_run_overlap_ab_case("cut 90 deg", 9.0, cut_90, _face_travel, 2.0, original)

	var reverse_180 := func(t: float) -> Vector2:
		return Vector2(4.0, 0.0) if t < 4.0 else Vector2.from_angle(PI) * 4.0
	_run_overlap_ab_case("reverse 180 deg", 9.0, reverse_180, _face_travel, 2.0, original)

	var strafe := func(_t: float) -> Vector2: return Vector2(0.0, 3.0)
	_run_overlap_ab_case("strafe 3 m/s", 11.0, strafe, fixed_face, 3.0, original)

	var backpedal := func(_t: float) -> Vector2: return Vector2(-3.0, 0.0)
	_run_overlap_ab_case("backpedal 3 m/s", 11.0, backpedal, fixed_face, 3.0, original)

	_tuning["overlap_start"] = original


func _run_overlap_ab_case(label: String, duration: float, want_fn: Callable,
		face_fn: Callable, window_start: float, original: float) -> void:
	_tuning["overlap_start"] = original
	var baseline := _run(duration, want_fn, face_fn, window_start)
	_tuning["overlap_start"] = 0.70
	var candidate := _run(duration, want_fn, face_fn, window_start)
	var cv_a := _even_cv(baseline["land_times"])
	var cv_b := _even_cv(candidate["land_times"])
	var ticks := maxf(float(baseline["ticks"]), 1.0)
	var dswing_a := 100.0 * float(baseline["dswing"]) / ticks
	var dswing_b := 100.0 * float(candidate["dswing"]) / maxf(float(candidate["ticks"]), 1.0)
	var ca: Core = baseline["core"]
	var cb: Core = candidate["core"]
	print("   dynamic A/B %-18s A(CV=%.3f dswing=%.1f%% yaw=%.2f reach=%.3f) B(CV=%.3f dswing=%.1f%% yaw=%.2f reach=%.3f)" % [
		label, cv_a, dswing_a, baseline["max_planted_yaw"], baseline["peak_ratio"],
		cv_b, dswing_b, candidate["max_planted_yaw"], candidate["peak_ratio"]])
	print("      gate blocks A=%d/%d B=%d/%d" % [
		_count_blocked(ca.debug_gate_attempts), ca.debug_gate_attempts.size(),
		_count_blocked(cb.debug_gate_attempts), cb.debug_gate_attempts.size()])
	_compare_dynamic_runs(label, baseline, candidate)


func _count_blocked(events: Array) -> int:
	var count := 0
	for event in events:
		if bool(event["blocked"]):
			count += 1
	return count


func _compare_dynamic_runs(label: String, a: Dictionary, b: Dictionary) -> void:
	var ta: Array = a["state_trace"]
	var tb: Array = b["state_trace"]
	var count := mini(ta.size(), tb.size())
	for i in count:
		if ta[i] != tb[i]:
			print("      A/B STATE DIVERGENCE %s tick=%d time=%.3f" % [label, i, (i + 1) * DT])
			return
	if ta.size() != tb.size():
		print("      A/B TRACE LENGTH MISMATCH %s A=%d B=%d" % [label, ta.size(), tb.size()])
	else:
		print("      A/B STATE IDENTICAL %s ticks=%d" % [label, count])


# Stand 1 s, run to 5 m/s, hold, brake to a stop. The first strides after a standing start are
# where a planted foot is most likely to be left behind.
func _check_start_stop() -> void:
	var label := "start/stop 0-5-0 m/s"
	var want_fn := func(t: float) -> Vector2:
		return Vector2(5.0, 0.0) if (t >= 1.0 and t < 5.5) else Vector2.ZERO
	var r := _run(10.0, want_fn, _face_travel, 0.0)
	_row(label, r)
	_check_common(label, r, false)
	var settle := float(r["last_land"]) - 5.5
	print("   last foot landed %.2f s after the body was told to stop" % settle)
	if settle > 1.5:
		_warn("%s: feet still stepping %.2f s after the stop command" % [label, settle])
	var c: Core = r["core"]
	var worst := 0.0
	for i in 2:
		var side := 1.0 if i == 0 else -1.0
		var rest: Vector2 = c.pos + Vector2(-c.fwd.y, c.fwd.x) * c.stance_half_width * side
		worst = maxf(worst, (c.foot_xz[i] - rest).length())
	print("   final foot offset from rest: %.3f m (idle_limit %.2f)" % [worst, c.idle_limit])
	if worst > c.idle_limit + 0.05:
		_warn("%s: feet ended %.3f m from rest" % [label, worst])


# Run at 4 m/s along +x, then want a velocity `angle` radians to the left.
func _check_cut(label: String, angle: float) -> void:
	var want_fn := func(t: float) -> Vector2:
		return Vector2(4.0, 0.0) if t < 4.0 else Vector2.from_angle(angle) * 4.0
	var r := _run(9.0, want_fn, _face_travel, 2.0)
	_row(label, r)
	_check_common(label, r, false)
	var c: Core = r["core"]
	print("   max planted-foot yaw vs body: %.2f rad (turn_limit %.2f), max swing-foot speed %.1f m/s, max pelvis accel %.1f m/s^2" % [
			r["max_planted_yaw"], c.turn_limit, r["max_foot_speed"], r["max_pelvis_acc"]])
	if float(r["max_planted_yaw"]) > c.turn_limit * 1.6:
		_warn("%s: a planted foot stayed %.2f rad off the body heading (twisted ankle)" % [label, r["max_planted_yaw"]])


# A celebrating player standing on planted boots while his heading spins 180 deg
# (turning to the crowd after a goal): the planted boots must PIVOT on the grass once
# the hip composite is used up — external (toes out) up to the footballer ER+ankle-twist
# composite, internal (toes across) the smaller IR one — instead of sitting and winding
# the hips. The old symmetric 1.0 rad (57 deg) budget let both hips sit 16 deg past even
# the flexed kick budget; the Phase 4 audit's cheer_pivot phase checks the drawn body
# against the same numbers.
func _check_celebration_pivot() -> void:
	var c := _make_core()
	c.reset(Vector2.ZERO, Vector2.RIGHT)
	var worst_out := 0.0
	var worst_in := 0.0
	var pivots := 0
	var t := 0.0
	while t < 3.0:
		# Standing still; the heading sweeps 180 deg over 1.2 s, like a player
		# turning to face the crowd with his arms up.
		var face := Vector2.from_angle(clampf(t - 0.5, 0.0, 1.2) / 1.2 * PI)
		var before := Vector2(c.foot_yaw[0], c.foot_yaw[1])
		c.step(0.03, Vector2.ZERO, Vector2(0.0, 0.0), face)
		for i in 2:
			if c.swinging[i] != 0 or i == c.kick_foot:
				continue
			var off := wrapf(c.foot_yaw[i] - face.angle(), -PI, PI)
			# External on the foot's own side: the left boot turned left of the
			# heading, the right boot right of it.
			var ext := off * (1.0 if i == 0 else -1.0)
			if ext >= 0.0:
				worst_out = maxf(worst_out, ext)
			else:
				worst_in = maxf(worst_in, -ext)
			# A planted boot pivoting in place is the expected celebration turn.
			if absf(wrapf(c.foot_yaw[i] - before[i], -PI, PI)) > 0.001:
				pivots += 1
		t += 0.03
	print("celebration pivot: worst planted yaw out %.2f rad (budget %.2f), in %.2f rad (budget %.2f), %d pivot ticks" % [
			worst_out, c.hip_yaw_pivot_out, worst_in, c.hip_yaw_pivot_in, pivots])
	# One tick of the pivot rate may trail the sweep: 0.05 rad of trailing is the
	# measured worst (the sweep is 2.6 rad/s; the pivot chases at pivot_rate).
	if worst_out > c.hip_yaw_pivot_out + 0.05 or worst_in > c.hip_yaw_pivot_in + 0.05:
		_fail("celebration pivot: a planted boot sat %.2f/%.2f rad off the heading (budgets %.2f/%.2f) — the hips wound instead of the boots pivoting" % [
				worst_out, worst_in, c.hip_yaw_pivot_out, c.hip_yaw_pivot_in])


# Constant wanted velocity with the body held facing +x: strafing and backpedalling.
func _check_fixed_face(label: String, want: Vector2, _unused: float) -> void:
	var want_fn := func(_t: float) -> Vector2: return want
	var face_fn := func(_t: float, _v: Vector2, _f: Vector2) -> Vector2: return Vector2.RIGHT
	var r := _run(11.0, want_fn, face_fn, 3.0)
	_row(label, r)
	_check_common(label, r, true)
	if int(r["landings"]) == 0:
		_fail("%s: moving but no step ever landed" % label)
	if want.length() < 2.2 and int(r["dswing"]) > 0:
		var frac := float(r["dswing"]) / maxf(float(r["ticks"]), 1.0)
		if frac > 0.05:
			_fail("%s: both feet swinging for %.1f%% of ticks at walking pace" % [label, 100.0 * frac])


# Jockeying: 1.4 m/s forward, then backward, every 1.5 s, always facing +x.
func _check_shuffle() -> void:
	var label := "shuffle fwd/back 1.4"
	var want_fn := func(t: float) -> Vector2:
		return Vector2(1.4, 0.0) if int(t / 1.5) % 2 == 0 else Vector2(-1.4, 0.0)
	var face_fn := func(_t: float, _v: Vector2, _f: Vector2) -> Vector2: return Vector2.RIGHT
	var r := _run(12.0, want_fn, face_fn, 3.0)
	_row(label, r)
	_check_common(label, r, false)


# Dribbling touches with the toe, the inside and the outside of the boot, for both feet and three push
# directions: at the contact time the boot's striking sphere must be touching the ball (centre
# distance = ball radius + boot sphere radius), and the boot must be turned the way the surface needs.
func _check_touch_surfaces() -> void:
	var names := ["toe", "inside", "outside"]
	var worst := 0.0
	var bad := 0
	for foot in 2:
		for surface in 3:
			for ang in [0.0, 0.6, -0.6]:
				var c := _make_core()
				c.reset(Vector2.ZERO, Vector2.RIGHT)
				var ball := Vector3(0.55, 0.11, 0.0)
				c.set_ball(ball, Vector3.ZERO)
				var dir := Vector2.from_angle(float(ang))
				c.begin_kick(foot, dir, 4.0, 0.09, 0.0, 0.12, 0.0, surface)
				for k in 3:
					c.step(0.03, Vector2.ZERO, Vector2.ZERO, Vector2.RIGHT)
				var gap := (c.sphere_centre(foot, 1) - ball).length()
				var want := 0.11 + c.sphere_radius(1)
				worst = maxf(worst, absf(gap - want))
				var side := 1.0 if foot == 0 else -1.0
				var expect_off := 0.0
				if surface == 1:
					expect_off = side * c.inside_yaw
				elif surface == 2:
					expect_off = -side * c.outside_yaw
				var yaw_off := wrapf(c.foot_yaw[foot] - float(ang), -PI, PI)
				if absf(gap - want) > 0.02 or absf(wrapf(yaw_off - expect_off, -PI, PI)) > 0.05:
					bad += 1
					print("   touch miss: foot %d %s dir %.1f: gap error %.3f m, yaw offset %.2f (expected %.2f)" % [
							foot, names[surface], ang, gap - want, yaw_off, expect_off])
	print("touch surfaces (toe/inside/outside, both feet, 3 directions): worst contact error %.4f m, %d bad" % [worst, bad])
	if bad > 0:
		_fail("touch surfaces: %d combinations did not meet the ball with the right part of the boot" % bad)


# Two identical runs must end in an identical state: match replays depend on it.
func _check_determinism() -> void:
	var want_fn := func(t: float) -> Vector2:
		return Vector2.from_angle(0.7 * sin(t * 0.8)) * (3.0 + 2.0 * sin(t))
	var a := _run(8.0, want_fn, _face_travel, 0.0)
	var b := _run(8.0, want_fn, _face_travel, 0.0)
	var ca: Core = a["core"]
	var cb: Core = b["core"]
	var same: bool = ca.foot_xz == cb.foot_xz and ca.foot_h == cb.foot_h and ca.pelvis_h == cb.pelvis_h \
			and ca.lean_fwd == cb.lean_fwd and a["landings"] == b["landings"]
	print("determinism (2 identical runs): %s" % ("identical" if same else "DIFFERENT"))
	if not same:
		_fail("determinism: identical inputs produced different core state")


func _fail(msg: String) -> void:
	_failures += 1
	print("FAIL: ", msg)


func _warn(msg: String) -> void:
	_warnings += 1
	print("WARN: ", msg)
