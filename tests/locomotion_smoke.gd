extends SceneTree
## Procedural locomotion smoke test - PRODUCTION tuning.
## Run: godot --headless --path . --script res://tests/locomotion_smoke.gd
## Checks vertical pelvis excursion for walk, jog and sprint at the simulation's 30 Hz.
##
## The test runs the SAME numbers the match runs: tuning comes from
## data/match.json > procedural_locomotion and the leg proportions from the
## 1.82 m reference stature, exactly like scripts/sim/foot_physics.gd
## (FootPhysics.setup -> apply_tuning + _size). Until the Phase 2 gait pass
## this harness drove the core's class defaults with two hand-set overrides
## (bob_max 0.10, stretch_limit 0.98) that production never used, so it failed
## on a body the game never runs (Phase 0 bug 1's first half).

const LocomotionCore := preload("res://scripts/locomotion_core.gd")
const REFERENCE_HEIGHT := 1.82        # data/match.json anthropometry.reference_height_m
const LEG_PER_STATURE := 0.44         # scripts/sim/foot_physics.gd _size()
const SKIP_KEYS := ["enabled", "passive_contacts", "restitution", "friction", "strike_friction", "leg_length", "ankle_height", "hip_half_width"]

var _fails: Array[String] = []
var _tuning: Dictionary = {}

func _initialize() -> void:
        _load_tuning()
        _run()

func _load_tuning() -> void:
        var f := FileAccess.open("res://data/match.json", FileAccess.READ)
        if f == null:
                _fails.append("cannot open res://data/match.json")
                return
        var parsed: Variant = JSON.parse_string(f.get_as_text())
        if parsed is Dictionary and (parsed as Dictionary).has("procedural_locomotion"):
                _tuning = (parsed as Dictionary)["procedural_locomotion"]

## Same construction order as scripts/sim/foot_physics.gd: data tuning first,
## then leg proportions from the reference stature.
func _make_core():
        var core := LocomotionCore.new()
        for key in _tuning:
                if key in SKIP_KEYS:
                        continue
                if key in core:
                        core.set(key, _tuning[key])
        core.leg_length = REFERENCE_HEIGHT * LEG_PER_STATURE
        core.ankle_height = REFERENCE_HEIGHT * 0.047
        core.hip_half_width = REFERENCE_HEIGHT * 0.048
        core.stance_half_width = core.hip_half_width * 1.1
        return core

func _check(ok: bool, what: String) -> void:
        print(("  ok   " if ok else "  FAIL ") + what)
        if not ok:
                _fails.append(what)

func _run() -> void:
        var dt := 1.0 / 30.0
        if not _tuning.is_empty():
                print("== P90 locomotion smoke (production tuning: %d keys from match.json, reference %.2f m) ==" % [_tuning.size(), REFERENCE_HEIGHT])
        for speed in [1.5, 3.5, 7.0]:
                var core = _make_core()
                core.debug_metrics_enabled = true
                core.reset(Vector2.ZERO, Vector2.RIGHT)
                var min_height := INF
                for tick in 900:
                        var position := Vector2(speed * float(tick) * dt, 0.0)
                        core.step(dt, position, Vector2(speed, 0.0), Vector2.RIGHT)
                        if tick >= 90:
                                min_height = minf(min_height, core.pelvis_h)
                var sprint_crouch: float = float(core.crouch_fast) * smoothstep(0.3, 7.0, speed)
                var allowed_floor: float = float(core.stand_height()) - sprint_crouch - float(core.bob_max) - 0.015
                _check(is_finite(min_height), "speed %.1f m/s keeps a finite pelvis height" % speed)
                _check(min_height >= allowed_floor, "speed %.1f m/s pelvis drop stays within %.0f mm (min %.3f m, floor %.3f m)" % [speed, core.bob_max * 1000.0, min_height, allowed_floor])
                print("        [metrics] worst blocked planted reach %.3f L, pelvis bob-clamp peak %.3f m, blocked reach requests %d, blocked yaw requests %d" % [
                                core.debug_blocked_actual_reach_max, core.debug_pelvis_bob_clamp_max,
                                core.debug_blocked_reach_requests, core.debug_blocked_yaw_requests])
        if _fails.is_empty():
                print("LOCOMOTION-SMOKE-PASS")
                quit(0)
        else:
                print("LOCOMOTION-SMOKE-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
                quit(1)
