@tool
extends SceneTree

func _init():
	var packed: PackedScene = load("res://models/player/player.glb")
	var inst = packed.instantiate()
	var player: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
	print("Library list on player.glb:", player.get_animation_library_list())
	for lib_name in player.get_animation_library_list():
		var lib = player.get_animation_library(lib_name)
		print("Library:", lib_name)
		for a in lib.get_animation_list():
			var anim = lib.get_animation(a)
			print("  anim:", a, " tracks:", anim.get_track_count())
	quit()
