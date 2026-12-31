@tool
extends SceneTree
## Mocap_Pack_05_Soccer (iClone/Mixamo-skeleton FBX, T-pose, +Y up, +Z forward, +X left) -> data/mocap/soccer_pack_clips.json
##
## For every mapped bone the rotation of the bone in skeleton space is sampled at 30 fps and stored as its change
## from that bone's own rest orientation (delta = G_anim * G_rest^-1). That is independent of how either skeleton
## orients its bone axes; tools/mocap/retarget_soccer_pack.py lays it on the player rig's rest pose.
## Run:  godot --headless --path . --script res://tools/mocap/dump_soccer_pack.gd

const DIR := "res://assets/mocap/Mocap_Pack_05_Soccer/mocap/iClone/"
const OUT := "res://data/mocap/soccer_pack_clips.json"
const FPS := 30.0

const CLIPS := {
	"01_Dribble_01": "soc_dribble_walk", "02_Dribble_02": "soc_dribble_jog", "03_Dribble_03": "soc_dribble_run",
	"04_Juggling_01": "soc_juggling_01", "05_Juggling_02": "soc_juggling_02", "06_Juggling_03": "soc_juggling_03",
	"07_Throw_In": "soc_throw_in", "08_Side_Foot_Kick": "soc_pass", "09_Power_Kick": "soc_power_kick",
	"10_Penalty_Kick_01": "soc_penalty_01", "11_Penalty_Kick_02": "soc_penalty_02",
	"12_Goal_Celebration_01": "soc_celebrate_01", "13_Goal_Celebration_02": "soc_celebrate_02", "14_Goal_Celebration_03": "soc_celebrate_03",
	"15_Goalkeeper_Save_01": "soc_gk_save_01", "16_Goalkeeper_Save_02": "soc_gk_save_02", "17_Goalkeeper_Save_03": "soc_gk_save_03",
	"18_Defending_01": "soc_defend_01", "19_Defending_02": "soc_defend_02",
	"20_Yellow_Card": "soc_yellow_card", "21_Yellow_And_Red_Card": "soc_red_card",
}

func _target(src: String) -> String:
	var m := {"Hips": "Pelvis", "Spine": "Spine", "Spine1": "Spine1", "Spine2": "Spine2", "Neck": "Neck", "Head": "Head"}
	var n := src.trim_prefix("mixamorig_")
	if m.has(n):
		return "Bip01 " + m[n]
	for side in [["Left", "L"], ["Right", "R"]]:
		var p: String = side[0]
		var s: String = side[1]
		if not n.begins_with(p):
			continue
		var r := n.trim_prefix(p)
		var direct := {"Shoulder": "Clavicle", "Arm": "UpperArm", "ForeArm": "Forearm", "Hand": "Hand",
			"UpLeg": "Thigh", "Leg": "Calf", "Foot": "Foot", "ToeBase": "Toe0"}
		if direct.has(r):
			return "Bip01 %s %s" % [s, direct[r]]
		var fingers := {"Thumb": "0", "Index": "1", "Middle": "2", "Ring": "3", "Pinky": "4"}
		for f in fingers:
			if r.begins_with("Hand" + f):
				var j := int(r.right(1))
				if j < 1 or j > 3:
					return ""
				return "Bip01 %s Finger%s%s" % [s, fingers[f], "" if j == 1 else str(j - 1)]
	return ""

func _init() -> void:
	var out := {"source": "Mocap_Pack_05_Soccer iClone FBX", "clips": {}}
	for stem in CLIPS:
		var path: String = DIR + stem + "_iclone.fbx"
		var inst: Node = (load(path) as PackedScene).instantiate()
		var sk: Skeleton3D = inst.find_child("Skeleton3D", true, false)
		var anim: Animation = (inst.find_child("AnimationPlayer", true, false) as AnimationPlayer).get_animation("clip")
		var n := sk.get_bone_count()
		var rot_track := {}
		var pos_track := {}
		for t in anim.get_track_count():
			var parts := str(anim.track_get_path(t)).split(":")
			if parts.size() != 2:
				continue
			var b := sk.find_bone(parts[1])
			if b < 0:
				continue
			if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				rot_track[b] = t
			elif anim.track_get_type(t) == Animation.TYPE_POSITION_3D:
				pos_track[b] = t
		var rest_g: Array[Basis] = []
		for b in n:
			rest_g.append(sk.get_bone_global_rest(b).basis.orthonormalized())
		var frames := int(floor(anim.length * FPS)) + 1
		var times := []
		var bones := {}
		var tgt := {}
		for b in n:
			var nm := _target(sk.get_bone_name(b))
			if nm != "":
				tgt[b] = nm
				bones[nm] = []
		var pelvis_off := []
		var hips := sk.find_bone("mixamorig_Hips")
		var hips_rest := sk.get_bone_global_rest(hips).origin
		for f in frames:
			var tm := minf(f / FPS, anim.length)
			times.append(tm)
			var g: Array[Transform3D] = []
			g.resize(n)
			for b in n:
				var loc := sk.get_bone_rest(b)
				if rot_track.has(b):
					loc.basis = Basis(anim.rotation_track_interpolate(rot_track[b], tm))
				if pos_track.has(b):
					loc.origin = anim.position_track_interpolate(pos_track[b], tm)
				var par := sk.get_bone_parent(b)
				g[b] = (g[par] * loc) if par >= 0 else loc
				if tgt.has(b):
					var d: Quaternion = (g[b].basis.orthonormalized() * rest_g[b].inverse()).get_rotation_quaternion()
					bones[tgt[b]].append([d.x, d.y, d.z, d.w])
			var o: Vector3 = g[hips].origin - hips_rest
			pelvis_off.append([o.x, o.y, o.z])
		out.clips[CLIPS[stem]] = {"times": times, "pelvis_name": "Bip01 Pelvis", "pelvis_rest_height": hips_rest.y,
				"pelvis_offset": pelvis_off, "bones": bones}
		print("%s -> %s  %.2fs  %d frames  bones %d" % [stem, CLIPS[stem], anim.length, frames, bones.size()])
		inst.free()
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	quit()
