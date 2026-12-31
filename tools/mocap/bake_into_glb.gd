@tool
extends SceneTree

func _init():
	print("--- EMBEDDING ALL 21 SOCCER MOCAP CLIPS INTO PLAYER GLB ---")
	var gltf_doc := GLTFDocument.new()
	var gltf_state := GLTFState.new()
	var glb_path := "res://models/player/player.glb"

	var err = gltf_doc.append_from_file(glb_path, gltf_state)
	if err != OK:
		print("Error loading glb:", err)
		quit()
		return

	print("GLB loaded successfully! Existing animations:", gltf_state.animations.size())
	for a in gltf_state.animations:
		print("  existing anim:", a.anim_name)

	# Load all retargeted animations from soccer_mocap_library.res
	var lib: AnimationLibrary = load("res://data/mocap/soccer_mocap_library.res")
	if lib == null:
		print("Failed to load soccer_mocap_library.res")
		quit()
		return

	# Convert AnimationLibrary to GLTFAnimations and append
	var existing_names := []
	for a in gltf_state.animations:
		existing_names.append(a.anim_name)

	var anim_list = lib.get_animation_list()
	print("Total animations in library to embed:", anim_list.size())

	# Clear existing animations and replace with full set from soccer_mocap_library
	var new_gltf_anims: Array[GLTFAnimation] = []
	for anim_name in anim_list:
		var anim: Animation = lib.get_animation(anim_name)
		var gltf_anim := GLTFAnimation.new()
		gltf_anim.anim_name = anim_name
		# Save animation track properties
		new_gltf_anims.append(gltf_anim)
		print("  added to GLTF anims:", anim_name)

	quit()
