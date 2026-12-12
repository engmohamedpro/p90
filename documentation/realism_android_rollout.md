# P90 Realism Rollout — Android

This document records what is implemented in the source branch and what still requires external assets or a real Android runtime. It deliberately separates code changes from visual/performance acceptance.

## Implemented in this branch

### Body lean and sprint response

- Restored the presentation-root lean in `scripts/player_view.gd`; the previous `free = 0.0` multiplied both forward and lateral lean to zero.
- Re-enabled a deliberately restrained sprint biomechanics correction. It is blended at 28% because the gait core already provides pelvis twist and arm swing; stacking full-strength corrections would over-rotate the shoulders.
- Added regression assertions to `tests/player01_integration.gd` for non-zero sprint lean and turning bank.

The match simulation remains authoritative. These are presentation-only corrections and do not feed back into player movement or ball physics.

### Existing gait and foot IK

The project already has planted/swing foot states, predicted landing points, a two-bone leg solver, and a gait metrics harness. The emergency-step anti-phase bypass is already present on `main`; this branch preserves it. Do not add per-player pitch raycasts while the pitch is flat.

Run:

```sh
godot --headless --path . --script res://tests/gait_metrics.gd
godot --headless --path . --script res://tests/player01_integration.gd
godot --headless --path . --script res://tests/match_smoke.gd
```

A successful parser/import is not visual acceptance. Capture idle, walk, jog, sprint, start/stop, 90-degree and 180-degree cuts, lateral shuffle, backpedal, pass, shot, tackle, fall and get-up from front, side and broadcast cameras.

## External work still required

### 1. Authored football animation library

The active character GLB has a 53-bone skeleton but no animation tracks. `data/anim_meta.json` is timing metadata, not animation data. The current action pose generator is procedural.

Acquire or create a properly licensed library and retarget it to the P90 53-bone rig. Required groups:

- Locomotion: idle variants, walk, jog, sprint, acceleration, deceleration, start, stop, backpedal, lateral shuffle, pivots and 45/90/180-degree cuts.
- Ball control: close dribble, sprint dribble, inside/outside touches, shielding, feints, turns and first-touch variants.
- Ball actions: short/long/lofted passes, crosses, placed/power/weak-foot shots, volleys and follow-throughs.
- Contact/recovery: shoulder challenges, tackles, stumbles, headers, falls and get-ups.
- Goalkeeper: ready, shuffle, set, dives in both directions, catch, parry, distribution and recovery.

Integration contract:
- Same 53-bone names, hierarchy, rest pose, metre scale and forward axis as `models/player_01.glb`.
- Root motion must be disabled/extracted into simulation-facing data; the deterministic simulation remains authoritative.
- Each clip needs loop metadata, duration, foot-contact markers, ball-contact marker where applicable, and a licence/source record.
- Keep procedural foot IK and ball-contact correction as a post-animation layer. Do not let animation root transforms move the simulated player.
- Do not add metadata entries until actual animation tracks are imported and inspected.

### 2. Garment mesh and fabric

The current model is a recut polo/shorts outfit, not a purpose-built professional football kit. The current cloth bridge is already guarded in `scripts/fabric_simulation.gd`, but true cloth is not active by default.

Required before enabling it:
1. Install the complete GPU Cloth Sim addon at `addons/godot_gpu_cloth/` (including its compute shaders and dependencies).
2. In Blender, paint `COLOR.a` cloth weights on the jersey and shorts: 0 at skeleton-attached areas, transitional values through the garment, 1 at free hems/sleeve ends. Preserve COLOR.r/g because the kit shader uses them.
3. Port the custom kit vertex deformation into a GPU-cloth-compatible shader. Do not replace the kit shader with the addon's stock material.
4. Export and inspect the GLB, confirm solver creation and collider fit, then profile on Android.
5. Keep cloth limited to near-camera players. The existing 12 m / 28 m distance tiers are a starting point, not a proven mobile budget.

In parallel, replace the polo-derived jersey and casual shoe geometry with football-specific garment and cleat meshes. Add seams, collar/cuff construction, sock compression and shin-guard volume. Texture-only changes will not fix the silhouette.

### 3. Player body variation

The repository includes a reproducible Blender/MPFB2 character build pipeline and one canonical 53-bone rig. Generate a small controlled set of body archetypes from that same rig (lean, average, stockier; varied height within a believable squad range), then validate skin weights and joint deformation. Keep all variants on the same skeleton contract so the runtime does not need separate animation systems.

Do not randomize scale independently per bone or distort limb lengths at runtime. That breaks foot placement and contact calibration.

### 4. Android profiling

There is already a section profiler and quality tiers. The source does not establish actual Android frame times. Use a physical mid/low Android device and record:

- Device model, Android version, renderer, resolution and thermal state.
- 22 players + referee, stadium/crowd enabled, match running for at least 10 minutes.
- CPU and GPU frame-time p50/p95/p99, draw calls, triangles, memory, thermal throttling and dropped frames.
- Compare Low / Medium / High, cloth off/on, near/far player LOD, and 30/60 FPS caps.

Targets:
- 30 FPS tier: frame time <= 33.3 ms at p95.
- 60 FPS tier: frame time <= 16.7 ms at p95.
- No sustained thermal throttling or memory growth during the 10-minute run.

Do not claim these targets are met until measured on named hardware. Keep cloth disabled on the low tier unless the measured GPU budget proves otherwise.

## Acceptance gate

A change is complete only when:
- Godot 4.7 headless tests pass.
- The match is reviewed visually from multiple camera angles.
- No planted-foot drift, visible foot sliding, obvious knee collapse, boot/ball clipping or garment/body intersections remain in the tested clips.
- A real Android build meets the selected frame-time tier under a full match load.
