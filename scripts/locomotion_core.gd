# Procedural gait core: planted / swinging feet, step logic, pelvis, upper-body outputs,
# kick and touch trajectories. No nodes, no skeleton, no allocation per step: it runs the same
# in the simulation (30 Hz, headless) and in a view, for any character.
#
# Space: ground plane (x, z) as Vector2 and height as float. Left is Vector2(-f.y, f.x), the same
# convention the simulation uses, so the core never depends on handedness. Foot 0 is the left foot.
#
# A planted foot is fixed in the world. A swinging foot travels from where it left to a landing
# spot predicted from the body's velocity (half a stance length ahead of its rest position at the
# moment it lands). A planted foot lifts when it has fallen behind its rest position by more than
# half the stance length, or is too far sideways, or has turned too far from the body.
extends RefCounted

const GaitReference := preload("res://scripts/gait_reference.gd")

# ---- tuning (ProceduralLocomotion exposes all of these) -------------------------------------
var leg_length := 0.795            # hip to ankle, straight, metres (thigh + calf)
var ankle_height := 0.085          # ankle above the sole
var hip_half_width := 0.088
var stance_half_width := 0.10      # rest position of each foot, sideways from the centre line
var keeper_set := 0.0               # Phase 5: 1 = set-stance keeper at rest; feet rest wide (75% leg apart)
var keeper_stance_frac := 0.375     # each foot rests this fraction of leg length from the centre line
var _set_blend := 0.0               # filtered keeper-set blend, fades out with speed
var stance_base := 0.56            # stance length S = leg_length * (stance_base + stance_per_speed * speed)
var stance_per_speed := 0.19
var stance_min := 0.40             # S limits, in leg lengths
var stance_max := 1.25
var swing_time_slow := 0.50        # seconds per swing at a walk
var swing_time_stop := 0.30        # controlled recovery step when braking to a stand
var swing_time_fast := 0.36        # ... and at a sprint (a real leg is off the ground about this long)
var swing_time_per_speed := 0.025
var lift_slow := 0.07              # walk swing sole clearance, metres (CMU-measured ~0.088 leg
                                   # lengths, band [0.065, 0.173]; match.json carries the same value)
var lift_fast := 0.22
var crouch_fast := 0.07            # pelvis lowered at sprint, metres
var fly_speed := 5.2               # DEPRECATED: kept only so old data files load; the gait below no longer uses it
var overlap_start := 0.55          # gate floor at full sprint: earliest fraction of the partner swing a lift may start
var recovery_overlap_floor := 0.48 # severe reach/yaw recovery may release slightly before the normal anti-phase gate
var yaw_recovery_overlap_floor := 0.30 # severe planted-foot twist may release earlier than reach-only recovery
var overlap_per_speed := 0.055     # how fast the flight window opens with speed (1.0 -> overlap_start over ~8 m/s)
var lag_factor := 0.50             # fraction of the stance length a planted foot may trail its rest position
var land_lead_per_speed := 0.05    # landing lead: how far ahead of its rest position a foot is placed, per m/s
var land_lead_min := 0.0           # walking heel-strike lands ahead of the body; raise this to re-centre the stance window
var land_lead_max := 0.18          # sprinters touch down almost under the body, so keep the run lead compact
var land_lead_walk_max := 0.36     # walking lead ceiling (human heel-strike ~0.30-0.36 m ahead); blends up to land_lead_max with speed
var land_accel_scale := 1.0       # fraction of measured acceleration used for touchdown prediction
var land_accel_max := 0.24         # maximum acceleration-based touchdown correction, metres
var side_limit := 0.28             # sideways error that forces a step while moving
var idle_limit := 0.22             # distance from rest that forces a step when nearly still
var turn_limit := 0.80             # foot yaw against body yaw (rad) that forces a step
var hip_yaw_pivot_out := 0.7156   # EXTERNAL composite a planted boot may be dragged before it pivots
                                   # on the grass: footballer hip ER 33 + ankle twist 8 deg
                                   # (data/body_profile.json; keep match.json in sync).
var hip_yaw_pivot_in := 0.5585    # INTERNAL composite (footballer hip IR 24 + ankle twist 8 deg) —
                                   # a human's toes cross the midline less far than they open out.
var pivot_rate := 10.0            # rad/s a planted boot pivots on the grass (forefoot/heel pivot in a turn)
var min_stance_time := 0.06
var stretch_limit := 0.98         # request recovery steps before the support leg forces a deep pelvis drop
var bob_max := 0.10                # maximum gait-driven pelvis drop below standing, beyond the sprint crouch
var heel_rise_slow := 0.045        # late-stance ankle rise at a walk (heel-off rocker), metres
var heel_rise_fast := 0.09         # ... at a sprint (forefoot contact): the trailing ankle lifts before toe-off
var heel_strike_rise := 0.033     # loading response: effective ankle lift at heel strike (dorsiflexed foot rolling flat)
var foot_flat_time := 0.16         # seconds from heel strike to the sole flat (the strike rise decays over this)
var lean_per_speed := 0.020
var lean_max := 0.26
var twist_amount := 0.20           # pelvis twist at full stride (rad); shoulders counter it.
                                   # No-data fallback: with gait_ref on, the CMU anchors replace it
                                   # (humans twist LESS at speed: walk 0.20 -> run 0.11 rad amplitude).
var arm_swing_amount := 0.90       # rad at full stride (no-data fallback; see gait_ref)
var elbow_walk := 0.30
var elbow_run := 1.10
# ---- CMU gait curve blend (data/mocap_ref/gait_blend.json) -------------------------------------
# When enabled and the data file loads, the upper-body amplitudes above become
# speed-anchored measured human baselines (walk/jog/run) via scripts/gait_reference.gd.
# The flat constants stay as the no-data fallback; arm/twist/lean_style are the
# per-player movement-signature multipliers applied on top of the HUMAN baseline
# (set by foot_physics.gd _style), not on top of the constant.
var gait_ref_enabled := true
var arm_style := 1.0
var twist_style := 1.0
var lean_style := 1.0
var gait_ref = null               # GaitReference.shared(), attached on first upper-body solve
var foot_mass := 4.0               # effective striking mass (kg), used by FootContact
var kick_power := 1.0              # scales the foot speed a kick can reach
var max_foot_speed := 24.0         # m/s a boot can be swung at
var touch_reach := 0.55            # a landing within this of the ball is aimed at it
# Touch surfaces (dribbling). Contact sphere offsets are in the boot's own frame (metres).
# 1 = inside edge, 2 = outside edge, 3 = outside-front/toe edge for a running push.
# Surface 3 keeps the toe pointed mostly forward while presenting the outside-front corner.
var inside_yaw := 1.35
var inside_fwd := 0.06
var inside_side := 0.045
var outside_yaw := 1.05
var outside_fwd := 0.10
var outside_side := 0.045
var outside_toe_yaw := 0.48
var outside_toe_fwd := 0.145
var outside_toe_side := 0.065

