@tool
extends SceneTree

const BONE_MAP := {
	"mixamorig_Hips": "Bip01 Pelvis",
	"mixamorig_Spine": "Bip01 Spine",
	"mixamorig_Spine1": "Bip01 Spine1",
	"mixamorig_Spine2": "Bip01 Spine2",
	"mixamorig_Neck": "Bip01 Neck",
	"mixamorig_Head": "Bip01 Head",
	"mixamorig_LeftShoulder": "Bip01 L Clavicle",
	"mixamorig_RightShoulder": "Bip01 R Clavicle",
	"mixamorig_LeftArm": "Bip01 L UpperArm",
	"mixamorig_RightArm": "Bip01 R UpperArm",
	"mixamorig_LeftForeArm": "Bip01 L Forearm",
	"mixamorig_RightForeArm": "Bip01 R Forearm",
	"mixamorig_LeftHand": "Bip01 L Hand",
	"mixamorig_RightHand": "Bip01 R Hand",
	"mixamorig_LeftUpLeg": "Bip01 L Thigh",
	"mixamorig_RightUpLeg": "Bip01 R Thigh",
	"mixamorig_LeftLeg": "Bip01 L Calf",
	"mixamorig_RightLeg": "Bip01 R Calf",
	"mixamorig_LeftFoot": "Bip01 L Foot",
	"mixamorig_RightFoot": "Bip01 R Foot",
	"mixamorig_LeftToeBase": "Bip01 L Toe0",
	"mixamorig_RightToeBase": "Bip01 R Toe0",
}

const CLIPS_MANIFEST := {
	"01_Dribble_01_iclone.fbx": ["soc_dribble_01", "cm_walk"],
	"02_Dribble_02_iclone.fbx": ["soc_dribble_02", "cm_jog"],
	"03_Dribble_03_iclone.fbx": ["soc_dribble_03", "cm_run"],
	"04_Juggling_01_iclone.fbx": ["soc_juggling_01"],
	"05_Juggling_02_iclone.fbx": ["soc_juggling_02"],
	"06_Juggling_03_iclone.fbx": ["soc_juggling_03"],
	"07_Throw_In_iclone.fbx": ["soc_throw_in"],
	"08_Side_Foot_Kick_iclone.fbx": ["soc_side_foot_kick"],
	"09_Power_Kick_iclone.fbx": ["soc_power_kick", "cm_kick"],
	"10_Penalty_Kick_01_iclone.fbx": ["soc_penalty_kick_01"],
	"11_Penalty_Kick_02_iclone.fbx": ["soc_penalty_kick_02"],
	"12_Goal_Celebration_01_iclone.fbx": ["soc_celebration_01"],
	"13_Goal_Celebration_02_iclone.fbx": ["soc_celebration_02"],
	"14_Goal_Celebration_03_iclone.fbx": ["soc_celebration_03"],
	"15_Goalkeeper_Save_01_iclone.fbx": ["soc_gk_save_01"],
	"16_Goalkeeper_Save_02_iclone.fbx": ["soc_gk_save_02"],
	"17_Goalkeeper_Save_03_iclone.fbx": ["soc_gk_save_03"],
	"18_Defending_01_iclone.fbx": ["soc_defending_01"],
	"19_Defending_02_iclone.fbx": ["soc_defending_02"],
	"20_Yellow_Card_iclone.fbx": ["soc_yellow_card"],
	"21_Yellow_And_Red_Card_iclone.fbx": ["soc_red_card"],
}

