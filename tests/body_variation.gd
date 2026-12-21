extends SceneTree
## Per-position body variation audit, END TO END through the real match scene:
## boots scenes/match.tscn headless, then verifies that the simulation's
## per-player roll (role height x personal variation, BMI build, seeded
## flexibility) actually REACHES what is drawn: the PlayerView scale and anatomy
## parameters of all 23 bodies on the pitch.
##
## Run: godot --headless --path . --script res://tests/body_variation.gd
## Exit 0 on pass. Last line: BODY-VARIATION-PASS / BODY-VARIATION-FAIL.
##
## What it proves:
##   - every player's DRAWN stature (view.scale.y x native height) equals the
##     stature the simulation plays with (reference_height_m x r.height) to
##     within 5 mm: what is drawn and what is simulated are the same body
##   - a real squad is on the pitch, not clones: stature spread >= 10 cm,
##     >= 15 distinct statures, and the goalkeepers' mean height beats the
##     outfield mean by >= 4 cm (football reality: GKs are the tall men)
##   - the referee is exactly referee_height_m
##   - build (frame width) is inside its band and varies; flexibility is inside
##     its band and varies; personal gait rate and head scale are in band
##   - the movement model scales with the body too: each player's foot-physics
##     leg length is proportional to his drawn stature (within 2%)
##
## Determinism: run the test twice; the per-position table must be identical.

const MATCH_SCENE := "res://scenes/match.tscn"
const REFERENCE_HEIGHT := 1.82           # data/match.json anthropometry.reference_height_m
const NATIVE_H := 1.9022                # data/match.json anthropometry.avatar_height_m["01"] (true visual stature, hair to sole)
const REFEREE_H := 1.8                   # data/match.json anthropometry.referee_height_m

var _fails := 0
var _started := false

func _process(_delta: float) -> bool:
        if _started:
                return false
        _started = true
        _run()
        return false

func _fail(msg: String) -> void:
        _fails += 1
        print("  FAIL: %s" % msg)