# ---- inputs of the current step ---------------------------------------------------------------
var pos := Vector2.ZERO
var vel := Vector2.ZERO
var fwd := Vector2.RIGHT
var speed := 0.0
var yaw_rate := 0.0                # + to the left
var accel := Vector2.ZERO          # smoothed, in world axes
var ball_pos := Vector3.ZERO
var ball_vel := Vector3.ZERO
var dribbling := false             # this body owns the ball: aim landings at it

# ---- per foot state ---------------------------------------------------------------------------
var foot_xz := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
var foot_h := PackedFloat32Array([0.0, 0.0])         # sole height
var foot_yaw := PackedFloat32Array([0.0, 0.0])       # direction the toes point, rad from +x
var foot_vel := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var swinging := PackedByteArray([0, 0])
var swing_t := PackedFloat32Array([0.0, 0.0])
var swing_T := PackedFloat32Array([0.3, 0.3])
var start_xz := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
var land_xz := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
var start_yaw := PackedFloat32Array([0.0, 0.0])
var land_yaw := PackedFloat32Array([0.0, 0.0])
var kick_entry_yaw := 0.0              # the foot's yaw before the current kick (the view ramps from it)
var lift := PackedFloat32Array([0.1, 0.1])
var since_land := PackedFloat32Array([1.0, 1.0])

# ---- body outputs -----------------------------------------------------------------------------
var pelvis_h := 0.9                # hip height above the ground
var pelvis_vy := 0.0
var pelvis_reach_limit := 0.9      # filtered support-foot reach ceiling
var sway := 0.0                    # sideways shift of the pelvis, + left
var pelvis_yaw := 0.0              # twist against the body, + to the left
var lean_fwd := 0.0
var lean_side := 0.0
var elbow := 0.3
var arm_swing := PackedFloat32Array([0.0, 0.0])      # + swings the arm forward
var stance_len := 0.5              # current S
var airborne := false

# ---- kick / touch ----------------------------------------------------------------------------
var kick_foot := -1
var kick_t := 0.0
var kick_contact_t := 0.0          # when the boot meets the ball
var kick_done := false             # contact time passed
var _tw := 0.1
var _ts := 0.1
var _tf := 0.15
var _from := Vector3.ZERO
var _wind := Vector3.ZERO
var _hit := Vector3.ZERO
var _n := Vector3.RIGHT
var _v := 10.0
var _L := 0.4
var _wind_dist := 0.4
var _ball_r := 0.11
var _foot_r := 0.065
var _strike_fwd := 0.13            # strike sphere ahead of the foot origin
var _strike_up := 0.065
var _k_fwd := 0.13                 # contact sphere of the current kick, in the boot's frame
var _k_side := 0.0                 # + towards the boot's left
var _yaw_off := 0.0                # boot yaw against the kick direction
var _surface := 0                  # 0 toe/laces, 1 inside of the foot, 2 outside of the foot
var _support_xz := Vector2.ZERO    # where the standing foot of a kick is put, beside the ball
var _support_yaw := 0.0

var debug_metrics_enabled := false
var debug_gate_trace_enabled := false # Captures gate decisions even before the measurement window.
var debug_phase_blocks := 0
var debug_blocked_reach_max := 0.0
var debug_blocked_partner_phase_max := 0.0
var debug_blocked_reach_requests := 0
var debug_blocked_yaw_requests := 0
var debug_yaw_recovery_releases := 0
var debug_yaw_attempts: Array[Dictionary] = []
var debug_gate_attempts: Array[Dictionary] = []
var debug_yaw_release_max_off := 0.0
var debug_yaw_release_phase := 0.0
var debug_yaw_release_speed := 0.0
var debug_blocked_yaw_max := 0.0
var debug_blocked_yaw_phase_max := 0.0
var debug_blocked_yaw_speed_at_max := 0.0
var debug_blocked_yaw_forced_at_max := false
var debug_blocked_yaw_gate_at_max := 0.0
var debug_blocked_displacement_requests := 0
var debug_blocked_actual_reach_max := 0.0
var debug_blocked_actual_reach_requests := 0
var debug_land_hip_reach_max := 0.0
var debug_land_body_offset_max := 0.0
var debug_pelvis_bob_clamp_max := 0.0
var debug_pelvis_best_at_clamp := 0.0
var debug_pelvis_floor_at_clamp := 0.0
var debug_pelvis_height_at_clamp := 0.0
var _debug_blocked_mask := 0
var _debug_blocked_phase := PackedFloat32Array([0.0, 0.0])

var _initialised := false
var _time := 0.0
var s_yaw := 0.0                   # filled by sample_foot
var s_pitch := 0.0

func side(i: int) -> float:
        return 1.0 if i == 0 else -1.0

func _left(f: Vector2) -> Vector2:
        return Vector2(-f.y, f.x)

func reset(p: Vector2, f: Vector2) -> void:
        debug_phase_blocks = 0
        debug_blocked_reach_max = 0.0
        debug_blocked_partner_phase_max = 0.0
        debug_blocked_reach_requests = 0
        debug_blocked_yaw_requests = 0
        debug_yaw_recovery_releases = 0
        debug_yaw_attempts.clear()
        debug_gate_attempts.clear()
        debug_yaw_release_max_off = 0.0
        debug_yaw_release_phase = 0.0
        debug_yaw_release_speed = 0.0
        debug_blocked_yaw_max = 0.0
        debug_blocked_yaw_phase_max = 0.0
        debug_blocked_yaw_speed_at_max = 0.0
        debug_blocked_yaw_forced_at_max = false
        debug_blocked_yaw_gate_at_max = 0.0
        debug_blocked_displacement_requests = 0
        debug_blocked_actual_reach_max = 0.0
        debug_blocked_actual_reach_requests = 0
        debug_land_hip_reach_max = 0.0
        debug_land_body_offset_max = 0.0
        debug_pelvis_bob_clamp_max = 0.0
        debug_pelvis_best_at_clamp = 0.0
        debug_pelvis_floor_at_clamp = 0.0
        debug_pelvis_height_at_clamp = 0.0
        _debug_blocked_mask = 0
        _debug_blocked_phase[0] = 0.0
        _debug_blocked_phase[1] = 0.0
        pos = p
        fwd = f.normalized() if f.length_squared() > 0.0001 else Vector2.RIGHT
        vel = Vector2.ZERO
        accel = Vector2.ZERO
        yaw_rate = 0.0
        var l := _left(fwd)
        for i in 2:
                foot_xz[i] = pos + l * stance_half_width * side(i)
                foot_h[i] = 0.0
                foot_yaw[i] = fwd.angle()
                foot_vel[i] = Vector3.ZERO
                swinging[i] = 0
                since_land[i] = 1.0
        kick_foot = -1
        pelvis_h = ankle_height + leg_length * 0.985
        pelvis_vy = 0.0
        pelvis_reach_limit = pelvis_h
        _initialised = true

func stand_height() -> float:
        return ankle_height + leg_length * 0.985

func set_ball(p: Vector3, v: Vector3) -> void:
        ball_pos = p
        ball_vel = v

