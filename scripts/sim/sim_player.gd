# State of one player in the simulation. No rendering here.
extends RefCounted

var id := 0
var team := 0
var slot := ""
var number := 0             # shirt number; changes when a substitute comes on
var sub_serial := 0         # how many times this slot has changed player (view re-rolls the look)
var role := ""
var is_gk := false
var yellow_cards := 0
var red_card := false
var dismissed := false
var injured := false
var injury_timer := 0.0
var r: Dictionary          # effective role/technical/physical attributes used by simulation
var base_r: Dictionary = {} # immutable match baseline; r is refreshed from this each step
var mental: Dictionary = {} # football cognition: vision, decisions, anticipation, etc.
var technical: Dictionary = {}
var physical: Dictionary = {}
var individual: Dictionary = {}
var age := 25
var potential := 75.0       # 0..100 development ceiling
var form := 0.5             # 0..1 rolling form
var confidence := 0.65      # 0..1 confidence state
var morale := 0.65          # 0..1 long-term morale
var condition := 1.0        # 0..1 match fitness
var development_xp := 0.0
var shape: Dictionary      # formation slot

var pos := Vector2.ZERO    # (x, z) in rig space, metres
var vel := Vector2.ZERO
var face := Vector2(1, 0)
var target := Vector2.ZERO
var sprint := false
var pace := 1.0            # urgency multiplier on the jogging speeds
var drive := Vector2.ZERO  # user stick (length 0..1), consumed by the mover each step
var hurry := 0.0           # minimum speed (m/s) while away from the target

# Current one-shot action (kick, tackle, dive...). Empty = locomotion.
var action := ""
var act_t := 0.0
var act_rate := 1.0
var act_len := 0.0
var act_contact := 0.0
var act_fired := false
var act: Dictionary = {}
var act_serial := 0

var personality := ""       # data-driven decision style (match.json -> personalities)
var arrived_kind := ""      # what delivered the ball ("pass", "cross"...), for first-time decisions
var arrived_pace := 0.0     # flat speed (m/s) it arrived at
var arrived_t := 9.0        # seconds since the ball arrived from someone else (first-time window)
var run_dist := 0.0         # metres covered, drives fatigue
var fatigue := 0.0          # 0..tuning.fatigue_max, trims top speed late in the match
var tackle_cd := 0.0
var touch_cd := 0.0
var protect := 0.0
var run_t := 0.0
var run_kind := "behind"
var overlap := false
var lean := -0.5            # how finely a runner times the offside line
var tried_flight := -1
var recv_flight := -1       # last ball flight this player already reacted to (see Decisions._anticipate)
var celebrate := false
var celebrate_style := 0
var celebrate_phase := 0.0
var despair := 0.0               # hands on head after a miss

# Phase 5 reaction model. While sim.clock < react_freeze the shape layer keeps the
# player's last target (he has not reacted yet); react_blind marks an event he never
# saw coming, which also excludes him from loose-ball chaser selection until it lifts.
var react_freeze := 0.0
var react_blind := false
# A ball striking head/face height: the flinch timer drives the view pose (turn away,
# arms up); the serial tells it a new hit landed.
var flinch := 0.0
var flinch_serial := 0

# Dribbling: a pass waiting for the body to come round, and the current ball touch.
var pending: Dictionary = {}
var touch_prep := 0.0       # time until the boot reaches the ball
var touch_since := 1.0      # time since the last touch
var touch_foot := -1.0      # +1 left, -1 right
var skill_cd := 0.0

# Body contact: nearest opponent within arm's reach, the last bump (change of
# velocity) for the renderer, shoulder duels and shielding.
var contact_id := -1
var contact_d := 1.0
var jolt := Vector2.ZERO
var jolt_serial := 0
var bump_cd := 0.0
var duel_id := -1
var duel_t := 0.0
var duel_cd := 0.0
var shield := false
var jockey := false         # holding a stride off the carrier, showing him one way, waiting for the touch to get away

# Hands target for the renderer (keepers).
var ik_weight := 0.0
var ik_point := Vector3.ZERO

func busy() -> bool:
        return action != "" or dismissed

# On the ground, or on the way back up.
func down() -> bool:
        return action.begins_with("fall") or action.begins_with("getup")
