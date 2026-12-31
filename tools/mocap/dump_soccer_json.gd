@tool
extends SceneTree

func _init():
	print("--- DUMPING SOCCER CLIPS TO JSON FOR GLB RETARGETING ---")
	var lib: AnimationLibrary = load("res://data/mocap/soccer_mocap_library.res")
	if lib == null:
		push_error("Failed to load soccer_mocap_library.res")
		quit()
		return

	var clips_data := {}
	var anim_names = lib.get_animation_list()
	for name in anim_names:
		var anim: Animation = lib.get_animation(name)
		var track_0_keys = anim.track_get_key_count(0)
		var times := []
		for k in range(track_0_keys):
			times.append(anim.track_get_key_time(0, k))

		var bones := {}
		var pelvis_offset := []

		for t in range(anim.get_track_count()):
			var path_str = str(anim.track_get_path(t))
			var parts = path_str.split(":")
			if parts.size() == 2:
				var bone_name = parts[1]
				var type = anim.track_get_type(t)
				var num_keys = anim.track_get_key_count(t)
				if type == Animation.TYPE_ROTATION_3D:
					var key_vals := []
					for k in range(num_keys):
						var q: Quaternion = anim.track_get_key_value(t, k)
						key_vals.append([q.x, q.y, q.z, q.w])
					bones[bone_name] = key_vals
				elif type == Animation.TYPE_POSITION_3D and bone_name == "Bip01 Pelvis":
					for k in range(num_keys):
						var v: Vector3 = anim.track_get_key_value(t, k)
						pelvis_offset.append([v.x, v.y - 0.933657, v.z])

		if pelvis_offset.size() == 0:
			for k in range(track_0_keys):
				pelvis_offset.append([0.0, 0.0, 0.0])

		clips_data[name] = {
			"times": times,
			"bones": bones,
			"pelvis_offset": pelvis_offset,
			"pelvis_rest_height": 0.933657
		}

	var out_dict := {"clips": clips_data}
	var json_str = JSON.stringify(out_dict, "  ")
	var file = FileAccess.open("res://data/mocap/soccer_clips.json", FileAccess.WRITE)
	if file:
		file.store_string(json_str)
		file.close()
		print("SUCCESS: Exported %d clips to res://data/mocap/soccer_clips.json" % anim_names.size())
	else:
		print("Failed to open file for writing")

	quit()