# ---- stepping --------------------------------------------------------------------------------
func step(dt: float, p_pos: Vector2, p_vel: Vector2, p_face: Vector2) -> void:
        if dt <= 0.0:
                return
        if not _initialised or p_pos.distance_squared_to(pos) > 25.0:
                reset(p_pos, p_face)
        var prev_fwd := fwd
        var prev_vel := vel
        # Keeper set stance: live while slow, gone by jogging pace; filtered so the
        # widened rest positions ease in and out instead of snapping a planted boot.
        _set_blend = lerpf(_set_blend, keeper_set * clampf(1.0 - speed / 1.2, 0.0, 1.0), 1.0 - exp(-dt / 0.25))
        pos = p_pos
        vel = p_vel
        if p_face.length_squared() > 0.0001:
                fwd = p_face.normalized()
        speed = vel.length()
        _time += dt
        var k := 1.0 - exp(-dt / 0.12)
        yaw_rate = lerpf(yaw_rate, clampf(prev_fwd.angle_to(fwd) / dt, -8.0, 8.0), k)
        accel = accel.lerp(((vel - prev_vel) / dt).limit_length(9.0), 1.0 - exp(-dt / 0.2))
        stance_len = _stance(speed)
        _update_planted_heights(dt)
        _update_planted_yaw(dt)
        var old0 := _foot3(0)
        var old1 := _foot3(1)
        for i in 2:
                since_land[i] += dt
                if swinging[i] != 0 and i != kick_foot:
                        _advance_swing(i, dt)
        if kick_foot >= 0:
                _advance_kick(dt)
        _consider_steps(dt)
        # Solve the pelvis from actual support feet first, then keep each airborne
        # ankle inside the same two-bone reach envelope used by the view IK.
        _pelvis(dt)
        for i in 2:
                if swinging[i] != 0 and i != kick_foot:
                        _constrain_swing_reach(i)
        foot_vel[0] = (_foot3(0) - old0) / dt
        foot_vel[1] = (_foot3(1) - old1) / dt
        _debug_measure_blocked_reach()
        _upper_body(dt)

func _foot3(i: int) -> Vector3:
        return Vector3(foot_xz[i].x, foot_h[i], foot_xz[i].y)

# Late-stance heel-off: a human walker/runner rolls over the planted foot, and the trailing
# ANKLE rises 4-9 cm over the forefoot rocker before toe-off. The core used to keep planted
# feet pinned at sole height, which forced the pelvis down ~11 cm at every double support to
# satisfy hip-to-ankle reach with a straight segment — a "crouching" walk no human does
# (measured Phase 2: 113 mm peak-to-peak pelvis oscillation at a 1.5 m/s walk; human walking
# pelvis excursion is ~45-50 mm). The rise feeds the same foot_h that the pelvis solver, the
# step logic and the view render read, so the visible heel lifts exactly when the geometry
# uses it (the view's sample_foot heel pitch already matched this motion). The kick support
# foot stays flat (players plant beside the ball), and the rise is filtered so it never pops.
func _update_planted_heights(dt: float) -> void:
        var dir := vel / speed if speed > 0.3 else Vector2.ZERO
        var rise := 0.0
        if dir != Vector2.ZERO:
                rise = lerpf(heel_rise_slow, heel_rise_fast, smoothstep(0.3, 7.0, speed))
        var k := 1.0 - exp(-dt / 0.08)
        for i in 2:
                if swinging[i] != 0 or i == kick_foot:
                        continue
                var late := 0.0
                if dir != Vector2.ZERO:
                        var behind := (_rest(i, pos, fwd) - foot_xz[i]).dot(dir)
                        late = smoothstep(0.15, 0.5, behind / maxf(0.1, stance_len))
                foot_h[i] = lerpf(float(foot_h[i]), rise * late, k)

# A planted foot is fixed in the world — including its yaw. When the body heading turns
# faster than the step logic can release the support foot (anti-phase gate: the partner is
# still airborne), the yaw error between the planted toes and the heading used to grow past
# 1.6 rad (Phase 2 gait_metrics, reverse-180 "twisted ankle") — far beyond what a hip can
# absorb (footballer IR 24 + ER 33 deg, data/body_profile.json). A human does not twist the
# ankle there: he PIVOTS the boot on the grass — forefoot pivot when the foot trails the
# body, heel pivot when it leads. Beyond the hip composite the planted yaw chases the heading
# at a bounded pivot rate. The budget is ANATOMICAL and per direction: external (toes
# opening out) uses the ER composite, internal (toes crossing the midline) the smaller IR
# one — a hip cannot wind inward as far as it can open. Unlike the Phase 3 version this
# budget sits BELOW the step request threshold (turn_limit): a standing body whose heading
# spins (a celebrating player turning to the crowd) pivots his boots on the grass instead of
# winding both hips past their budget, and a running turn still steps — displacement, lag and
# reach requests release the feet independently of the yaw request. Kicks never pivot: the
# plant beside the ball is fixed by begin_kick and the strike geometry is solved against it.
func _update_planted_yaw(dt: float) -> void:
        if kick_foot >= 0:
                return
        var body_yaw := fwd.angle()
        for i in 2:
                if swinging[i] != 0:
                        continue
                var off := wrapf(foot_yaw[i] - body_yaw, -PI, PI)
                # External on the foot's own side: the left boot turned left of the heading,
                # the right boot right of it. +off is left-positive yaw, so off * side(i) > 0
                # is external rotation for this foot.
                var budget := hip_yaw_pivot_out if off * side(i) > 0.0 else hip_yaw_pivot_in
                if absf(off) <= budget:
                        continue
                var excess := absf(off) - budget
                foot_yaw[i] = wrapf(foot_yaw[i] - signf(off) * minf(excess, pivot_rate * dt), -PI, PI)

func _stance(sp: float) -> float:
        return leg_length * clampf(stance_base + stance_per_speed * sp, stance_min, stance_max)

func swing_duration(sp: float) -> float:
        if sp <= 0.35:
                return clampf(swing_time_stop, 0.18, swing_time_slow)
        return clampf(swing_time_slow - swing_time_per_speed * sp, swing_time_fast, swing_time_slow)

func _rest(i: int, at: Vector2, f: Vector2) -> Vector2:
        # A keeper in his set stance stands with his feet about three quarters of leg
        # length apart (PLAYER_REALISM_PLAN Phase 5); the blend fades out with speed so a
        # charging keeper still runs a normal gait.
        var half := lerpf(stance_half_width, leg_length * keeper_stance_frac, _set_blend)
        return at + _left(f) * half * side(i)

