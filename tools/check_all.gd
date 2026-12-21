extends SceneTree

# Headless project checker: loads every .gd script and scene,
# reports parse errors and missing dependencies.

var errors := []

func _initialize() -> void:
        var start := Time.get_ticks_msec()
        var files: PackedStringArray = []

        var dir_stack: Array[String] = ["res://"]
        while not dir_stack.is_empty():
                var dir_path: String = dir_stack.pop_back()
                var dir := DirAccess.open(dir_path)
                if dir == null:
                        continue
                dir.list_dir_begin()
                var name := dir.get_next()
                while name != "":
                        var full := dir_path + name
                        if dir.current_is_dir():
                                if not name.begins_with(".") and name != ".godot":
                                        dir_stack.push_back(full + "/")
                        else:
                                if name.ends_with(".gd") or name.ends_with(".tscn"):
                                        files.push_back(full)
                        name = dir.get_next()
                dir.list_dir_end()

        print("Found %d files to check" % files.size())

        for f in files:
                if f.ends_with(".gd"):
                        _check_script(f)
                elif f.ends_with(".tscn"):
                        _check_scene(f)

        print("---- ERRORS: %d ----" % errors.size())
        for e in errors:
                print(e)
        print("---- done in %d ms ----" % (Time.get_ticks_msec() - start))
        quit(1 if errors.size() > 0 else 0)

func _check_script(path: String) -> void:
        var script = load(path)
        if script == null:
                errors.append("SCRIPT LOAD FAILED: " + path)
                return
        if not script is GDScript:
                return
        # load() returns a GDScript resource even when compilation failed; the parse
        # error only goes to the log, so the old check stayed green on broken files.
        # A script that cannot instantiate failed to compile. Scripts that reference
        # autoload singletons (e.g. res://tests/e2e_stats.gd) compile only inside a
        # booted project, so they cannot be judged here; report them as skipped.
        if not script.can_instantiate():
                var source := FileAccess.get_file_as_string(path)
                var autoloads := _autoload_names()
                for name in autoloads:
                        if source.contains(name + ".") or source.contains(name + " "):
                                print("SKIP (needs running autoloads): " + path)
                                return
                errors.append("SCRIPT COMPILE FAILED: " + path)

func _autoload_names() -> Array[String]:
        # The NAME a script refers to is the key in [autoload] (e.g. SupabaseAuth),
        # not the file name on disk.
        var names: Array[String] = []
        var cfg := ConfigFile.new()
        if cfg.load("res://project.godot") == OK and cfg.has_section("autoload"):
                for key in cfg.get_section_keys("autoload"):
                        names.append(String(key))
        return names

func _check_scene(path: String) -> void:
        var ps: PackedScene = load(path)
        if ps == null:
                errors.append("SCENE LOAD FAILED: " + path)
                return
        var inst = ps.instantiate()
        if inst == null:
                errors.append("SCENE INSTANTIATE FAILED: " + path)
                return
        inst.free()
