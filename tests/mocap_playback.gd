extends SceneTree
## Headless test for the CMU-baked animations on the P90 character GLB.
##
## models/P90_Character_Runtime/P90_Character_CMU.glb is baked by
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

const GLB := "res://models/P90_Character_Runtime/P90_Character_CMU.glb"
const REPORT := "res://data/mocap_ref/retarget_report.json"
const FPS := 30.0
const CLIPS := ["cm_walk", "cm_jog", "cm_run", "cm_kick"]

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
        print("== P90 CMU mocap playback ==")
        var packed: PackedScene = load(GLB)
        check(packed != null, "P90_Character_CMU.glb loads")
        if packed == null:
                _finish()
                return
        var inst := packed.instantiate()
        check(inst != null, "scene instantiates")

        var player: AnimationPlayer = inst.find_child("AnimationPlayer", true, false)
        check(player != null, "AnimationPlayer found")
        var skel: Skeleton3D = inst.find_child("Skeleton3D", true, false)
        check(skel != null, "Skeleton3D found")
        if player == null or skel == null:
                _finish()
                return
        check(skel.get_bone_count() >= 50,
                "full Bip01 rig (>= 50 bones, got %d)" % skel.get_bone_count())

        # collect animation names across all libraries
        var names := {}
        for lib_name in player.get_animation_library_list():
                var lib := player.get_animation_library(lib_name)
                for anim_name in lib.get_animation_list():
                        names[anim_name] = lib.get_animation(anim_name)
        for c in CLIPS:
                check(names.has(c), "clip %s present" % c)
        if fails > 0:
                _finish()
                return

        # lengths vs the bake report: Godot reports the last keyframe time,
        # i.e. (frames - 1) / FPS
        var report_text := FileAccess.get_file_as_string(REPORT)
        check(not report_text.is_empty(), "retarget_report.json reads")
        var report: Dictionary = JSON.parse_string(report_text)
        check(report is Dictionary and report.has("clips"), "report parses")
        if report is Dictionary and report.has("clips"):
                for c in CLIPS:
                        var clip: Animation = names[c]
                        var expected: float = (float(report["clips"][c]["frames"]) - 1.0) / FPS
                        var got: float = clip.length
                        check(absf(got - expected) < 0.02,
                                "%s length %.3f s == reported frames (%.3f s)" % [c, got, expected])
                        # tracks: 22 rotation joints + pelvis translation, imported as
                        # position/rotation tracks per bone
                        var tracks: int = clip.get_track_count()
                        check(tracks >= 20, "%s has >= 20 tracks (got %d)" % [c, tracks])

        # playback advance check: the skeleton's pose must move while playing
        root.add_child(inst)
        player.play("cm_walk")
        var pelvis_bone := skel.find_bone("Bip01 Pelvis")
        var t0: Transform3D = skel.get_bone_global_pose(pelvis_bone)
        var frames := 12
        while frames > 0:
                await process_frame
                frames -= 1
        var t1: Transform3D = skel.get_bone_global_pose(pelvis_bone)
        var moved: float = t0.origin.distance_to(t1.origin)
        check(moved > 0.001, "pose advances during playback (moved %.4f m)" % moved)

        inst.queue_free()
        await process_frame
        _finish()


func _finish() -> void:
        if fails == 0:
                print("MOCAP-PLAYBACK-PASS")
                quit(0)
        else:
                print("MOCAP-PLAYBACK-FAIL (%d)" % fails)
                quit(1)
