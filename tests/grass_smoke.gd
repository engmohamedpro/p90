extends SceneTree
## Grass system smoke test (logic, resources, scene loading, stadium integration).
## Run: godot --headless --path . --script res://tests/grass_smoke.gd
## Exit 0 on pass. Last line: GRASS-SMOKE-PASS / GRASS-SMOKE-FAIL.
##
## Headless uses the dummy renderer, so this does NOT compile shaders or draw anything. Shader
## compilation, images and timings come from the capture run of the preview scene on a real GPU:
##   godot --path . res://scenes/pitch/grass_preview.tscn -- --grass-capture

const BladeMesh := preload("res://scripts/grass/grass_blade_mesh.gd")
const GrassMultiMesh := preload("res://scripts/grass/grass_multimesh.gd")
const GrassQuality := preload("res://scripts/grass/grass_quality.gd")
const Stadium := preload("res://scripts/stadium.gd")
const CAMS := ["close_up", "player_height", "broadcast"]

var _started := false
var _fails: Array[String] = []

func _process(_delta: float) -> bool:
        if _started:
                return false
        _started = true
        _run()
        return false

func _check(ok: bool, what: String) -> void:
        print(("  ok   " if ok else "  FAIL ") + what)
        if not ok:
                _fails.append(what)

func _run() -> void:
        print("== resources")
        for path in ["res://shaders/grass/turf_high.gdshader", "res://shaders/grass/turf_medium.gdshader",
                        "res://shaders/grass/turf_low.gdshader", "res://shaders/grass/grass_blade.gdshader",
                        "res://materials/grass/turf_high.tres", "res://materials/grass/turf_medium.tres",
                        "res://materials/grass/turf_low.tres", "res://materials/grass/grass_blade.tres",
                        "res://scenes/pitch/pitch.tscn", "res://scenes/pitch/grass_preview.tscn"]:
                _check(load(path) != null, "loads " + path)

        print("== blade meshes")
        for spec in [[12, 3, 6], [9, 3, 5], [6, 2, -1], [5, 2, -1]]:
                var mesh := BladeMesh.build_tuft(spec[0], spec[1], spec[2])
                var arrays := mesh.surface_get_arrays(0)
                var tris := (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
                _check(tris == BladeMesh.triangle_count(spec[0], spec[1]), "tuft %d blades x %d segments has %d triangles" % [spec[0], spec[1], tris])
                var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
                var up := true
                for n in normals:
                        up = up and n.y >= -1e-4
                _check(up, "tuft normals face up")
                var aabb := mesh.get_aabb()
                _check(aabb.size.y > 0.015 and aabb.size.y < 0.06, "tuft height %.3f m is a match-day cut" % aabb.size.y)
        # LOD1 blades sit exactly on LOD0's first blades.
        var lod0 := BladeMesh.build_tuft(12, 3, 6).surface_get_arrays(0)
        var lod1 := BladeMesh.build_tuft(6, 2).surface_get_arrays(0)
        _check((lod0[Mesh.ARRAY_VERTEX] as PackedVector3Array)[0].is_equal_approx((lod1[Mesh.ARRAY_VERTEX] as PackedVector3Array)[0]), "LOD1 blade roots match LOD0")

        print("== multimesh")
        var tuft := BladeMesh.build_tuft(6, 2)
        var near := GrassMultiMesh.build(tuft, 2.5, 72.0)
        var far := GrassMultiMesh.build_prefix(tuft, 2.5, 72.0, 175)
        _check(near.instance_count == 450, "LOD0 chunk has 450 tufts (got %d)" % near.instance_count)
        _check(far.instance_count == 175, "LOD1 chunk has 175 tufts")
        var inside := true
        for i in near.instance_count:
                var o := near.get_instance_transform(i).origin
                inside = inside and o.x >= 0.0 and o.x < 2.5 and o.z >= 0.0 and o.z < 2.5
        _check(inside, "every tuft lies inside its chunk")
        _check(far.get_instance_transform(100).is_equal_approx(near.get_instance_transform(100)), "LOD1 is a prefix of LOD0")

        print("== preview scene")
        var preview: Node = (load("res://scenes/pitch/grass_preview.tscn") as PackedScene).instantiate()
        root.add_child(preview)
        for i in 3:
                await process_frame
        var pitch: Node3D = preview.get_node("Pitch")
        var grass: Node3D = pitch.grass
        for tier in ["high", "medium", "low"]:
                preview.set_tier(tier)
                var p := GrassQuality.preset(tier)
                _check(pitch.turf_tier == str(p.turf), "%s tier uses the %s turf shader" % [tier, p.turf])
                if not bool(p.blades):
                        _check(grass.chunk_count() == 0, "%s tier builds no blade chunks" % tier)
                        continue
                _check(grass.chunk_count() == int(p.grid) * int(p.grid), "%s tier builds %d chunk nodes" % [tier, int(p.grid) * int(p.grid)])
                for c in 3:
                        preview.set_camera(c)
                        grass.camera = preview.cameras[CAMS[c]]
                        grass.update_now(1080.0)
                        var s: Dictionary = grass.stats
                        print("    %s %-13s active=%s lod0=%d lod1=%d tufts=%d tris~%d near<%.1fm far<%.1fm" % [tier, CAMS[c], s.active, s.lod0, s.lod1, s.instances, s.triangles, s.near_distance, s.far_distance])
                        if CAMS[c] == "broadcast":
                                _check(not bool(s.active), "%s: no blades from the broadcast gantry" % tier)
                        else:
                                _check(bool(s.active) and int(s.lod0) > 0, "%s: blades near the %s camera" % [tier, CAMS[c]])
                                _check(int(s.lod0) + int(s.lod1) <= int(p.grid) * int(p.grid), "%s: chunk count within the pool" % tier)
        # Moving the camera re-lays the pool without rebuilding it.
        preview.set_tier("high")
        var cam: Camera3D = preview.cameras["player_height"]
        grass.camera = cam
        var nodes_before := grass.get_child_count()
        for step in 20:
                cam.global_position += Vector3(1.3, 0.0, -0.7)
                grass.update_now(1080.0)
        _check(grass.get_child_count() == nodes_before and bool(grass.stats.active), "pool follows a moving camera without new nodes")
        preview.queue_free()

        print("== stadium integration")
        var stadium := Stadium.new()
        root.add_child(stadium)
        stadium.build(2026, {"surface_wear": 0.18, "moisture": 0.08}, 200)
        _check(stadium.pitch_grass != null, "stadium builds the P90 grass pitch")
        # The crowd is painted onto full-height terrace backdrops; there are no
        # animated 3D fans and no `crowd` node any more (see stadium.gd).
        _check(stadium.get("crowd") == null, "no animated 3D crowd node exists (painted crowd)")
        _check(stadium.get_node_or_null("CrowdStand_00") != null, "painted terrace stands exist")
        stadium.cheer(1.0)
        stadium.advance(0.016)
        _check(true, "cheer()/advance() are safe")
        if stadium.pitch_grass != null:
                _check(stadium.get_node_or_null("Pitch/PitchSurface") != null, "PitchSurface node exists")
                stadium.set_pitch_lite(true)
                _check(stadium.pitch_grass.turf_tier == "low", "set_pitch_lite(true) selects the low turf")
                stadium.set_pitch_lite(false)
                stadium.set_grass_quality("medium")
                _check(stadium.pitch_grass.turf_tier == "medium", "set_grass_quality(medium) selects the medium turf")
        stadium.queue_free()
        var legacy := Stadium.new()
        root.add_child(legacy)
        legacy.build(2026, {"turf": "legacy"}, 200)
        _check(legacy.pitch_grass == null and legacy.get_node_or_null("PitchSurface") != null, "\"turf\": \"legacy\" keeps the original pitch")
        legacy.queue_free()
        await process_frame

        if _fails.is_empty():
                print("GRASS-SMOKE-PASS")
                quit(0)
        else:
                print("GRASS-SMOKE-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
                quit(1)
