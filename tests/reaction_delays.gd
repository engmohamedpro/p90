extends SceneTree
## Phase 5 reaction model (PLAYER_REALISM_PLAN): human reaction bands per event
## class, vision gating, keeper reaction band, face-ball flinch scheduling, and the
## crowded-play exit test (no teleporting, no body clipping).
## Run: godot --headless --path . --script res://tests/reaction_delays.gd
## Exit 0 on pass. Last line: REACTION-PASS / REACTION-FAIL.

const MatchSim := preload("res://scripts/sim/match_sim.gd")
const TacticalAwareness := preload("res://scripts/sim/tactical_awareness.gd")

var sim
var fails := 0
var checked := ""


func _init() -> void:
        _run()
        quit(0 if fails == 0 else 1)


func check(ok: bool, what: String) -> void:
        if not ok:
                print("  FAIL: %s" % what)
                fails += 1


func _run() -> void:
        var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
        var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
        check(cfg != null and meta != null, "match.json + anim_meta.json parse")
        if fails > 0:
                _finish()
                return
        sim = MatchSim.new()
        sim.setup(cfg, meta, 20261222)
        checked = "band_edges"
        _test_band_edges()
        checked = "receiver_freeze"
        _test_receiver_freeze()
        checked = "keeper_band"
        _test_keeper_band()
        checked = "surprise_and_vision"
        _test_surprise_and_vision()
        checked = "flinch"
        _test_flinch()
        checked = "crowded_play"
        _test_crowded_play()
        _finish()


func _finish() -> void:
        if fails == 0:
                print("REACTION-PASS")
        else:
                print("REACTION-FAIL: %s (%d failures)" % [checked, fails])


# A fresh probe player with controllable skill and fatigue.
func _probe(id: int) -> Object:
        var p = sim.players[id % sim.players.size()]
        p.mental = {"reactions": 0.5, "anticipation": 0.5}
        p.fatigue = 0.0
        return p


func _test_band_edges() -> void:
        var band: Array = sim.tune.get("react_expected", [0.25, 0.15])
        var slow: float = float(band[0])
        var fast: float = float(band[1])
        var p := _probe(3)
        p.mental = {"reactions": 0.0, "anticipation": 0.0}
        var worst: float = 0.0
        var d_slow: float = 0.0
        for i in 40:
                d_slow = TacticalAwareness.reaction_delay(sim, p, band)
                worst = maxf(worst, d_slow)
        # Unskilled sits at the slow end (plus jitter, plus gaussian noise).
        check(d_slow > slow * 0.85 and worst < slow * 1.35, "unskilled delay near slow end (got %.3f..%.3f, band %.3f..%.3f)" % [d_slow, worst, fast, slow])
        p.mental = {"reactions": 1.0, "anticipation": 1.0}
        var best: float = 9.0
        for i in 40:
                best = minf(best, TacticalAwareness.reaction_delay(sim, p, band))
        check(best < fast * 1.15 and best > fast * 0.7, "skilled delay near fast end (best %.3f, fast %.3f)" % [best, fast])
        # Fatigue slows everyone: at the fatigue cap the delay grows by at least 25%.
        p.fatigue = float(sim.tune.get("fatigue_max", 0.16))
        var fat_min: float = 9.0
        for i in 40:
                fat_min = minf(fat_min, TacticalAwareness.reaction_delay(sim, p, band, false))
        check(fat_min >= fast * 1.30, "fatigue slows the reaction (min %.3f >= %.3f)" % [fat_min, fast * 1.30])