func _consider_steps(dt: float) -> void:
        var dir := vel / speed if speed > 0.3 else Vector2.ZERO
        # Look one tick ahead so a trigger fires before the pose overextends, but capped at
        # 10 cm: a full tick of sprint travel (29 cm) stole that much ground contact and
        # pushed the cadence ~10% above the human band at top speed.
        var ahead := (vel * dt).limit_length(0.10)
        var lag0 := _lag(0, dir)
        var lag1 := _lag(1, dir)
        var first := 0 if lag0 >= lag1 else 1
        for n in 2:
                var i := first if n == 0 else 1 - first
                if swinging[i] != 0 or i == kick_foot:
                        continue
                if since_land[i] < min_stance_time:
                        continue
                var j := 1 - i
                var rest := _rest(i, pos, fwd)
                var e := foot_xz[i] - rest
                var displacement_recovery := (e - ahead).length() > leg_length * 1.15
                # Displacement recovery requests a step, but does not bypass anti-phase.
                # Even a large backpedal error must not lift the support foot while its
                # partner is airborne; external teleports should reset the gait explicitly.
                var forced := false
                var want := displacement_recovery
                if speed > 0.3:
                        var lag := (rest + ahead - foot_xz[i]).dot(dir)
                        var across := absf(e.dot(_left(dir)))
                        want = want or lag > stance_len * lag_factor or across > side_limit
                else:
                        want = want or e.length() > idle_limit
                var yaw_off := absf(wrapf(foot_yaw[i] - fwd.angle(), -PI, PI))
                want = want or yaw_off > turn_limit
                # A yaw error requests a step, but never removes the support foot
                # before its partner lands. Recovery urgency is handled by accelerating
                # the airborne partner below, preserving single-support safety.
                # Use the current full 3D hip-to-ankle reach. Predicting the body one tick
                # ahead made ordinary walking feet trigger early, then the emergency bypass
                # lifted the support leg while its partner was still airborne.
                var hip_xz := pos + _left(fwd) * hip_half_width * side(i)
                var hip_d := hip_xz.distance_to(foot_xz[i])
                var hip_dy := pelvis_h - (foot_h[i] + ankle_height)
                var hip_reach := sqrt(hip_d * hip_d + hip_dy * hip_dy)
                # Reach requests a recovery step, but it does not bypass anti-phase.
                # The pelvis solver keeps the planted leg within reach while the partner lands.
                var reach_trigger := leg_length * minf(stretch_limit, 1.02)
                # Request recovery before the support leg reaches its geometric limit.
                # A trigger alone is not enough: the partner's anti-phase gate used to
                # hold this foot down until the reach was already impossible.
                var horizontal_reach_trigger := leg_length * 0.82
                want = want or hip_d > horizontal_reach_trigger or hip_reach > reach_trigger
                if kick_foot >= 0 and not kick_done and not forced:
                        continue                  # the standing leg of a kick stays put, unless yaw recovery requires release
                if not want:
                        continue
                if swinging[j] != 0 and j != kick_foot:
                        # Preserve normal anti-phase timing; severe reach error may request
                        # a bounded late overlap so the trailing support foot is not left behind.
                        var gate := 1.0 if speed < 2.2 else clampf(1.0 - overlap_per_speed * (speed - 1.0), overlap_start, 1.0)
                        # Open the recovery window before the full 3D reach becomes critical.
                        # Horizontal extension and planted-foot yaw are earlier signals than
                        # total reach, which includes the large vertical hip-to-ankle distance.
                        # At ordinary gait values urgency is zero, preserving the normal gate.
                        # The horizontal band opens earlier than the geometric limit on purpose: a blocked
                        # step that waits until hip_d is near 1.0 L releases only after the leg has
                        # overstretched past the view's IK clamp (measured Phase 2: shuffle reach 1.116 L
                        # with the old 0.82..1.05 band; the recovery floor then cannot act in time).
                        var horizontal_ratio := hip_d / maxf(leg_length, 0.001)
                        var reach_urgency := smoothstep(0.72, 0.90, horizontal_ratio)
                        var yaw_urgency := smoothstep(turn_limit, turn_limit * 2.0, yaw_off)
                        var total_reach_ratio := hip_reach / maxf(leg_length, 0.001)
                        var total_reach_urgency := smoothstep(reach_trigger / maxf(leg_length, 0.001), 1.15, total_reach_ratio)
                        var recovery_urgency := maxf(maxf(reach_urgency, yaw_urgency), total_reach_urgency)
                        var recovery_floor := recovery_overlap_floor
                        if yaw_urgency > 0.0:
                                recovery_floor = minf(recovery_floor, yaw_recovery_overlap_floor)
                        gate = lerpf(gate, minf(gate, recovery_floor), recovery_urgency)
                        var partner_phase := swing_t[j] / maxf(swing_T[j], 0.001)
                        if debug_gate_trace_enabled:
                                debug_gate_attempts.append({
                                        "time": _time, "foot": i, "partner": j,
                                        "base_gate": 1.0 if speed < 2.2 else clampf(1.0 - overlap_per_speed * (speed - 1.0), overlap_start, 1.0),
                                        "gate": gate, "partner_phase": partner_phase,
                                                "blocked": partner_phase < gate,
                                        "recovery_urgency": recovery_urgency,
                                        "reach_urgency": reach_urgency, "yaw_urgency": yaw_urgency,
                                        "total_reach_urgency": total_reach_urgency,
                                        "yaw_off": yaw_off, "hip_d_ratio": horizontal_ratio,
                                        "reach_ratio": total_reach_ratio, "since_land": since_land[i]
                                })
                                if debug_gate_attempts.size() > 256:
                                        debug_gate_attempts.pop_front()
                        var yaw_released := partner_phase >= gate and yaw_off > turn_limit and yaw_urgency > 0.0
                        if debug_metrics_enabled and yaw_released:
                                debug_yaw_recovery_releases += 1
                                debug_yaw_release_max_off = maxf(debug_yaw_release_max_off, yaw_off)
                                debug_yaw_release_phase = partner_phase
                                debug_yaw_release_speed = speed
                        if debug_metrics_enabled and yaw_off > turn_limit * 0.75:
                                debug_yaw_attempts.append({
                                        "time": _time, "foot": i, "partner": j,
                                        "yaw_off": yaw_off, "yaw_urgency": yaw_urgency,
                                        "partner_phase": partner_phase, "partner_swing_t": swing_t[j],
                                        "partner_swing_T": swing_T[j], "gate": gate,
                                        "reach_urgency": reach_urgency,
                                        "total_reach_urgency": total_reach_urgency,
                                        "hip_d": hip_d, "hip_reach": hip_reach,
                                        "lag": _lag(i, dir), "since_land": since_land[i],
                                        "decision": "blocked" if partner_phase < gate else ("released" if yaw_released else "allowed")
                                })
                                if debug_yaw_attempts.size() > 24:
                                        debug_yaw_attempts.pop_front()
                        # Severe horizontal reach or foot-yaw error may use the configured
                        # overlap floor; ordinary steps retain the unmodified anti-phase gate.
                        if partner_phase < gate:
                                if debug_metrics_enabled:
                                        debug_phase_blocks += 1
                                        debug_blocked_reach_max = maxf(debug_blocked_reach_max, hip_reach / maxf(leg_length, 0.001))
                                        debug_blocked_partner_phase_max = maxf(debug_blocked_partner_phase_max, partner_phase)
                                        _debug_blocked_mask |= 1 << i
                                        _debug_blocked_phase[i] = partner_phase
                                        if hip_d > horizontal_reach_trigger or hip_reach > reach_trigger:
                                                debug_blocked_reach_requests += 1
                                        if yaw_off > turn_limit:
                                                debug_blocked_yaw_requests += 1
                                                if yaw_off > debug_blocked_yaw_max:
                                                        debug_blocked_yaw_max = yaw_off
                                                        debug_blocked_yaw_phase_max = partner_phase
                                                        debug_blocked_yaw_speed_at_max = speed
                                                        debug_blocked_yaw_forced_at_max = forced
                                                        debug_blocked_yaw_gate_at_max = gate
                                        if displacement_recovery:
                                                debug_blocked_displacement_requests += 1
                                continue
                elif j != kick_foot and speed < 2.2 and not forced:
                        # Walk stride centring: at walking speeds the anti-phase gate sits at
                        # 1.0, so the trailing foot lifts the instant the leading foot lands
                        # and the footfalls lock into a 0.57 / 0.43 phase split — the stride
                        # visibly alternates a long and a short step. Waiting a short dwell
                        # after the partner's heel-strike centres each swing inside the
                        # partner's stance, which is how a human times a walk: half-cycle
                        # phase, even steps, double support before and after every swing.
                        # The dwell is derived from the stance and swing durations the gait
                        # already uses; applied only when it is longer than one tick, since
                        # a sub-tick dwell fires on the landing tick alone and nudges the
                        # phase the wrong way near 1.5 m/s. Above 2.2 m/s the anti-phase gate
                        # has opened and the gait is already symmetric.
                        var dwell := clampf((stance_len / maxf(speed, 0.35) - swing_duration(speed)) * 0.5, 0.0, 0.12)
                        if dwell > dt and since_land[j] < dwell:
                                continue
                _begin_swing(i)

