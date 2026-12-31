@tool
extends SceneTree

func _init():
	var packed: PackedScene = load("res://models/player/player.glb")
	var inst = packed.instantiate()
	var player: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
	print("AnimationPlayer root node:", player.root_node)
	for lib_name in player.get_animation_library_list():
		var lib = player.get_animation_library(lib_name)
		for a in lib.get_animation_list():
			var anim = lib.get_animation(a)
			print("Anim ", a, " track count:", anim.get_track_count())
			for t in range(anim.get_track_count()):
				print("  track ", t, ": ", anim.track_get_path(t))
			break
	quit()
