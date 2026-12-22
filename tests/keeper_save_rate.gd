extends SceneTree
## Phase 5 regression: with the human keeper reaction band (0.20-0.35 s) the save
## rate must stay inside a plausible football band — the realism change may not
## quietly break the goal-mouth balance.
## Run: godot --headless --path . --script res://tests/keeper_save_rate.gd
## Exit 0 on pass. Last line: KEEPER-RATE-PASS / KEEPER-RATE-FAIL.

const MatchSim := preload("res://scripts/sim/match_sim.gd")

var sim
var fails := 0


func _init() -> void:
        _run()
        quit(0 if fails == 0 else 1)


func _run() -> void:
        var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
        var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
        sim = MatchSim.new()
        sim.setup(cfg, meta, 4242)
        var k = sim.team_player(0, 0)
        var shooter = sim.players[18]                 # a team-1 outfield slot
        shooter.team = 1
        var goal: Vector2 = sim.world(-52.5, 0.0, 0)   # keeper's own goal mouth centre
        var on_target := 0
        var saves := 0
        var goals := 0
        var rng := RandomNumberGenerator.new()
        rng.seed = 99
        var dt := 1.0 / 30.0
        for shot in 50:
                # Reset the world: shooter at a moving spot around the box, ball at his feet.
                var angle: float = rng.randf_range(-0.5, 0.5)
                var dist: float = rng.randf_range(9.0, 17.0)
                shooter.pos = goal + Vector2(dist, tan(angle) * dist)
                shooter.face = (goal - shooter.pos).normalized()
                shooter.action = ""
                shooter.vel = Vector2.ZERO
                k.pos = goal + Vector2(1.2, 0.0)
                k.action = ""
                k.mental = {"reactions": 0.75, "anticipation": 0.75}
                k.fatigue = 0.0
                sim.ball.pos = Vector3(shooter.pos.x, 0.11, shooter.pos.y)
                sim.ball.vel = Vector3.ZERO
                sim.ball.owner = -1
                sim.ball.held = false
                sim.phase = "play"
                sim.phase_t = 10.0
                for p in sim.players:
                        if p != shooter and p != k:
                                p.pos = Vector2(-200.0, -200.0)    # nobody else interferes
                                p.action = ""
                                p.react_freeze = 0.0
                # Fire at a random point in the frame.
                var aim := Vector3(goal.x - shooter.pos.x, 0.0, goal.y - shooter.pos.y).normalized()
                var speed: float = rng.randf_range(18.0, 27.0)
                var v := aim * speed
                v.y = rng.randf_range(0.4, 2.2)
                v += Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0))
                sim.release(shooter, v, "shot", -1, false)
                # Step until the ball is dead, saved, or in.
                var waited := 0
                while waited < 150:
                        sim.step(dt)
                        waited += 1
                        var ev: Array = sim.events
                        if not ev.is_empty():
                                for e in ev:
                                        if String(e[0]) == "save":
                                                on_target += 1
                                                saves += 1
                                break
                        if sim.ball.pos.y < 0.12 and sim.ball.vel.length() < 3.0:
                                break
                        if absf(sim.ball.pos.x) > 53.0 or absf(sim.ball.pos.z) > 35.0:
                                break
                        if sim.stats[0].goals + sim.stats[1].goals > goals:
                                goals = int(sim.stats[0].goals + sim.stats[1].goals)
                                on_target += 1
                                break
                sim.events.clear()
                if sim.phase != "play":
                        sim.phase = "play"
        var rate: float = float(saves) / maxf(1.0, float(on_target))
        print("  keeper scenario: %d shots on target %d, saves %d, save rate %.2f" % [50, on_target, saves, rate])
        # A lone shooter, no traffic, from 9-17 m: pro keepers stop nearly everything they can
        # reach. The regression that matters is the FLOOR - if the Phase 5 human reaction band
        # (commit 0.20-0.35 s instead of 0.11 s) ever breaks the goal-mouth balance, the rate
        # collapses; the ceiling stays at 1.0 because this scenario is not a real match mix.
        if on_target < 25:
                print("  FAIL: scenario produced too few on-target shots (%d)" % on_target)
                fails += 1
        if rate < 0.60:
                print("  FAIL: save rate collapsed below the plausible floor (got %.2f, want >= 0.60)" % rate)
                fails += 1
        if fails == 0:
                print("KEEPER-RATE-PASS")
        else:
                print("KEEPER-RATE-FAIL")
