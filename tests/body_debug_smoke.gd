extends SceneTree
## Smoke test for the F5 body inspector (scripts/debug/body_debug.gd).
##
## Run: godot --headless --path . --script res://tests/body_debug_smoke.gd
## Exit 0 on pass. Last line: BODY-DEBUG-PASS / BODY-DEBUG-FAIL.
##
## Boots the real match scene, turns the inspector on, steps the match at
## several speeds, cycles through bodies, and checks that the overlay produces
## a populated skeleton drawing and a sane text readout with no NaN anywhere.

const DT := 1.0 / 30.0

var _fails: Array[String] = []

func _process(_delta: float) -> bool:
        var main: Node = load("res://scenes/match.tscn").instantiate()
        root.add_child(main)
        main.set_physics_process(false)
        main.set_process(false)
        for i in 20:
                main._physics_process(DT)
                main._process(DT)

        _check(main.body_debug == null, "body inspector starts off")
        main.toggle_body_debug()
        _check(main.body_debug != null, "F5 path creates the inspector")
        main.toggle_body_debug()
        _check(main.body_debug == null, "F5 toggles the inspector off again")
        main.cycle_body_debug()
        _check(main.body_debug != null and main._body_debug_i == -1, "F6 on a closed inspector opens it following the ball")
        main.cycle_body_debug()
        _check(main._body_debug_i >= 0, "F6 with the inspector open advances to a chosen body (got %d)" % main._body_debug_i)

        # Walk the match a bit: kickoffs, sprints, actions.
        for i in 90:
                main._physics_process(DT)
                main._process(DT)

        var overlay = main.body_debug
        _check(overlay != null, "inspector survives 90 match frames")
        if overlay == null:
                _finish(main)
                return false
        _check(overlay.last_readout != "", "readout produced text")
        _check(overlay.last_readout.contains("BODY DEBUG"), "readout carries the header")
        _check(overlay.last_readout.contains("m/s"), "readout carries the speed")
        _check(overlay.last_bone_lines >= 40, "skeleton draws most of the 53 bones (got %d lines)" % overlay.last_bone_lines)
        _check(not overlay.last_readout.to_lower().contains("nan"), "readout has no NaN")

        # Cycle bodies, then also inspect chosen bodies directly (a player and the referee).
        for i in 6:
                main.cycle_body_debug()
                for j in 6:
                        main._physics_process(DT)
                        main._process(DT)
                _check(overlay.last_readout != "" and overlay.last_bone_lines >= 40, "cycle %d keeps a full skeleton" % i)

        main._body_debug_i = 22
        main._process(DT)
        _check(overlay.last_readout.contains("REFEREE"), "body 22 is labelled REFEREE")
        main._body_debug_i = 3
        main._process(DT)
        _check(not overlay.last_readout.contains("REFEREE"), "body 3 is not the referee")

        # Toggle off.
        main.toggle_body_debug()
        _check(main.body_debug == null, "second F5 removes the inspector")

        _finish(main)
        return false

func _finish(main: Node) -> void:
        main.queue_free()
        if _fails.is_empty():
                print("BODY-DEBUG-PASS")
                quit(0)
        else:
                print("BODY-DEBUG-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
                quit(1)

func _check(ok: bool, what: String) -> void:
        print(("  ok   " if ok else "  FAIL ") + what)
        if not ok:
                _fails.append(what)
