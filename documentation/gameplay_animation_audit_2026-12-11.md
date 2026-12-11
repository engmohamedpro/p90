# P90 Gameplay Animation Audit — 2026-12-11

## Scope and method

Audited the current `main` tree before changing runtime code: project settings, match presentation, simulation, player view, procedural gait core, skeleton rig, action pose generation, ball/foot contact, animation metadata, player GLB documentation, and existing test harnesses.

This is a source-level audit. A repository read is not a substitute for opening the match in Godot and reviewing motion from multiple camera angles.

## Existing architecture

### Engine and frame model

- Project feature string: Godot 4.7, Mobile.
- Rendering method: Mobile.
- Physics ticks: 30 Hz.
- Match simulation is fixed-step and does not consume rendered transforms.
- Presentation interpolates the simulation and drives 23 bodies (22 players plus referee).
- The game supports 60 FPS presentation while the authoritative match advances at 30 Hz.

### Simulation and presentation responsibilities

| Responsibility | Existing file |
|---|---|
| Match state, decisions and player movement | `scripts/sim/match_sim.gd`, `scripts/sim/decisions.gd`, `scripts/sim/movement_model.gd` |
| Deterministic gait, foot contacts and kick trajectory | `scripts/locomotion_core.gd`, `scripts/sim/foot_physics.gd` |
| Ball integration and flight | `scripts/sim/ball.gd` |
| Skeleton measurement and two-bone leg IK | `scripts/procedural_locomotion.gd` |
| Full-body pose channels, springing and arm/leg IK | `scripts/pose_rig.gd` |
| Football action pose targets | `scripts/action_poses.gd` |
| Falls and get-up | `scripts/ragdoll_body.gd` |
| Per-player presentation, secondary motion and gaze | `scripts/player_view.gd` |
| Fixed-step/render interpolation and player state assembly | `scripts/main.gd` |

The current design is simulation-driven procedural animation, not an AnimationTree/motion-matching pipeline. Keep the simulation authoritative; do not let skeleton transforms or visual IK feed back into match physics.

## Skeleton and animation assets

- The active P90 character asset `models/player_01.glb` is a 53-bone, metre-scale rig with the project's Bip01 bone-name contract.
- The character integration notes document a +X skeleton-forward / +Z view-forward convention and the 53-bone mapping.
- The active P90 GLB export explicitly contains skins/rest pose only: animations and morph targets were not exported.
- `data/anim_meta.json` contains clip-like names, durations and contact timestamps. It is metadata, not animation tracks.
- `scripts/action_poses.gd` explicitly generates poses from rest pose and action timing; `scripts/player_view.gd` does not instantiate an AnimationPlayer or AnimationTree.
- The legacy avatars use a different 80-bone centimetre-scale rig. Retargeting must preserve the existing naming, orientation and scale contract.

**Consequence:** the current system can provide useful procedural gait, IK, contact timing and action silhouettes, but it cannot reproduce the subtle timing, joint coordination and sport-specific detail of a high-quality authored football motion library. Procedural code is not a substitute for missing mocap/hand-authored clips.

## Existing strengths

1. A separate `LocomotionCore` exists for every match participant and runs at the authoritative 30 Hz step.
2. Feet have explicit planted/swing states; this is better than deriving contact from a sine wave.
3. The rig measures limb lengths from the actual skeleton and uses a custom two-bone solver.
4. Kick/touch trajectories are simulated; the ball receives an impulse from a moving boot, and passive boot contacts use swept spheres.
5. Action pose generation includes passing, shooting, crossing, receiving, headers, tackles, goalkeeper actions, falls and get-ups.
6. Per-player detail levels and a match profiler already exist.
7. Existing headless tests cover gait metrics, avatar integration and match scene smoke loading.

## Problems and risks found

### P0 — Missing authored animation data

The active P90 character GLB has no animation tracks. The action system is entirely procedural. This is the largest ceiling on final visual quality. A proper animation library must be authored/captured and retargeted before AAA-level dribbling, shooting, passing and goalkeeper movement can be claimed.

### P1 — Emergency step can be blocked by the anti-phase gate

In `LocomotionCore._consider_steps()`, the code marks a step as `forced` when the hip-to-foot reach is beyond the emergency threshold. However, when the other foot is swinging, the anti-phase gate still blocks that forced step. This contradicts the nearby comment that a leg near full stretch must move regardless of the other leg.

