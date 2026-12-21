# P90 Locomotion Audit and Rebuild Plan — 2026-12-21

## Scope and confidence

This is a source-level review of the current `main` branch. It covers the match movement controller, simulation-side gait/contact core, player presentation, skeleton posing, model documentation, tuning data and current tests.

It is **not** visual sign-off. I did not run Godot 4.7, inspect an in-engine recording, or profile a target Android device in this environment. The existing Python-port gait figures are predictions, not runtime measurements.

## Executive verdict

Do not rewrite the match engine. Preserve the fixed-step simulation and replace/refactor the visual locomotion foundation.

The largest quality ceiling is not a missing multiplier: the active runtime character is a 53-bone rest-pose model with no exported animation tracks. The complete player body is rebuilt procedurally every frame. This can produce useful contact-aware motion, but it cannot reliably invent the detailed timing, joint coordination, weight transfer and sport-specific nuance of a professional football motion library.

The correct target is a **hybrid animation-driven presentation**:
- Authored/retargeted football locomotion clips provide the human movement quality.
- The 30 Hz simulation remains authoritative for player position, facing, actions and ball contact.
- Existing simulation foot trajectories remain the gameplay contact reference.
- Visual foot IK corrects the authored pose toward the simulation's foot targets.
- Procedural code is reserved for constraints, contact alignment, small balance responses and missing action coverage.
- Exactly one presentation layer owns each bone at a time.

## Current data flow

1. `MatchSim._move_player()` updates velocity, position and facing.
2. `FootPhysics.step()` advances one `LocomotionCore` per player/referee at the fixed match rate and resolves boot/ball contacts.
3. `main.gd::render()` interpolates root position/facing and passes the corresponding simulation core into `PlayerView.advance()`.
4. `PlayerView._rig_update()` generates action targets and calls `PoseRig.solve()`.
5. `PoseRig` reconstructs the skeleton from its rest pose, applies the gait core, and solves arm/leg IK.

The separation between simulation and rendering is correct and should remain. Rendered transforms must never feed back into match physics or replay state.

## Findings

### P0 — No authored animation tracks

The runtime GLB is a skinned rest-pose asset. The model production notes explicitly state that animations and morph targets were not exported. `data/anim_meta.json` stores action lengths/contact times; it is not animation data. The runtime path does not use an AnimationPlayer/AnimationTree for locomotion.

This is the main reason the body can still read as procedural/mannequin-like after repeated tuning. More sine waves and spring constants will not replace a motion library.

**Decision:** add a licensed or original football animation set, retarget it to the P90 skeleton, and use it as the base pose. Do not add unlicensed ripped game animations.

Minimum locomotion coverage:
- idle/ready, walk, jog, run/sprint;
- acceleration/start, deceleration/stop;
- forward/backward movement and left/right shuffle;
- 45°, 90° and 180° cuts, pivots and turn-in-place;
- controlled dribble and sprint dribble.

Then add action coverage for receiving, passing, shooting, crossing, tackles, headers, falls/get-ups and goalkeeper actions.

### P1 — Duplicate pelvis yaw (fixed)

The previous `PoseRig.solve()` applied `c.pelvis_yaw` directly, then called `ProceduralLocomotion._pelvis_pose()`, which applied the same locomotion yaw again. That rotated the pelvis twice per solve.

Fixed on `main` in commit `22947a433d20d267865915dd75e9f430eafde826`: `PoseRig` now applies only its action yaw; `_pelvis_pose()` owns the locomotion yaw.

This is a source-level correction; it still needs Godot integration and visual validation.

### P1 — Foot target reach can exceed the visible IK reach

The gait core predicts planted and swing foot positions. The skeleton solver clamps a two-bone leg to its physical reach. When a target is outside that reach, the solver cannot place the ankle at the requested point; the visible foot can be pulled away from its simulation target.

The existing gait harness already measures planted/swing reach, cadence, stance drift, starts/stops, cuts, strafing and determinism. Its older documentation includes Python-port estimates of large reach errors during starts/cuts and excessive swing reach at higher speeds. Those figures must be re-run in Godot before treating them as current measurements.

**Required fix path:** measure target-to-actual ankle error in the running game; fix step timing/landing prediction and pelvis support before relaxing IK limits. Never hide a reach problem by allowing the knee to bend impossibly or by shortening the limb silently.

### P1 — Movement controller is partly hard-coded and discontinuous

`MatchSim._move_player()` chooses desired speed from target-distance bands (1.15, 2.0, 3.1, 4.8 m/s, then top speed), uses a fixed 5.0 m/s² braking value and applies fixed thresholds for sprint/facing. `MovementModel` also embeds directional-speed and turn-rate constants.

