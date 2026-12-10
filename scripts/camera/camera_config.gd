# Tuning for the broadcast camera. Every key can be overridden from the "camera"
# section of data/match.json, so balancing never needs a code change.
# Rig space: X = pitch length, Z = pitch width (camera on the -Z side), Y = up. Metres.
extends RefCounted

const DEFAULTS := {
	# Pitch (used for the attacking third, the box and the goal context).
	"pitch_half_length": 52.5,
	"pitch_half_width": 34.0,
	# The gantry: a fixed elevated sideline position. The lens does the rest.
	"height": 24.0,
	"distance_z": 72.0,
	"cam_x": 0.0,
	"min_vfov": 8.0,
	"max_vfov": 17.0,
	# Where the lens may point.
	"max_focus_x": 40.0,
	"max_focus_z": 18.0,
	"depth_follow": 0.65,
	"aim_z": 4.0,
	# Motion: critically damped springs, a dead zone and speed limits.
	"target_dead_zone": 2.0,
	"pan_smooth_time": 0.5,
	"zoom_out_smooth_time": 0.35,
	"zoom_in_smooth_time": 1.2,
	"max_pan_speed": 40.0,
	"max_tilt_speed": 22.0,
	"max_zoom_speed": 6.0,
	"zoom_step": 0.45,
	# Framing.
	"safe_frame": 0.8,
	"soft_margin": 0.6,
	"ball_hard_limit": 0.85,
	# Attack awareness.
	"direction_blend_time": 1.4,
	"possession_confirm": 0.5,
	"counter_window": 7.0,
	"predict_seconds": 0.9,
	"attack_radius": 28.0,
	"attack_pull": 0.25,
	"goal_context": 0.12,
	"max_total_lead": 13.0,
	"look_midfield": 4.5,
	"look_forward_pass": 8.0,
	"look_counter": 10.0,
	"look_final_third": 5.0,
	"look_box": 3.0,
	"look_keeper": 8.0,
	"look_loose": 2.0,
}

static func build(overrides: Dictionary) -> Dictionary:
	var out: Dictionary = DEFAULTS.duplicate()
	for key in overrides:
		out[key] = overrides[key]
	return out