func _run() -> void:
        print("== P90 per-position body variation audit (through the real match scene) ==")
        var scene: PackedScene = load(MATCH_SCENE)
        if scene == null:
                _fail("cannot load match.tscn")
                _finish()
                return
        var match_node: Node = scene.instantiate()
        root.add_child(match_node)
        # Let the scene boot: views are built, identities applied, sim stepped.
        for i in 300:
                await process_frame
        var views: Array = match_node.get("views")
        var sim = match_node.get("sim")
        if views == null or sim == null or views.size() != 23:
                _fail("match scene did not come up with 23 views (got %s)" % str(views.size() if views != null else -1))
                _finish()
                return

        var statures: PackedFloat32Array = []
        var builds: PackedFloat32Array = []
        var flexes: PackedFloat32Array = []
        var gk_statures: PackedFloat32Array = []
        var out_statures: PackedFloat32Array = []
        var legs: PackedFloat32Array = []
        var legs_stature: PackedFloat32Array = []
        var feet = sim.get("feet")
        for i in 22:
                var p = sim.players[i]
                var view = views[i]
                var want: float = REFERENCE_HEIGHT * float(p.r.get("height", 1.0))
                var drawn: float = float(view.scale.y) * NATIVE_H
                if absf(drawn - want) > 0.005:
                        _fail("%s: drawn stature %.4f m != simulated %.4f m (view scale out of sync with the sim roll)" % [p.slot, drawn, want])
                statures.append(drawn)
                var build: float = float(view.scale.x) / float(view.scale.y)
                if build < 0.95 or build > 1.06:
                        _fail("%s: frame build %.4f is outside the 0.95..1.06 band" % [p.slot, build])
                builds.append(build)
                var flex: float = float(view.flexibility)
                if flex < 0.85 or flex > 1.15:
                        _fail("%s: flexibility %.3f is outside the 0.85..1.15 band" % [p.slot, flex])
                flexes.append(flex)
                var rate: float = float(view.gait_rate)
                if rate < 0.94 or rate > 1.06:
                        _fail("%s: personal gait rate %.3f is outside the 0.94..1.06 band" % [p.slot, rate])
                var head: float = float(view.head_scale)
                if head < 0.93 or head > 0.98:
                        _fail("%s: head scale %.3f is outside the 0.93..0.98 band" % [p.slot, head])
                if p.is_gk:
                        gk_statures.append(drawn)
                else:
                        out_statures.append(drawn)
                if feet != null:
                        var leg: float = float(feet.cores[p.id].leg_length)
                        legs.append(leg)
                        legs_stature.append(drawn)
                print("  %-4s %-12s stature=%.3f m (roll %.3f) build=%.3f flex=%.3f gait=%.3f head=%.3f leg=%.3f m" % [
                                "home" if p.team == 0 else "away", p.slot, drawn, float(p.r.get("height", 1.0)),
                                build, flex, rate, head, legs[legs.size() - 1] if legs.size() > 0 else -1.0])

        # Referee: exactly referee_height_m.
        var ref_drawn: float = float(views[22].scale.y) * NATIVE_H
        if absf(ref_drawn - REFEREE_H) > 0.005:
                _fail("referee drawn %.4f m != %.3f m" % [ref_drawn, REFEREE_H])
        print("  referee stature %.4f m (expect %.3f m)" % [ref_drawn, REFEREE_H])

        # A squad, not clones.
        var mn := 9.0
        var mx := 0.0
        var distinct := {}
        for s in statures:
                mn = minf(mn, s)
                mx = maxf(mx, s)
                distinct["%.3f" % s] = true
        print("  squad stature: min=%.3f max=%.3f spread=%.3f m, %d distinct of 22" % [mn, mx, mx - mn, distinct.size()])
        if mx - mn < 0.10:
                _fail("squad stature spread %.3f m < 0.10 m: the personal variation roll does not reach the scene" % (mx - mn))
        if distinct.size() < 15:
                _fail("only %d distinct statures: bodies look cloned" % distinct.size())
        var gk_mean := 0.0
        for s in gk_statures:
                gk_mean += s
        gk_mean /= maxf(1, gk_statures.size())
        var out_mean := 0.0
        for s in out_statures:
                out_mean += s
        out_mean /= maxf(1, out_statures.size())
        print("  GK mean %.3f m vs outfield mean %.3f m (%d GKs)" % [gk_mean, out_mean, gk_statures.size()])
        if gk_mean - out_mean < 0.04:
                _fail("GK mean height is only %.3f m over the outfield mean: position-specific bodies do not reach the scene" % (gk_mean - out_mean))
        if gk_statures.size() != 2:
                _fail("expected 2 goalkeepers on the pitch, found %d" % gk_statures.size())

        var bmn := 9.0
        var bmx := 0.0
        for b in builds:
                bmn = minf(bmn, b)
                bmx = maxf(bmx, b)
        var fmn := 9.0
        var fmx := 0.0
        for f in flexes:
                fmn = minf(fmn, f)
                fmx = maxf(fmx, f)
        print("  build range %.4f..%.4f, flexibility range %.3f..%.3f" % [bmn, bmx, fmn, fmx])
        if bmx - bmn < 0.010:
                _fail("build variation %.4f is too small: all frames identical" % (bmx - bmn))
        if fmx - fmn < 0.02:
                _fail("flexibility variation %.3f is too small: all bodies equally flexible" % (fmx - fmn))

        # The movement model scales with the body: leg length / drawn stature must be
        # the same constant for every player (within 2%).
        if legs.size() == 22:
                var ratio: float = legs[0] / legs_stature[0]
                for i in legs.size():
                        var r: float = legs[i] / legs_stature[i]
                        if absf(r - ratio) > 0.02 * ratio:
                                _fail("player %d: leg length %.3f m is not proportional to stature %.3f m (movement model not scaled)" % [i, legs[i], legs_stature[i]])
                                break
                print("  foot-physics leg/stature ratio %.4f (all 22 within 2%%)" % ratio)

        _finish()

func _finish() -> void:
        if _fails == 0:
                print("BODY-VARIATION-PASS")
                quit(0)
        else:
                print("BODY-VARIATION-FAIL (%d)" % _fails)
                quit(1)
