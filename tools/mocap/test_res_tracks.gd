@tool
extends SceneTree

func _init():
	var lib: AnimationLibrary = load("res://data/mocap/soccer_mocap_library.res")
	if lib:
		print("Animations in soccer_mocap_library.res:")
		for a in lib.get_animation_list():
			var anim = lib.get_animation(a)
			print("  anim:", a, " tracks:", anim.get_track_count())
			if anim.get_track_count() > 0:
				print("    track 0 path:", anim.track_get_path(0))
	quit()
