# P90 body biomechanics pass — 2026-12-22

## What this is

A research-driven pass over joint realism: every joint limit now comes from one
anatomical data file, the rig enforces it, and a new headless audit measures the
REAL joint angles of the posed skeleton and fails the build if anything leaves the
human range of motion. Two genuine anatomical bugs were found and fixed on the way.

This is data + enforcement + measurement, not "more sine waves". The audit doc from
2026-12-21 still stands: the #1 quality ceiling remains the missing authored motion
library. Limits make the body honest; they do not make it skilful.

## Sources (actually opened)

- AAOS normative ROM reference values (Botman et al.), via physio-pedia.com
  "Range of Motion Normative Values": hip F120/E20/ABD40/ADD20/IR45/ER45, knee F135,
  ankle DF20/PF50, shoulder F180/E40-60/ABD160-180, elbow F140-150, wrist values.
- VA thoracolumbar/cervical reference limits (same page): thoracolumbar F90/E30/R30/
  lateral 30; cervical F45/E45/R80/lateral 45.
- Figueroa-Mayordomo et al. 2026, Front. Sports Act. Living (56 amateur male soccer
  players, 18-50y): hip IR ~21-26 deg, ER ~31-34 deg at 0 deg flexion. Footballers
  have LESS hip rotation than the AAOS general values; the profile uses the
  footballer numbers for hip rotation.
- Cejudo et al. 2019 (PMC6357869), age-related flexibility differences in youth
  soccer players 8-19y; CDC norms show ROM decline with age in adults. Grounds the
  (currently unused) age curve shape, which is marked as an assumption.

Every allowance above the normative values is written in `data/body_profile.json`
with its reason (sprint pelvic tilt, scapular contribution, cutting adduction, ...).
Assumptions are labelled as assumptions. The `BodyAnatomy.verify()` sanity check
allows at most +20 deg over normative silently, +35 when a documented reason key
exists — fat-fingered data fails loudly.

## What was built

### `data/body_profile.json` — the single anatomical source of truth
Normative ROM per joint/DOF in degrees, football-specific overrides, documented
allowances, per-player flexibility band (0.94-1.06) and an age curve (unused until
the roster carries ages). Numbers live in data, not code.

### `scripts/body_anatomy.gd` — profile loader
Loads the JSON (baked fallback equals the file, so a missing file cannot break the
game), converts to radians, applies `flexibility * age_scale`, and exposes the
rig-side helpers: `limit()`, `range_lo_hi()`, `min_knee_angle()` (PI-straight
convention), `clamp_ankle()`, `verify()`.

### Wired into the rig
- `procedural_locomotion.gd`: hip flex/ext/abd/add, knee_min and the ankle limits
  come from the profile via `apply_anatomy()` (setup + refresh); `flexibility` is
  per-body. The old hard-coded values remain as fallback only.
- `pose_rig.gd`: spine (pitch/roll/yaw), neck, elbow, shoulder-extension limits from
  the profile via `apply_anatomy_limits()`.
- `player_view.gd` + `main.gd`: each body gets its own seeded flexibility
  (deterministic per slot+serial; a roster entry can pin `"flexibility"`).
- `pose_rig.solve()`: the spine clamp now bounds the TOTAL trunk bend (gait lean +
  action bend + chest counter-rotation together), not the action's half alone.

## Two real bugs the audit found (and their fixes)

### 1. The ankle had no limit at all — in two places
- The gait path clamped the boot's PITCH CHANNEL against world space, not against
  the shin. A planted foot with the shin leaning over it is real dorsiflexion:
  backpedal/strafe measured up to 70 deg of dorsiflexion (AAOS: ~20-25).
- `PlayerView._bend_knees()` (the pelvis-dip re-solve used by the spring body,
  athletic biomechanics and receiving layers, i.e. every frame while moving) kept
  the sole level with the grass with no joint bound at all: walking measured ~35 deg.

Fix: both `_leg_to()` and `_bend_knees()` now measure the actual calf-to-toe joint
angle of the solved leg and correct the boot pitch until the JOINT is inside
`[plantar, dorsiflexion]` (2-3 measured iterations, no allocation). The visible
boot carries the difference (heel lifts), which is what a real foot does.

### 2. Multiple arm writers, no one watching the total
The audit doc's P2 finding, made concrete: the pose solver, the soft-joint springs,
the spring body and the action layer each add a little arm rotation. A header
measured up to ~105 deg of shoulder extension (human: ~60-80 with scapula).

Fix: a final anatomical guard (`_enforce_shoulder_rom()`) runs after every pose
writer, measures each upper arm against the chest and rotates back exactly the
excess. Also, the elbow pole no longer trails backward when the hand is above the
shoulder (the "chicken wing" source), and the spine clamp now sees the total bend.

## Measurement (tests/anatomy_limits.gd)

Headless goniometric audit on the real P90_Character skeleton through the real
PlayerView pipeline: idle / walk / jog / sprint / turn / strafe / backpedal /
pass / shot / header / cheer. Per frame it measures knee flexion, hip
flexion/extension/abduction/adduction, ankle dorsi/plantarflexion, elbow flexion,
shoulder flexion/extension (overhead poses classified by distance past vertical,
documented 75 deg convention for hands-behind-head positions), spine
flexion/extension/lateral/rotation and neck flexion/extension/rotation, and checks
them against the profile. 5 deg tolerance for the organic layers on top.

Run: `godot --headless --path . --script res://tests/anatomy_limits.gd`
Last line: `ANATOMY-PASS` / `ANATOMY-FAIL`.

Worst measured values at pass (deg, vs limit): knee 121/145, hip flex 99/132,
hip ext 17/28, hip abd 44/44 (clamped), ankle dorsi 25/25 (clamped exactly),
ankle plantar 51/55, elbow 136/145, shoulder flex 130/180, shoulder ext 80/80
(clamped), spine flex 28/90, spine yaw 35/35 (clamped), neck yaw 49/80.

## Test results (Godot 4.7.2-stable, headless, Linux x86_64)

| Test | Result |
| --- | --- |
| gait_metrics | PASS (0 failures, 3 warnings — the pre-existing cadence warnings) |
| player01_integration | PASS (outfield + keeper) |
| anatomy_limits (new) | PASS |
| match_smoke | PASS |
| ball_physics_smoke | PASS |
| locomotion_smoke | FAIL — PRE-EXISTING, verified on unmodified `main` (pelvis drop at 1.5/3.5 m/s below the 100 mm band; same numbers with the changes stashed). Not introduced here. |

## What is deliberately NOT claimed

- No visual/animation review in-engine was done; this is a headless source+metric
  pass. The boot-pitch correction changes what planted feet look like during deep
  bends (heels lift to protect the ankle) — review it on the device.
- No Android performance measurement. The new code is a handful of trig ops per
  leg/arm per frame and one profile load per body; the guard iterates at most 3x.
  Still: measure on the target device before trusting it (audit doc gate 6).
- Hip internal/external rotation is in the data (footballer values) but the leg IK
  has no hip-rotation DOF yet; it is stored for the next step, not enforced.
- The flexibility/age plumbing is presentation-only; the roster has no ages yet.

## Next steps (recommended order)

1. Visual review of the new ankle behaviour + header/cheer arms in Godot.
2. Fix the pre-existing locomotion_smoke pelvis-drop failures (gait tuning, not
   anatomy).
3. Add hip rotation to the leg solver and wire the footballer IR/ER limits.
4. The audit's P0: author/license a football motion library — limits still cannot
   produce professional movement quality on their own.
