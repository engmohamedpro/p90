# P90 Match Movement, Referee and Ball Physics Pass — 2026-12-13

## Research basis

### Ball flight and contact
- A spinning ball experiences aerodynamic drag and a Magnus side/lift force. The force direction depends on the spin axis relative to velocity; its magnitude changes as ball speed and spin evolve.
  - Myers & Mitchell (2013), A mathematical analysis of the motion of an in-flight soccer ball: https://doi.org/10.1007/s12283-012-0105-8
  - Measurements of the Flight Trajectory of a Spinning Soccer Ball and the Magnus Force Acting on It (2019): https://www.mdpi.com/2504-3900/49/1/88
- Oblique ball-ground impact transfers momentum between translation and spin; friction changes the outgoing horizontal velocity and spin, rather than merely applying a vertical bounce.
  - Rezaei et al. (2011), Finite element modelling and experimental study of oblique soccer ball bounce: https://pubmed.ncbi.nlm.nih.gov/21777166/
- The existing P90 ball model already has gravity, speed-dependent drag, spin decay, Magnus force, spin-aware grass contact, surface profiles, rolling resistance, and post/bar collisions. This pass extends and tests that model rather than adding a second physics implementation.

### Players and goalkeepers
- Whole-body cutting requires anticipatory braking and redistribution of momentum across approach and plant steps; larger cut angles demand disproportionately more braking.
  - Whole body mechanics differ among running and cutting maneuvers in skilled athletes: https://pubmed.ncbi.nlm.nih.gov/25149902/
- Elite goalkeeper dives use a countermovement and strong contralateral-leg contribution to horizontal and vertical centre-of-mass velocity; high and low dives have different momentum profiles.
  - Ibrahim et al. (2019): https://pubmed.ncbi.nlm.nih.gov/30036138/
- Kicking mechanics depend on approach, support leg, pelvis, trunk, contact and follow-through, not only the swinging foot.
  - Lees et al. (2010), The biomechanics of kicking in soccer: a review: https://pubmed.ncbi.nlm.nih.gov/20509089/

### Referee
- Referee movement must respond to play speed, acceleration/deceleration and positioning demands; total distance alone is not a measure of good positioning.
  - Martinez-Torremocha et al. (2024): https://pubmed.ncbi.nlm.nih.gov/39454193/
- Signals should be deliberate and restrained, and follow IFAB's official communication and signal guidance.
  - IFAB, Body language, communication and whistle: https://www.theifab.com/laws/latest/guidelines/body-language-communication-and-whistle/

## Changes made

### 1. Ball flight and grass response
- Adaptive integration substeps now limit travel per physics substep to approximately 0.22 m, with finer steps near the goal frame. This improves flight curvature and impact handling at the match's 30 Hz fixed tick.
- Low-speed ground contacts now allow a controlled first bounce at lower incoming vertical speed; very small outgoing hops still settle rather than producing endless micro-bounces.
- Normal passes receive a distance-scaled low launch component (0.90–1.35 m/s vertical), producing a small first skip. Driven and lofted passes retain their own low/airborne profiles.
- Existing backspin, sidespin, topspin, Magnus force, drag, spin decay, grass skid, rolling resistance, wet-grass/dry-turf modifiers, and frame collisions remain the shared authoritative physics.

### 2. Main referee positioning and signals
- The referee now tracks a diagonal position behind the direction of play, anticipates the ball's short-term movement, shifts inside when play approaches a touchline, and accelerates to recover position when play moves away.
- The referee turns toward the ball while moving.
- Added compact procedural signals for whistle plus free-kick direction, advantage, yellow/red card, goal direction, and the vertically raised indirect-free-kick arm.
- Corrected foul orientation: the referee faces the incident, while the involved players face the referee.
- The current simulation contains one main referee, not assistant referees. No assistant-referee offside/throw-in flag actor was invented.

### 3. Existing player and goalkeeper systems retained
- Existing locomotion uses planted and swinging feet, pelvis movement, acceleration-limited turning, braking, and balance.
- Existing goalkeeper set, claim, dive, landing and recovery actions remain in place. The new research does not justify replacing their established simulation logic with generic loops.

### 4. Tests and performance
- Added tests/ball_physics_smoke.gd for one controlled first skip, low bounce height, sidespin curvature, backspin lift, and rolling resistance.
- No Supabase queries, writes, polling or new remote assets were added.

## Validation status

- Source changes and metadata were checked after pushing.
- The environment used for this change does not have a Godot executable, so the new smoke test, parser, match simulation and visual inspection could not be run here. The test is committed for execution in Godot 4.7.
- Treat the pass as implemented but not visually signed off.

## In-engine acceptance checklist

1. Run: godot --headless --path . --script res://tests/ball_physics_smoke.gd
2. Run existing tests/match_smoke.gd and tests/locomotion_smoke.gd.
3. Review a short pass, driven pass, lofted pass, cross, finesse shot, driven shot, chip, header and keeper distribution from a sideline camera.
4. Check both spin directions: left/right curl, backspin lift and topspin dip. Confirm the curve follows the spin axis rather than the player's footedness label alone.
5. Check dry grass and wet grass: the wet surface should skid farther and lose less pace, without becoming ice.
6. Observe the referee during a fast switch of play, a wide attack, a foul with advantage, a direct free kick, offside, a card and a goal.
7. Inspect goalkeeper low/high dives to both sides and recovery timing; the contralateral push leg should visibly initiate the dive.

## Known limits

This remains procedural animation over the current P90 skeleton, not motion-captured football movement. The referee is the single central official in the current simulation; assistant referees are not present. Ball flight is an empirical game model, not a CFD solver. The next quality jump requires side-by-side visual tuning against reference footage and, ideally, licensed retargetable motion clips with procedural foot/hand IK preserving contact with the live ball.