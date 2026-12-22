# P90 — Native Godot Football Game

P90 is a native **Godot 4.7** mobile-first football game project. The runtime is Godot; this repository does not use a Flutter/WebView or Unity gameplay runtime.

## What is in the repository

- A fixed-step football match simulation, separate from rendering, with 22 players and a referee.
- 3D player presentation with captured action clips, procedural locomotion, two-bone IK, pose springs and ragdoll falls.
- Broadcast, close and tactical camera presentation.
- Procedural stadium architecture, pitch/grass quality tiers, floodlights, advertising boards and a static painted crowd (animated 3D fans are optional via `Stadium.STATIC_CROWD`).
- Match HUD, touch controls, club/session integration and Supabase authentication scaffolding.

## Current status

This is an active game project, not a release-ready build. The default startup scene is the authentication gate; the match engine is a separate runtime flow. UI coverage, content completeness, device performance and production account flows still require validation.

Android and iOS export success is **not claimed** here. Export templates, signing, device builds and runtime testing must be verified in the target build environment.

## Smoke tests

Run from the repository root with Godot 4.7 (all exit non-zero on failure):

```sh
godot --headless --path . --script res://tools/check_all.gd        # every script/scene parses
godot --headless --path . --script res://tests/grass_smoke.gd
godot --headless --path . --script res://tests/locomotion_smoke.gd
godot --headless --path . --script res://tests/gait_metrics.gd
godot --headless --path . --script res://tests/anatomy_limits.gd
godot --headless --path . --script res://tests/bone_diag.gd
godot --headless --path . --script res://tests/player01_integration.gd
godot --headless --path . --script res://tests/match_smoke.gd
godot --headless --path . --script res://tests/ball_physics_smoke.gd
godot --headless --path . --script res://tests/slow_motion_smoke.gd
godot --headless --path . --script res://tests/body_debug_smoke.gd
godot --headless --path . --script res://tests/body_proportions.gd
godot --headless --path . --script res://tests/body_variation.gd
godot --headless --path . --script res://tests/reaction_delays.gd
godot --headless --path . --script res://tests/keeper_save_rate.gd
godot --headless --path . --script res://tests/movement_styles.gd
godot --headless --path . --script res://tests/mocap_reference.gd
godot --headless --path . --script res://tests/gait_reference.gd
godot --headless --path . --script res://tests/match_perf.gd
```

The online Supabase harness runs as a scene (it needs the booted autoloads):
`godot --headless --path . res://tests/e2e_stats.tscn` with `E2E_EMAIL`,
`E2E_PASS` (and optionally `E2E_XP`, `E2E_COINS`) in the environment.

The grass test checks resource loading, mesh/LOD logic and stadium integration. The locomotion test checks that the procedural pelvis stays within its configured vertical excursion during walk, jog and sprint. Gait metrics measures cadence, flight share and planted-foot drift against fixed-step scenarios, and a standing 180-deg celebration turn against the hip pivot budgets. The anatomy audit poses the real skeleton, drives the pass/shot kicks through the same core kicks the simulation performs, and fails when any measured joint leaves the human range of motion (kicks bounded by the functional kick budget, data/body_profile.json). The proportions audit checks the skeleton against the classic human proportion ratios (Drillis & Contini / Winter). The variation audit boots the real match and verifies every player's rolled height, build and flexibility actually reach the drawn body. Slow-motion and body-debug tests drive the live match scene headless. The mocap reference test guards the CMU Graphics Lab gait/kick data (structure and plausibility), and the gait reference test guards the runtime curve blend that anchors pelvis twist, arm swing, elbow flexion and trunk lean to the measured human values (see `documentation/mocap_curve_blend_2026-12-22.md`). On a fresh clone, run `godot --headless --path . --import` once before match_smoke or the global class cache (Kits) will not resolve. Known open findings are listed in `documentation/phase0_discovery_2026-12-22.md`; the locomotion pelvis-drop failures were fixed in the Phase 2 gait pass (see `documentation/phase2_stature_gait_2026-12-22.md`); the reverse-180 twisted-ankle warning was fixed by the Phase 3 hip-rotation pass (see `documentation/phase3_hip_rotation_2026-12-22.md`); the kick and celebration hip budgets are enforced by the Phase 4 pass (see `documentation/phase4_kick_rotation_cheer_pivot_2026-12-22.md`).

In-match debug keys: `F3` frame profiler, `F4` camera debug, `F5` body inspector (skeleton, foot plants, gait readout), `F6` next body, `1-6` speed (5/6 = 0.5x/0.25x slow motion). Headless tests do not validate GPU shader compilation, visual quality, frame time or mobile thermal behaviour; those require real-device captures.

## Licensing

See [documentation/licensing.md](documentation/licensing.md). Original source and artwork are MIT licensed. Add the required licensed font binaries and their license texts before release.
