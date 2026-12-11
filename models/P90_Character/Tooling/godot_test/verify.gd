extends SceneTree

func _init():
    var files = ["models/P90_Player_01.glb",
                 "models/P90_Player_01_LOD0.glb",
                 "models/P90_Player_01_LOD1.glb"]
    var all_ok = true
    for f in files:
        var scene = load(f)
        if scene == null:
            print("FAIL load: ", f)
            all_ok = false
            continue
        var inst = scene.instantiate()
        var meshes = []
        var skeletons = []
        var stack = [inst]
        while stack.size() > 0:
            var n = stack.pop_back()
            if n is MeshInstance3D:
                var mesh = n.mesh
                if mesh is ArrayMesh:
                    var tris = 0
                    for s in mesh.get_surface_count():
                        var arr = mesh.surface_get_arrays(s)
                        var idx = arr[Mesh.ARRAY_INDEX]
                        if idx != null:
                            tris += idx.size() / 3
                        else:
                            tris += arr[Mesh.ARRAY_VERTEX].size() / 3
                    meshes.append(str(n.name) + ":" + str(tris))
            if n is Skeleton3D:
                skeletons.append(str(n.name) + ":" + str(n.get_bone_count()))
            for c in n.get_children():
                stack.push_back(c)
        print("OK ", f)
        print("   meshes=", meshes)
        print("   skeletons=", skeletons)
    print("GODOT_TEST_", "PASS" if all_ok else "FAIL")
    quit(0)