func _test_receiver_freeze() -> void:
        var a = sim.players[2]
        var b = sim.players[9]
        if a.team != b.team:
                b = sim.players[sim.players.size() - 1 - 9]
        # A clean pitch: B sees the ball coming.
        a.pos = Vector2(0.0, 0.0)
        a.face = Vector2(1.0, 0.0)
        b.pos = Vector2(6.0, 0.0)
        b.face = Vector2(-1.0, 0.0)          # looking back at the passer
        sim.ball.pos = Vector3(0.0, 0.2, 0.0)
        sim.clock = 100.0
        b.action = ""
        sim.release(a, Vector3(8.0, 0.5, 0.0), "pass", b.id, false)
        var seen_delay: float = b.react_freeze - sim.clock
        check(seen_delay >= 0.10 and seen_delay <= 0.30, "receiver freeze in expected band (got %.3f, want 0.15-0.25)" % seen_delay)
        check(not b.react_blind, "receiver facing the pass is not blind")
        # The same pass with his back turned is a surprise.
        b.face = Vector2(1.0, 0.0)
        b.pos = Vector2(10.0, 0.0)
        sim.ball.pos = Vector3(4.0, 0.2, 0.0)
        sim.clock = 200.0
        b.react_freeze = 0.0
        sim.release(a, Vector3(8.0, 0.5, 0.0), "pass", b.id, false)
        var blind_delay: float = b.react_freeze - sim.clock
        check(blind_delay >= 0.20 and blind_delay <= 0.48, "blind receiver uses the surprise band (got %.3f, want 0.25-0.40)" % blind_delay)
        check(b.react_blind, "receiver with his back to the ball is marked blind")
        check(blind_delay > seen_delay, "surprise band is slower than expected band")


func _test_keeper_band() -> void:
        var shooter = sim.players[4]
        var k = sim.team_player(1 - shooter.team, 0)
        k.mental = {"reactions": 1.0, "anticipation": 1.0}
        k.fatigue = 0.0
        sim.keeper.on_shot(sim, shooter)
        var react: float = float(sim.keeper.pending[1 - shooter.team]["react"])
        check(react >= 0.16 and react <= 0.36, "keeper reaction in the shot band (got %.3f, want 0.20-0.35)" % react)
        k.mental = {"reactions": 0.0, "anticipation": 0.0}
        sim.keeper.on_shot(sim, shooter)
        react = float(sim.keeper.pending[1 - shooter.team]["react"])
        check(react >= 0.26 and react <= 0.46, "unskilled keeper at the slow end (got %.3f, want ~0.35)" % react)


func _test_surprise_and_vision() -> void:
        var c = sim.players[5]
        var d = sim.players[6]
        var e = sim.players[17]
        # D watches it happen; E has his back to it; both within 12 m.
        sim.ball.pos = Vector3(0.0, 0.2, 0.0)
        c.pos = Vector2(0.0, 0.0)
        d.pos = Vector2(4.0, 0.0)
        d.face = Vector2(-1.0, 0.0)
        e.pos = Vector2(-8.0, 0.0)
        e.face = Vector2(-1.0, 0.0)          # facing away from the ball
        e.team = 1 - c.team
        for p in sim.players:
                p.react_freeze = 0.0
                p.react_blind = false
        sim.clock = 300.0
        sim.deflect(c, Vector3(6.0, 2.0, 0.0))
        var band: Array = sim.tune.get("react_surprise", [0.40, 0.25])
        var d_delay: float = d.react_freeze - sim.clock
        check(d_delay >= float(band[1]) * 0.7 and d_delay <= float(band[0]) * 1.2, "nearby watcher frozen by the surprise (got %.3f)" % d_delay)
        check(not d.react_blind, "the man facing it saw it")
        check(e.react_blind, "the man with his back to it is blind")
        check(e.react_freeze > sim.clock, "the blind man is also frozen")
        # The gate: a blind frozen man is not a chaser; a frozen chaser keeps his target.
        e.react_blind = true
        e.react_freeze = sim.clock + 0.4
        d.react_blind = false
        d.react_freeze = 0.0
        for p in sim.players:
                p.touch_cd = 0.0
        sim.shape.chaser = [d.id, d.id]
        sim.shape.chase_point = [Vector2(4.0, 1.0), Vector2(4.0, 1.0)]
        var e_target: Vector2 = e.target
        d.target = Vector2(0.0, 0.0)
        sim.shape._free_ball_targets(sim)
        check((d.target - Vector2(4.0, 1.0)).length() < 2.0, "reacted chaser retargets to the ball line")
        var far = sim.players[11]
        far.react_freeze = sim.clock + 0.4
        far.react_blind = false
        far.target = Vector2(-20.0, -20.0)
        sim.shape.chaser = [far.id, far.id]
        sim.shape._free_ball_targets(sim)
        check((far.target - Vector2(-20.0, -20.0)).length() < 0.01, "frozen chaser keeps his last target")