Velocity is acceleration-limited, so it is not an instantaneous teleport, but the *desired speed policy* changes in discrete bands. This can make approach, braking and direction changes feel generic or abrupt. Several movement values are in code while other attributes are in `data/match.json`.

**Refactor:** define a coherent movement profile in data: acceleration, braking, top speed, turn rate by speed, lateral/backward speed, sprint transition, stopping margin and carry-speed multiplier. Replace distance bands with a continuous speed request based on target distance and stopping distance. Preserve player attributes and deterministic simulation.

### P1 — Two procedural abstractions overlap conceptually

`ProceduralLocomotion` contains its own `update()` path for blending leg/upper-body procedural posing. The active `PlayerView` path instead calls `PoseRig.solve()`, which directly uses `ProceduralLocomotion` measurements and IK helpers. Keep one documented path; retire unused application paths after a repository-wide reference check rather than maintaining two competing ways to pose the same rig.

### P2 — Upper-body motion is layered across several writers

After `PoseRig.solve()`, `PlayerView.advance()` runs soft-joint springs, vitality/breathing, spring-body response, athletic biomechanics, dribble posture, receiving adjustments and gaze. These layers can be valid, but they are spread across several methods and write to overlapping spine, clavicle, arm, neck and head bones.

**Refactor:** compose a single pose result in a defined order: base animation → action blend → foot/hand IK → bounded secondary motion → gaze. Track ownership/weights explicitly. Do not let two independent systems unknowingly overwrite the same joint.

### P2 — Gaze is too generic

The live state generally asks players to look at the ball. Real players also scan teammates, opponents, space and their next action. Gaze should be selected by match context, not broadcast to every player as one global target.

### P2 — Mobile cost is not yet proven

The match presents 22 players plus a referee, each with a 53-bone skeleton. Source-level optimizations and detail tiers are not proof of acceptable Android performance. Measure CPU frame time, skeleton/IK time, render time, memory and thermal behaviour on the target device before increasing pose complexity.

## Rebuild architecture

### Simulation (keep authoritative)

- `MatchSim`: movement intent, velocity, facing, actions and match state.
- `LocomotionCore`: deterministic 30 Hz foot/contact state and boot trajectory used by gameplay.
- `FootPhysics`: ball/boot impulses and collision timing.

### Presentation (replace the base pose)

- `AnimationTree` / animation state machine: authored locomotion and action clips, with root motion disabled.
- Blend locomotion from local velocity (forward/lateral/backward) and normalized speed.
- Use explicit start/stop/turn transitions; do not try to represent every motion with one forward run cycle.
- Synchronize clip phase/rate to simulation velocity and foot-contact events.
- Use foot IK to pull the animated ankles toward the simulation core's contact targets. Record the residual error.
- Use a small post-animation layer for pelvis reach correction, hand IK, balance and gaze.
- Keep the simulation core's kick/touch timing as the authority; the visual kick clip must match its contact metadata.

### Bone ownership

One pose composer should own the order of operations. No free-standing scripts should rotate the same spine/arm bones after the final pose has been committed. If a layer is additive, define its coordinate space, weight, joint limits and order.

## Acceptance gates

Do not call the movement fixed until all gates pass:

1. **Core tests:** `gait_metrics.gd`, including idle, walk, jog, sprint, starts/stops, 90°/180° cuts, strafing, backpedal and deterministic replay.
2. **Rig integration:** `player01_integration.gd` for keeper/outfield; no missing bones, NaNs, foot penetration, floating feet or impossible reach.
3. **Visual review:** front, side, rear and gameplay camera; 30/60 FPS; walk/jog/sprint, acceleration, deceleration, lateral shuffle, backpedal, pivots and cuts.
4. **Contact review:** pass/shot/cross/dribble touch from stationary and moving approaches; support foot remains planted and visible contact matches the simulation event.
5. **Match regression:** `match_smoke.gd` and ball physics tests.
6. **Device profile:** all 23 bodies active on the target low-end Android device.

Useful first commands:

```sh
git pull origin main
godot --headless --path . --editor --quit
godot --headless --path . --script res://tests/gait_metrics.gd
godot --headless --path . --script res://tests/player01_integration.gd
godot --headless --path . --script res://tests/match_smoke.gd
```

## What is deliberately not claimed

- No Godot parser/runtime test was run during this source audit.
- No in-engine animation capture was inspected.
- No authored football motion pack has been added yet.
- No Android performance result is available.
- The pelvis-yaw fix is committed but not yet validated in the user's Godot environment.