func _debug_measure_blocked_reach() -> void:
        if not debug_metrics_enabled or _debug_blocked_mask == 0:
                return
        for i in 2:
                if (_debug_blocked_mask & (1 << i)) == 0:
                        continue
                var hip := pos + _left(fwd) * hip_half_width * side(i)
                var horizontal := hip.distance_to(foot_xz[i])
                var vertical := pelvis_h - (foot_h[i] + ankle_height)
                var actual_reach := sqrt(horizontal * horizontal + vertical * vertical) / maxf(leg_length, 0.001)
                debug_blocked_actual_reach_max = maxf(debug_blocked_actual_reach_max, actual_reach)
                if horizontal > leg_length * 0.82 or actual_reach > minf(stretch_limit, 1.02):
                        debug_blocked_actual_reach_requests += 1
        _debug_blocked_mask = 0


func _lag(i: int, dir: Vector2) -> float:
        if swinging[i] != 0 or dir == Vector2.ZERO:
                return -1.0
        return (_rest(i, pos, fwd) - foot_xz[i]).dot(dir)

func _predict_land(i: int, T: float) -> Vector2:
        # Constant-velocity prediction is wrong during acceleration and braking. Use the
        # measured, smoothed acceleration for a bounded second-order correction. The cap
        # prevents stale acceleration from throwing touchdown far ahead during a hard cut.
        var accel_prediction := (accel * land_accel_scale * (0.5 * T * T)).limit_length(land_accel_max)
        var body := pos + vel * T * 0.95 + accel_prediction
        var yaw_at := fwd.angle() + yaw_rate * T * 0.5
        var f_at := Vector2.from_angle(yaw_at)
        var land := _rest(i, body, f_at)
        if speed > 0.3:
                # Keep the lead direction aligned with the predicted travel, especially while
                # braking. Fall back to current velocity if the prediction nearly stops.
                var predicted_velocity := vel + accel * land_accel_scale * T
                var lead_direction := predicted_velocity.normalized() if predicted_velocity.length_squared() > 0.09 else vel / speed
                # Touchdown lead ceiling is speed-shaped: at walking pace a human heel-strike
                # lands only ~0.30-0.36 m ahead of the hip (landing far out forces the pelvis
                # to squat at every early stance); at running speed footballers reach further,
                # so the ceiling blends up to land_lead_max.
                var lead_cap := lerpf(minf(land_lead_walk_max, land_lead_max), land_lead_max, smoothstep(0.3, 4.5, speed))
                land += lead_direction * clampf(speed * land_lead_per_speed, land_lead_min, lead_cap)
        # Touchdown reach is measured from the predicted hip, not the body centre.
        # The lateral hip offset matters when the landing target is close to full extension.
        var predicted_hip := body + _left(f_at) * hip_half_width * side(i)
        var off := land - predicted_hip
        var expected_pelvis := stand_height() - crouch_fast * smoothstep(0.3, 7.0, speed) - bob_max
        var vertical_reach := expected_pelvis - ankle_height
        var touchdown_reach := leg_length * 0.985
        var horizontal_cap := sqrt(maxf(0.0, touchdown_reach * touchdown_reach - vertical_reach * vertical_reach))
        if off.length() > horizontal_cap:
                land = predicted_hip + off.normalized() * horizontal_cap
        if debug_metrics_enabled:
                var hip_horizontal := predicted_hip.distance_to(land)
                var hip_vertical := vertical_reach
                var predicted_hip_reach := sqrt(hip_horizontal * hip_horizontal + hip_vertical * hip_vertical) / maxf(leg_length, 0.001)
                debug_land_hip_reach_max = maxf(debug_land_hip_reach_max, predicted_hip_reach)
                debug_land_body_offset_max = maxf(debug_land_body_offset_max, (land - body).length())
        return land

func _begin_swing(i: int) -> void:
        var T := swing_duration(speed)
        swinging[i] = 1
        swing_t[i] = 0.0
        swing_T[i] = T
        start_xz[i] = foot_xz[i]
        start_yaw[i] = foot_yaw[i]
        lift[i] = lerpf(lift_slow, lift_fast, smoothstep(0.3, 7.0, speed))
        _retarget(i, 1.0)

func _retarget(i: int, blend: float) -> void:
        if kick_foot >= 0 and i != kick_foot:
                land_xz[i] = _support_xz
                land_yaw[i] = _support_yaw
                return
        var T: float = swing_T[i]
        var land := _predict_land(i, T - swing_t[i])
        if dribbling and speed > 0.3:
                # A step that will land with the ball just ahead of the boot is aimed at it: a touch.
                var bp := Vector2(ball_pos.x, ball_pos.z) + Vector2(ball_vel.x, ball_vel.z) * (T - swing_t[i])
                var ahead := (bp - pos).dot(fwd)
                if ahead > 0.15 and bp.distance_to(land) < touch_reach and ball_pos.y < 0.4:
                        land = bp - fwd * 0.20 + _left(fwd) * 0.03 * side(i)
        land_xz[i] = land if blend >= 1.0 else land_xz[i].lerp(land, blend)
        var yaw_at := fwd.angle() + yaw_rate * (T - swing_t[i]) * 0.5
        land_yaw[i] = yaw_at

func _advance_swing(i: int, dt: float) -> void:
        # Swing phase advances in simulation time. Do not accelerate the phase to
        # compensate for a stretched support leg: that creates discontinuous foot
        # velocity and makes touchdown timing depend on IK error.
        swing_t[i] += dt
        # Keep the touchdown prediction live until late swing. The body keeps moving;
        # freezing the target at 70% leaves the final 30% of body travel unaccounted for.
        if swing_t[i] < swing_T[i] * 0.95:
                _retarget(i, 0.4)
        if swing_t[i] >= swing_T[i]:
                swinging[i] = 0
                foot_xz[i] = land_xz[i]
                foot_h[i] = 0.0
                foot_yaw[i] = land_yaw[i]
                since_land[i] = 0.0
                return
        var p := _swing_pos(i, swing_t[i])
        foot_xz[i] = Vector2(p.x, p.z)
        foot_h[i] = p.y
        foot_yaw[i] = lerp_angle(start_yaw[i], land_yaw[i], smoothstep(0.0, 1.0, swing_t[i] / swing_T[i]))