The procedural locomotion document records predicted reach spikes during standing starts and sharp cuts. Those figures came from a Python port, not a Godot runtime measurement, so they must be confirmed. A targeted fix has now been committed: emergency steps bypass the anti-phase gate; ordinary steps retain the existing gate.

### P1 — Gait metrics evidence is inconsistent

The locomotion document says the gait harness was not run in Godot and labels its table as a Python-port prediction. The later character integration notes report a gait-metrics pass. Re-run the current `tests/gait_metrics.gd` against the current `main` head and record the actual output before treating either statement as current evidence.

### P1 — Ball gaze is too globally assigned

The live presentation state sets `look` from match phase, and `PlayerView._watch()` uses the ball as its target. That means the default live path asks every player to track the ball rather than selecting among ball, teammate, opponent and tactical scan targets. The view has a limited shoulder-scan timer, but it is not a full contextual gaze-priority system.

### P2 — Uneven-ground foot IK is not present

The custom IK solves the foot to simulation-space targets on a flat pitch. There is no per-foot pitch ray query or surface-normal alignment in the inspected locomotion path. This is acceptable for the current flat pitch; do not add raycasts to every player every frame unless uneven terrain is introduced.

### P2 — Mobile animation budget needs measurement

The match draws 23 skeletal bodies. Ten outfield players use the new 53-bone, 33.7K-triangle gameplay avatar; the remainder use legacy 80-bone avatars. Detail tiers reduce secondary work and shadow casting, but a real low-end Android profile is still required. Do not infer mobile performance from source inspection alone.

## Change made after the audit

- `scripts/locomotion_core.gd`: forced emergency steps now bypass the anti-phase gate. Non-emergency steps still obey the gate, preserving the intended walk/run overlap behavior.
- Commit: `c59bc770de42ca5269d879eb8c81d007811694b6`.
- No Godot runtime test or visual comparison was available during this source-level pass. The change is not marked validated until the gait harness and match scene are run on the project's Godot 4.7 setup.

## Implementation plan

1. **Validate Phase 2:** run gait metrics and player integration on Godot 4.7; capture idle, walk, jog, sprint, start/stop, 90°/180° turns, lateral shuffle and backpedal. Measure planted-foot drift, planted/swing reach, cadence, pelvis acceleration and foot/ground error.
2. **Correct gait from measurements:** tune emergency stepping, swing landing prediction, stride/cadence and pelvis response. Keep tuning in `data/match.json`; do not tune from intuition alone.
3. **Stabilize the visual rig:** compare each rendered ankle to its simulation target; add debug visualization for planted/swing state, target, landing point, reach error and phase. Avoid a second skeleton modifier writing the same bones.
4. **Add contextual gaze and player style:** feed a selected gaze target/weight and deterministic player movement profile into the view. Do not make every player stare at the ball.
5. **Integrate authored motion:** source a licensed football motion library compatible with the P90 53-bone skeleton, then retarget and validate starts/stops, turns, sprinting, dribbling, receiving, passing, shooting and goalkeeper actions. Keep procedural foot placement and contact synchronization as correction layers.
6. **Validate football actions:** test ball/boot contact timing and support-foot stability against actual match simulation events.
7. **Profile 23 bodies on low-end Android:** measure CPU/GPU frame time, skeleton update cost, draw calls and memory at full, medium and distant detail.

## Required external animation set

At minimum, source or create compatible clips for:
- idle/ready variations; walk, jog, sprint; start, stop, acceleration and deceleration;
- forward/backward/lateral locomotion; pivots and 45°/90°/180° cuts;
- controlled dribble, sprint dribble, close-control touches, shielding, feints and turns;
- first touch/receiving variants; short/long/lofted pass and cross;
- placed/power/weak-foot shots, volleys and follow-throughs;
- tackle, stumble, shoulder contact, jump/header, falls and get-ups;
- goalkeeper ready, shuffle, set, dive, catch, parry, distribute and recover.

Every clip must be checked for skeleton mapping, root-motion policy, foot-contact timing, loop seams, scale, forward axis and licence. Do not add a clip name to metadata until the actual track exists and has been inspected.

## Acceptance evidence still required

A passing parser or headless import is not visual acceptance. Final acceptance requires Godot 4.7 runtime tests, front/side/rear/gameplay camera review, contact timing checks, before/after captures and a 22-player-plus-referee mobile profile.