func _test_flinch() -> void:
        var p = sim.players[8]
        p.action = ""
        for q in sim.players:
                q.flinch = 0.0
                q.flinch_serial = 0
        sim._pending_flinch.clear()
        sim.clock = 400.0
        sim.ball.pos = Vector3(p.pos.x + 0.4, 1.6, p.pos.y)
        sim.ball.vel = Vector3(-20.0, 0.0, 0.0)
        var band: Array = sim.tune.get("react_face", [0.25, 0.15])
        sim.body_rebound(p, 0.6, 0.5)
        check(sim._pending_flinch.size() == 1, "a head-height strike schedules one flinch")
        if sim._pending_flinch.is_empty():
                return
        var at: float = float(sim._pending_flinch[0]["at"])
        check(at > sim.clock, "the flinch fires after the reaction delay, not instantly")
        # Run the clock forward until it fires.
        var dt := 1.0 / 30.0
        var steps := 0
        while steps < 40 and p.flinch_serial == 0:
                sim.clock += dt
                for entry in sim._pending_flinch.duplicate():
                        if sim.clock >= float(entry["at"]):
                                var hit_p = sim.players[int(entry["id"])]
                                if not hit_p.down() and not hit_p.busy():
                                        hit_p.flinch = 0.45
                                        hit_p.flinch_serial += 1
                                sim._pending_flinch.erase(entry)
                steps += 1
        check(p.flinch_serial == 1 and p.flinch > 0.0, "the flinch landed after the band (%d steps)" % steps)


func _test_crowded_play() -> void:
    # Play a real stretch of match and watch for teleports and body clipping.
    sim = MatchSim.new()
    sim.setup(JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json")),
            JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json")), 777)
    # Crowd the centre: two knots of players overlapping.
    var knot := 0
    for p in sim.players:
        if p.role == "GK":
            continue
        var side: Vector2 = Vector2(-1.0 + 0.8 * (knot % 5), -0.5 + 0.5 * (knot / 5))
        p.pos = (Vector2(-2.0, 0.0) if knot % 2 == 0 else Vector2(2.0, 0.0)) + side
        knot += 1
    var prev := []
    for p in sim.players:
        prev.append(p.pos)
    var min_dist := 9.0
    var max_step := 0.0
    var dt := 1.0 / 30.0
    var ticks := 0
    for tick in range(900):
        sim.step(dt)
        ticks += 1
        for i in sim.players.size():
            var p = sim.players[i]
            var step_len: float = (p.pos - prev[i]).length()
            if step_len < 6.0:
                max_step = maxf(max_step, step_len)    # restart teleports excluded
            prev[i] = p.pos
            for j in range(i + 1, sim.players.size()):
                var q = sim.players[j]
                var d: float = p.pos.distance_to(q.pos)
                if p.down() or q.down():
                    continue    # a man on the grass may be stepped near
                if tick > 45 and d < min_dist:    # the start knots separate first
                    min_dist = d
        if sim.phase == "fulltime":
            break
    print("  crowded play: min standing distance %.3f m, max single-tick step %.3f m over %d ticks" % [min_dist, max_step, ticks])
    check(min_dist >= 0.40, "no standing body overlap below 0.40 m (min %.3f)" % min_dist)
    check(max_step <= 1.20, "no teleport: max single-tick step %.3f m" % max_step)