func _swing_pos(i: int, t: float) -> Vector3:
        var u := clampf(t / swing_T[i], 0.0, 1.0)
        # Give the foot a modest initial response so the body cannot outrun it
        # immediately after toe-off, while still easing to zero velocity at touchdown.
        # Cubic Hermite: initial phase slope 1.35, final slope 0.
        var e := 1.35 * u + 0.30 * u * u - 0.65 * u * u * u
        var xz := start_xz[i].lerp(land_xz[i], e)
        return Vector3(xz.x, lift[i] * sin(PI * u), xz.y)

# ---- pelvis ----------------------------------------------------------------------------------
func _constrain_swing_reach(i: int) -> void:
        # This is a geometric safety projection, not a new gait phase. The pelvis is
        # already solved from support feet; keep the airborne ankle inside the IK sphere.
        var hip := pos + _left(fwd) * hip_half_width * side(i)
        var vertical := pelvis_h - (foot_h[i] + ankle_height)
        var max_reach := leg_length * 0.985
        if absf(vertical) >= max_reach:
                foot_h[i] = maxf(0.0, pelvis_h - ankle_height - max_reach * 0.98)
                vertical = pelvis_h - (foot_h[i] + ankle_height)
        var horizontal_cap := sqrt(maxf(0.0, max_reach * max_reach - vertical * vertical))
        var offset := foot_xz[i] - hip
        var distance := offset.length()
        if distance > horizontal_cap and distance > 0.0001:
                foot_xz[i] = hip + offset * (horizontal_cap / distance)


func _pelvis(dt: float) -> void:
        var sp := smoothstep(0.3, 7.0, speed)
        var crouch := crouch_fast * sp
        var reach := leg_length * 0.99 * (1.0 - crouch / maxf(0.1, leg_length))
        var left := _left(fwd)
        var best := 1.0e9
        var max_support_reach := 0.0
        var supports := 0
        var ceilings := [-1.0, -1.0]
        for i in 2:
                if i == kick_foot or swinging[i] != 0:
                        continue
                var hip := pos + left * hip_half_width * side(i)
                var d := hip.distance_to(foot_xz[i])
                # Loading response (Phase 2 open item): at heel strike the ankle rides high on
                # a dorsiflexed boot; the sole rolls flat over the first part of stance.
                var rise := 0.0
                if since_land[i] < foot_flat_time:
                        rise = heel_strike_rise * (1.0 - since_land[i] / foot_flat_time)
                var support_vertical := pelvis_h - (foot_h[i] + ankle_height + rise)
                max_support_reach = maxf(max_support_reach, sqrt(d * d + support_vertical * support_vertical))
                if d >= reach:
                        # No pelvis height can solve a support foot whose horizontal
                        # distance already exceeds the leg length. Do not turn that
                        # impossible geometry into a fake zero-height square-root result.
                        ceilings[i] = foot_h[i] + ankle_height + rise
                else:
                        var support_dy := sqrt(reach * reach - d * d)
                        ceilings[i] = foot_h[i] + ankle_height + rise + support_dy
                supports += 1
        for i in 2:
                if ceilings[i] > 0.0:
                        best = minf(best, ceilings[i])
        airborne = supports == 0
        var target := stand_height() - crouch
        var support_emergency := false
        if supports > 0:
                # A support foot can change in one simulation tick. Filter the resulting
                # reach ceiling so a new support leg cannot teleport the pelvis vertically.
                # The small emergency margin below remains available to protect the planted
                # ankle from a large transient mismatch while the ceiling catches up.
                var nominal_bob_floor := stand_height() - crouch - bob_max
                # Only override the presentation floor after the actual planted leg
                # exceeds its configured stretch budget. A low support-derived ceiling
                # alone is normal during walking and must not collapse the whole body.
                support_emergency = max_support_reach > leg_length * stretch_limit and best < pelvis_reach_limit and best + 0.015 < nominal_bob_floor
                if support_emergency:
                        # Once the planted leg exceeds its reach budget, the visual bob floor
                        # must not force the pelvis to remain above the only feasible support height.
                        # The critically damped pelvis spring still smooths the descent.
                        pelvis_reach_limit = minf(pelvis_reach_limit, best)
                else:
                        var limit_rate := 2.0 if best < pelvis_reach_limit else 3.0
                        pelvis_reach_limit = move_toward(pelvis_reach_limit, best, limit_rate * dt)
                target = minf(pelvis_reach_limit, target)
        else:
                pelvis_reach_limit = move_toward(pelvis_reach_limit, stand_height(), 3.0 * dt)
                target += 0.03 * sp                        # flight: the body rises a little
                # Flight has no planted support foot, but the knees/ankles still have finite reach.
                if best < 1.0e8:
                        target = minf(target, best)
        # Keep the gait's vertical pelvis excursion bounded. The support-foot reach trigger
        # is deliberately earlier (stretch_limit) so this does not turn into a long-leg stretch.
        var bob_floor := stand_height() - crouch - bob_max
        # The nominal bob limit is a presentation preference, not a stronger constraint
        # than a planted leg's physical reach. In an emergency, lower the floor to the
        # support-derived ceiling instead of stretching the leg to preserve pelvis height.
        support_emergency = support_emergency or (supports > 0 and max_support_reach > leg_length * stretch_limit and best + 0.015 < bob_floor)
        if support_emergency:
                bob_floor = minf(bob_floor, best + 0.015)
        if debug_metrics_enabled and target < bob_floor:
                var clamp_amount := bob_floor - target
                if clamp_amount > debug_pelvis_bob_clamp_max:
                        debug_pelvis_bob_clamp_max = clamp_amount
                        debug_pelvis_best_at_clamp = best
                        debug_pelvis_floor_at_clamp = bob_floor
                        debug_pelvis_height_at_clamp = pelvis_h
        target = maxf(target, bob_floor)
        # Critically damped follow: a foot strike is absorbed instead of snapping.
        # Exact step of a critically damped spring (stable at any dt).
        # A very stiff pelvis spring turned every support-foot change into a visible
        # vertical pop. Give the mass a little more travel time; keep the exact
        # critically damped integration so the response stays stable at any tick rate.
        var w := 2.0 / 0.11
        var err := pelvis_h - target
        var decay := exp(-w * dt)
        var carry := pelvis_vy + w * err
        pelvis_h = target + (err + carry * dt) * decay
        pelvis_vy = (pelvis_vy - carry * w * dt) * decay
        var pelvis_min := bob_floor if support_emergency else maxf(stand_height() * 0.7, bob_floor)
        pelvis_h = clampf(pelvis_h, pelvis_min, stand_height() + 0.05)
        if best < 1.0e8:
                # Keep the IK reach safeguard for both support and swing feet, but cap only
                # a small transient overshoot. The bob floor remains the hard visual limit.
                var emergency_ceiling := maxf(best + 0.015, bob_floor)
                if pelvis_h > emergency_ceiling:
                        pelvis_h = emergency_ceiling
                        pelvis_vy = minf(pelvis_vy, 0.0)
        var side_load := 0.0
        for i in 2:
                if swinging[i] == 0 and i != kick_foot:
                        side_load += side(i)
        sway = lerpf(sway, 0.012 * side_load * (1.0 - sp * 0.6), 1.0 - exp(-dt / 0.1))

