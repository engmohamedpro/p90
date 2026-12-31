extends SceneTree
## Headless test for the CMU-baked animations on the P90 character GLB.
##
## models/player/player.glb is baked by
## tools/mocap/cmu_retarget.py from real CMU mocap (walk/jog/run/kick,
## in-place, 30 Hz). This test pins:
##   - the four clip names exist on the imported AnimationPlayer,
##   - each clip length matches the frames recorded in the bake report,
##   - each clip has real skeleton tracks (rotations + pelvis translation),
##   - playback actually advances the pose (skeleton transform changes),
##   - the skeleton is the full Bip01 rig (>= 50 skin bones).
##
## Run from the project root:
##   godot --headless --path . --script res://tests/mocap_playback.gd
## Exit code 0 on pass. Last line: MOCAP-PLAYBACK-PASS / -FAIL.

const GLB := "res://models/player/player.glb"
const META := "res://data/mocap/clip_meta.json"
const FPS := 30.0

var fails := 0
var _started := false


func check(ok: bool, what: String) -> void:
	if not ok:
		print("  FAIL: %s" % what)
		fails += 1


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	print("== P90 captured clips on the player model ==")
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(META))
	var inst: Node = (load(GLB) as PackedScene).instantiate()
	var player: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
	var skel: Skeleton3D = inst.find_child("Skeleton3D", true, false)
	check(player != null and skel != null, "AnimationPlayer and Skeleton3D found")
	if player == null or skel == null:
		_finish()
		return
	root.add_child(inst)
	check(skel.get_bone_count() >= 53, "full Bip01 rig (got %d bones)" % skel.get_bone_count())
	var pelvis := skel.find_bone("Bip01 Pelvis")
	var rest_h := skel.get_bone_global_rest(pelvis).origin.y
	for name in meta:
		check(player.has_animation(name), "clip %s exists" % name)
		if not player.has_animation(name):
			continue
		var a: Animation = player.get_animation(name)
		var m: Dictionary = meta[name]
		check(absf(a.length - float(m.length)) < 0.1, "%s length %.2f s matches metadata %.2f s" % [name, a.length, float(m.length)])
		check(a.get_track_count() >= 14, "%s has body tracks (%d)" % [name, a.get_track_count()])
		check(float(m.contact) <= a.length, "%s contact inside the clip" % name)
		# The pose must stay sane over the whole clip: pelvis above the ground, nothing exploding.
		var lo := 99.0
		var hi := -99.0
		var t := 0.0
		player.play(name)
		player.pause()
		while t <= a.length:
			player.seek(t, true)
			skel.force_update_all_bone_transforms()
			var y := skel.get_bone_global_pose(pelvis).origin.y
			lo = minf(lo, y)
			hi = maxf(hi, y)
			t += 1.0 / 10.0
		check(lo > 0.25 and hi < rest_h + 0.5, "%s pelvis height stays plausible (%.2f..%.2f m)" % [name, lo, hi])
	# A real pose change: the run clip is not the rest pose.
	player.play("cm_run")
	player.seek(0.2, true)
	skel.force_update_all_bone_transforms()
	var q := skel.get_bone_pose_rotation(skel.find_bone("Bip01 L Thigh"))
	check(q.angle_to(skel.get_bone_rest(skel.find_bone("Bip01 L Thigh")).basis.get_rotation_quaternion()) > 0.1, "playback moves the skeleton")
	_finish()


func _finish() -> void:
	if fails == 0:
		print("MOCAP-PLAYBACK-PASS")
		quit(0)
	else:
		print("MOCAP-PLAYBACK-FAIL (%d)" % fails)
		quit(1)