func _init():
	print("=== BAKING MOCAP PACK 05 SOCCER ANIMATION LIBRARY ===")
	var player_scene: PackedScene = load("res://models/player/player.glb")
	if player_scene == null:
		push_error("Failed to load player.glb")
		quit()
		return

	var player_inst = player_scene.instantiate()
	var skel_dst: Skeleton3D = player_inst.find_child("Skeleton3D", true, false)
	var lib := AnimationLibrary.new()
	var folder = "res://assets/mocap/Mocap_Pack_05_Soccer/mocap/iClone/"
	var baked_count = 0

	for fbx_name in CLIPS_MANIFEST:
		var aliases: Array = CLIPS_MANIFEST[fbx_name]
		var fbx_path = folder + fbx_name
		var fbx_scene: PackedScene = load(fbx_path)
		if fbx_scene == null:
			push_error("Failed to load " + fbx_path)
			continue

		var fbx_inst = fbx_scene.instantiate()
		var skel_src: Skeleton3D = fbx_inst.find_child("Skeleton3D", true, false)
		var ap_src: AnimationPlayer = fbx_inst.find_child("AnimationPlayer", true, false)
		if skel_src == null or ap_src == null:
			push_error("FBX missing skeleton or AnimationPlayer: " + fbx_name)
			continue

		var orig_anim: Animation = ap_src.get_animation("clip")
		if orig_anim == null:
			push_error("FBX missing animation clip: " + fbx_name)
			continue

		var anim_len = orig_anim.length
		var fps = 30.0
		var num_frames = int(ceil(anim_len * fps)) + 1

		var new_anim := Animation.new()
		new_anim.length = anim_len
		var is_looping = fbx_name.contains("Dribble")
		new_anim.loop_mode = Animation.LOOP_LINEAR if is_looping else Animation.LOOP_NONE

		# Find tracks in orig_anim for mapped bones
		var src_rot_tracks := {}
		for t in range(orig_anim.get_track_count()):
			if orig_anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				var path_str = str(orig_anim.track_get_path(t))
				var parts = path_str.split(":")
				if parts.size() == 2:
					src_rot_tracks[parts[1]] = t

		# Create tracks on new_anim for mapped bones
		var tracks_dst := {}
		var skel_path := "Skeleton3D:"
		for src_name in BONE_MAP:
			var dst_name = BONE_MAP[src_name]
			var b_dst = skel_dst.find_bone(dst_name)
			if b_dst >= 0:
				var t_rot = new_anim.add_track(Animation.TYPE_ROTATION_3D)
				new_anim.track_set_path(t_rot, NodePath(skel_path + dst_name))
				tracks_dst[dst_name + "_rot"] = t_rot

				if dst_name == "Bip01 Pelvis":
					var t_pos = new_anim.add_track(Animation.TYPE_POSITION_3D)
					new_anim.track_set_path(t_pos, NodePath(skel_path + dst_name))
					tracks_dst[dst_name + "_pos"] = t_pos

		# Sample and retarget keyframes
		for f in range(num_frames):
			var time = clampf(f / fps, 0.001, anim_len)

			for src_name in BONE_MAP:
				var dst_name = BONE_MAP[src_name]
				var b_src = skel_src.find_bone(src_name)
				var b_dst = skel_dst.find_bone(dst_name)
				if b_src < 0 or b_dst < 0 or not src_rot_tracks.has(src_name):
					continue

				var q_rest_src = skel_src.get_bone_rest(b_src).basis.get_rotation_quaternion()
				var q_rest_dst = skel_dst.get_bone_rest(b_dst).basis.get_rotation_quaternion()
				var q_anim_src: Quaternion = orig_anim.rotation_track_interpolate(src_rot_tracks[src_name], time)

				var q_delta = q_rest_src.inverse() * q_anim_src
				var target_q = q_rest_dst * q_delta

				new_anim.track_insert_key(tracks_dst[dst_name + "_rot"], time, target_q)

				if dst_name == "Bip01 Pelvis":
					var target_l_pos = skel_dst.get_bone_rest(b_dst).origin
					new_anim.track_insert_key(tracks_dst[dst_name + "_pos"], time, target_l_pos)

		# Add animation and aliases to library
		for anim_alias in aliases:
			lib.add_animation(anim_alias, new_anim)
			print("Added clip: %s (len: %.2f s)" % [anim_alias, anim_len])
			baked_count += 1
		fbx_inst.queue_free()

	player_inst.queue_free()
	var out_dir = "res://data/mocap/"
	DirAccess.make_dir_absolute(out_dir)
	var out_path = out_dir + "soccer_mocap_library.res"
	var err = ResourceSaver.save(lib, out_path)
	if err == OK:
		print("SUCCESS: Saved %d soccer mocap animations to %s" % [baked_count, out_path])
	else:
		push_error("Failed to save animation library, err: %d" % err)

	quit()