func _upper_body(dt: float) -> void:
        # Keep pelvis/trunk response speed-dependent, but do not use the same ramp
        # for arm swing: a human visibly swings the arms while walking, not only sprinting.
        var sp := smoothstep(0.2, 7.0, speed)
        var walk_drive := smoothstep(0.12, 0.75, speed)
        var run_blend := smoothstep(1.8, 6.0, speed)
        # Keep the upper body alive at ordinary walking speed; arm swing follows the legs.
        var arm_drive := walk_drive * lerpf(0.60, 1.0, run_blend)
        var torso_drive := walk_drive * lerpf(0.55, 1.0, run_blend)
        # ---- CMU curve blend: swap the flat amplitudes for measured human baselines at
        # this speed (pelvis twist falls with speed, arm swing follows the measured band,
        # the trunk lean baseline is the captured hips->head pitch). Above the fastest
        # measured anchor each channel has its own policy (see gait_reference.gd). The
        # legacy constants remain the fallback when the data is absent or fails checks.
        # With the data live, the hand-tuned speed scaling inside the drives is switched
        # off (arm 0.60->1.0, torso 0.55->1.0): the anchors already carry the speed
        # profile, scaling both would double-count it. Only the stand-still gate
        # (walk_drive) remains.
        var twist_amp := twist_amount
        var arm_amp := arm_swing_amount
        var elbow_target := lerpf(elbow_walk, elbow_run, run_blend)
        var lean_base := lean_per_speed * speed
        if gait_ref_enabled and gait_ref == null:
                gait_ref = GaitReference.shared()
        if gait_ref != null and gait_ref.ok:
                twist_amp = gait_ref.pelvis_yaw_amp(speed, twist_amount) * twist_style
                arm_amp = gait_ref.arm_swing_amp(speed, arm_swing_amount) * arm_style
                var elbow_cm: float = gait_ref.elbow(speed, elbow_run) * arm_style
                if elbow_cm == elbow_cm:      # not NAN (defensive: ok was checked)
                        elbow_target = elbow_cm
                var lean_cm: float = gait_ref.trunk_lean(speed, lean_per_speed * speed) * lean_style
                if lean_cm == lean_cm:
                        lean_base = lean_cm
                arm_drive = walk_drive
                torso_drive = walk_drive
        var f0 := (foot_xz[0] - pos).dot(fwd)
        var f1 := (foot_xz[1] - pos).dot(fwd)
        var span := maxf(0.2, stance_len * 0.6)
        var n0 := clampf(f0 / span, -1.0, 1.0)
        var n1 := clampf(f1 / span, -1.0, 1.0)
        # Opposite-arm gait: a forward leg drives its same-side arm backwards.
        # With the CMU blend on, the amplitude is the measured human arm pitch at this
        # speed and the legacy drive scaling would double-count the speed profile.
        # Pelvic rotation must remain visible at walking speed; the shoulders
        # counter-rotate in PoseRig (chest_counter).
        # Phase 4 finding, closed: the stride twist is driven by foot lag, which has no gait
        # meaning while a kick is live (it pointed the wrong way mid-strike in the audit).
        # While kick_foot is set the gait twist is filtered to zero so the pose channels
        # own the pelvis; the filter keeps the fade pop-free at both 30 Hz and 60 Hz.
        if kick_foot >= 0:
                pelvis_yaw = lerpf(pelvis_yaw, 0.0, 1.0 - exp(-dt / 0.06))
                torso_drive = 0.0
        else:
                pelvis_yaw = -twist_amp * torso_drive * clampf((f0 - f1) / (span * 1.6), -1.0, 1.0)
        arm_swing[0] = -arm_amp * arm_drive * n0
        arm_swing[1] = -arm_amp * arm_drive * n1
        # Keep a little natural asymmetry without suppressing the forward arm drive.
        for k in 2:
                if arm_swing[k] > 0.0:
                        arm_swing[k] *= 0.82
        elbow = elbow_target
        var a_fwd := accel.dot(fwd)
        var a_side := accel.dot(_left(fwd))
        lean_fwd = clampf(lean_base + 0.019 * a_fwd, -0.12, lean_max)
        lean_side = clampf(0.015 * a_side + yaw_rate * smoothstep(1.8, 6.0, speed) * 0.055, -0.24, 0.24)   # + leans to the left, into the turn
        if kick_foot >= 0 and not kick_done:
                # Lean toward the ball and bring the shoulders round with the swing.
                lean_fwd = clampf(lean_fwd + 0.10 * clampf(kick_t / maxf(0.01, kick_contact_t), 0.0, 1.0), -0.12, lean_max)

# ---- sampling for rendering --------------------------------------------------------------
# Foot position `back` seconds before the latest step (the view renders between two steps).
# Returns (x, height, z); s_yaw and s_pitch are set for the same instant.
func sample_foot(i: int, back: float) -> Vector3:
        if i == kick_foot:
                var t := maxf(0.0, kick_t - back)
                var p := _kick_pos(t)
                s_yaw = _n_yaw() + _yaw_off
                var after := t - _tw - _ts
                s_pitch = clampf(-0.35 + 0.8 * smoothstep(_tw, _tw + _ts, t), -0.5, 0.5) if after < 0.0 else 0.4 * (1.0 - smoothstep(0.0, _tf, after))
                if _surface != 0:
                        s_pitch *= 0.2         # side-of-the-foot touches keep the boot nearly flat
                return p
        if swinging[i] != 0:
                var t2 := maxf(0.0, swing_t[i] - back)
                var q := _swing_pos(i, t2)
                var u := clampf(t2 / swing_T[i], 0.0, 1.0)
                s_yaw = lerp_angle(start_yaw[i], land_yaw[i], smoothstep(0.0, 1.0, u))
                # Toes drop as the boot leaves the ground, and come up for the heel strike.
                s_pitch = -0.7 * pow(1.0 - u, 3.0) + 0.35 * smoothstep(0.6, 0.95, u) * (1.0 - smoothstep(0.97, 1.0, u))
                return q
        s_yaw = foot_yaw[i]
        # Heel rises late in the stance, as the body passes over.
        var dir := vel / speed if speed > 0.3 else Vector2.ZERO
        var late := 0.0
        if dir != Vector2.ZERO:
                late = smoothstep(0.15, 0.5, (_rest(i, pos, fwd) - foot_xz[i]).dot(dir) / maxf(0.1, stance_len))
        s_pitch = -0.55 * late
        return _foot3(i)

# ---- kick and touch -----------------------------------------------------------------------
# A kick starts with the standing foot fixed beside the ball, a wind-up, then a swing whose speed
# rises all the way into the ball (constant acceleration over the last stretch).
# begin_kick: foot to swing, direction on the ground, speed the boot should reach, seconds until it
# meets the ball, wind-up length in metres (0 for a touch), follow-through seconds.
# surface: 0 toe/laces (every kick), 1 inside of the foot, 2 outside of the foot (dribbling touches).
func begin_kick(foot: int, dir: Vector2, boot_speed: float, t_contact: float, wind_dist: float, follow: float, rise: float = 0.0, surface: int = 0) -> void:
        if foot < 0 or foot > 1:
                return
        _set_surface(foot, surface)
        # The yaw this foot carried into the kick: the view ramps the drawn boot from it
        # to the strike yaw over the wind-up (a real passer opens the leg, he does not
        # snap it). The simulation's own foot_yaw stays exact from the first tick.
        kick_entry_yaw = foot_yaw[foot]
        kick_foot = foot
        kick_t = 0.0
        kick_contact_t = maxf(0.03, t_contact)
        kick_done = false
        swinging[foot] = 0
        _wind_dist = wind_dist
        _tf = maxf(0.05, follow)
        var d := dir.normalized() if dir.length_squared() > 0.0001 else fwd
        _n = Vector3(d.x, rise, d.y).normalized()
        _v = clampf(boot_speed * kick_power, 1.0, max_foot_speed)
        _ts = clampf(kick_contact_t * 0.5, 0.04, 0.16) if wind_dist > 0.01 else kick_contact_t
        _tw = maxf(0.0, kick_contact_t - _ts)
        _from = _foot3(foot)
        _aim_kick()
        # The other foot is the standing one: put it beside the ball if it is still in the air.
        var other := 1 - foot
        var bp := Vector2(_hit.x, _hit.z)
        _support_xz = bp - d * 0.02 + _left(d) * (0.20 * side(other))
        _support_yaw = d.angle()
        if swinging[other] != 0:
                land_xz[other] = _support_xz
                land_yaw[other] = _support_yaw

func _set_surface(foot: int, surface: int) -> void:
        _surface = surface
        _yaw_off = 0.0
        _k_fwd = _strike_fwd
        _k_side = 0.0
        if surface == 1:
                _yaw_off = side(foot) * inside_yaw
                _k_fwd = inside_fwd
                _k_side = -side(foot) * inside_side
        elif surface == 2:
                _yaw_off = -side(foot) * outside_yaw
                _k_fwd = outside_fwd
                _k_side = side(foot) * outside_side
        elif surface == 3:
                _yaw_off = -side(foot) * outside_toe_yaw
                _k_fwd = outside_toe_fwd
                _k_side = side(foot) * outside_toe_side

# Where the boot has to be: its striking sphere on the far side of the ball from the kick direction.
func _aim_kick() -> void:
        var t_left := maxf(0.0, kick_contact_t - kick_t)
        var b := ball_pos + ball_vel * t_left
        b.y = maxf(_ball_r, b.y)
        var centre := b - _n * (_ball_r + _foot_r)
        var bf := Vector2.from_angle(_n_yaw() + _yaw_off)
        var boff := bf * _k_fwd + _left(bf) * _k_side
        var origin := centre - Vector3(boff.x, _strike_up, boff.y)
        origin.y = maxf(0.0, origin.y)
        # A boot cannot go further than the leg reaches from the hip.
        var hip := pos + _left(fwd) * hip_half_width * side(kick_foot)
        var off := Vector2(origin.x, origin.z) - hip
        var cap := leg_length * 1.05
        if off.length() > cap:
                var c := hip + off.normalized() * cap
                origin.x = c.x
                origin.z = c.y
        _hit = origin
        # Wind-up length follows the speed wanted: over the swing the boot gains _v at the ball.
        _L = clampf(_v * _ts * 0.5, 0.0, maxf(_wind_dist, 0.05)) if _wind_dist > 0.01 else _hit.distance_to(_from)
        _wind = _hit - _n * _L + Vector3(0.0, 0.10 if _wind_dist > 0.01 else 0.0, 0.0)
        if _wind_dist <= 0.01:
                _wind = _from
        _v = _L * 2.0 / _ts if _ts > 0.0 else _v
        _v = minf(_v, max_foot_speed)

func _n_yaw() -> float:
        return atan2(_n.z, _n.x)

func _kick_pos(t: float) -> Vector3:
        if t < _tw:
                var e := smoothstep(0.0, 1.0, t / maxf(0.001, _tw))
                return _from.lerp(_wind, e)
        if t < _tw + _ts:
                var s := (t - _tw) / _ts
                return _wind.lerp(_hit, s * s)
        var tt := t - _tw - _ts
        var run := minf(tt, _tf)
        return _hit + _n * (_v * run - 0.5 * (_v / _tf) * run * run)

func _advance_kick(dt: float) -> void:
        kick_t += dt
        if kick_t < _tw + _ts:
                _aim_kick()
        var p := _kick_pos(kick_t)
        foot_xz[kick_foot] = Vector2(p.x, p.z)
        foot_h[kick_foot] = maxf(0.0, p.y)
        foot_yaw[kick_foot] = _n_yaw() + _yaw_off
        if not kick_done and kick_t >= kick_contact_t:
                kick_done = true
        if kick_t >= _tw + _ts + _tf:
                var i := kick_foot
                kick_foot = -1
                _set_surface(i, 0)
                swinging[i] = 1
                swing_t[i] = 0.0
                swing_T[i] = 0.22
                start_xz[i] = foot_xz[i]
                start_yaw[i] = foot_yaw[i]
                lift[i] = maxf(foot_h[i], 0.08)
                _retarget(i, 1.0)

# Velocity of the striking boot at the moment of contact.
func kick_velocity() -> Vector3:
        return _n * _v

func kick_active() -> bool:
        return kick_foot >= 0

func cancel_kick() -> void:
        if kick_foot >= 0:
                var i := kick_foot
                kick_foot = -1
                _set_surface(i, 0)
                swinging[i] = 1
                swing_t[i] = 0.0
                swing_T[i] = 0.2
                start_xz[i] = foot_xz[i]
                start_yaw[i] = foot_yaw[i]
                lift[i] = maxf(foot_h[i], 0.05)
                _retarget(i, 1.0)

# Contact spheres of a foot: two per boot, ankle and striking toe/instep. Index k: 0 ankle, 1 strike.
func sphere_centre(i: int, k: int) -> Vector3:
        var yaw := foot_yaw[i]
        var f := Vector2.from_angle(yaw)
        var o := _foot3(i)
        if k == 0:
                return Vector3(o.x, o.y + 0.07, o.z)
        var fo := _strike_fwd
        var so := 0.0
        if i == kick_foot:
                fo = _k_fwd
                so = _k_side
        var l := _left(f)
        return Vector3(o.x + f.x * fo + l.x * so, o.y + _strike_up, o.z + f.y * fo + l.y * so)

func sphere_radius(k: int) -> float:
        return 0.07 if k == 0 else _foot_r
