# Phase 1 body-realism report — 2026-12-22

Phase 1 of the realism plan (build the skeleton: proportions, joint limits,
flexibility, per-body variation) executed against `main` at `3206481`
("Phase 0: discovery report + debug tooling"). Everything below was measured by
running the project headless with **Godot 4.7.2.stable.official** on Linux; every
number is from a real run, not read off a forum.

## Scope (from the Phase 0 report, section 7)

1. Verify body proportions against the plan's anthropometric table, with a
   bone-measurement audit (measurements existed, the comparison did not).
2. Confirm per-position height/build variation actually reaches the scene.
3. Make the anatomy audit itself trustworthy: it flickered FAIL ~50% of runs
   (Phase 0 bug 2) — Phase 1's own exit gate could not be measured reliably.

## 1. The anatomy audit is stable now (two real bugs fixed)

The flicker had two independent causes, both fixed:

- **Unseeded `randf()` in the presentation layer.** `player_view.gd` drew four
  per-body phase offsets (breath, shoulder-scan, match wait, hem) and
  `pose_rig.gd` two more (breath, weight shift) from the unseeded global RNG, so
  every run posed the body slightly differently. Both files now own a seeded
  per-body RNG: `PlayerView.setup()` seeds from the body's identity inputs
  (avatar id, start phase, role) and hands one draw to the rig. Two consecutive
  runs of the anatomy audit are now byte-identical, and the replay of any body
  is deterministic — which the replay system was silently depending on.
- **The shoulder ROM guard under-converged on big excesses.**
  `_enforce_shoulder_rom()` measured the arm's sagittal angle in the CHEST's
  anatomical frame but twisted the bone about the raw SKELETON Z axis. With the
  chest tilted (header windup arches the trunk ~20 deg back) the correction went
  into the wrong plane, three passes converged to ~85 deg against the 80 deg
  limit, and the audit (tolerance 5 deg) flickered on the razor's edge. The
  guard now rotates about the chest frame's sagittal axis mapped into skeleton
  space — a rotation about that axis shifts the measured projection by exactly
  the twist angle, so one pass converges and the loop only polishes rounding.

Measured, header phase, worst shoulder extension: 84-85 deg (limit 80 + tol 5)
before, **80.00 deg** (clamped exactly at the effective limit) after, stable
across repeated runs. No joint limit or pose target was loosened to get there —
the arms still wind up fully; they now stop exactly where the profile says.

## 2. Proportions audit (new: `tests/body_proportions.gd`)

The skeleton measured against the classic human proportion ratios (Drillis &
Contini 1966, as republished in Winter's Table 4.1), fractions of the body
height (scalp, 1.8515 m — matches the declared `avatar_height_m` 1.854 within
3 mm):

| landmark | measured | human reference | verdict |
| --- | --- | --- | --- |
| hip joint height | 0.545 H | 0.530 +- 0.025 | pass (long-legged build) |
| knee joint height | 0.280 H | 0.285 +- 0.020 | pass |
| ankle joint height | 0.040 H | 0.039 +- 0.012 | pass |
| thigh length | 0.267 H | 0.245 (+0.025 stylization) | pass, documented long-thigh build |
| shank length | 0.243 H | 0.246 +- 0.020 | pass |
| forearm length | 0.144 H | 0.146 +- 0.015 | pass |
| L/R symmetry | 0.0000 m | <= 0.004 m | pass (mirror-perfect rig) |

The arm is audited against rig-convention bands (pivot height 0.750-0.840 H,
pivot-to-wrist 0.260-0.335 H, pivot width 0.18-0.27 H) plus recorded facts, see
finding 2 below.

## 3. Variation audit (new: `tests/body_variation.gd`)

Boots the REAL match scene headless and checks all 23 drawn bodies against the
simulation's roll:

- every player: drawn stature (scale x native) == `reference_height_m x
  r.height` within 5 mm — what is drawn is what is simulated
- squad: 20 distinct statures of 22, spread 0.230 m (1.703-1.932 m)
- goalkeepers' mean 1.884 m vs outfield mean 1.824 m (+60 mm — the tall men are
  in goal)
- referee exactly 1.800 m
- build (frame width) 0.959-1.053, flexibility 0.942-1.050, gait rate
  0.950-1.055, head scale 0.932-0.975 — all inside their authored bands and
  actually varying
- the movement model scales with the body: foot-physics leg length / stature
  is 0.4400 for all 22 players within 2%

Run twice: byte-identical output.

## 4. Findings (documented, not silently normalised)

1. **The drawn bodies run ~2.6% taller than the sim's stature assumption.**
   The declared `avatar_height_m` 1.854 equals the BODY-mesh scalp height, but
   the model also wears hair (+18 mm) and its shoe soles hang 33 mm BELOW the
   origin plane, so the true visual stature is 1.9022 m. A "1.82 m reference"
   player therefore draws ~1.867 m. Fixing it means recalibrating
   `avatar_height_m` (or re-seating the shoe mesh), which changes the scale of
   EVERY drawn body, camera framing and every reach/jump interaction tied to
   stature — a deliberate tuning pass with on-device visual review, not a
   silent constant edit. Recommended as the first item of the next phase.
2. **The MPFB arm runs high/short against the anatomical landmarks**: shoulder
   pivot at 0.801 H (acromion: 0.818 H), upper-arm bone 0.150 H (anatomical
   acromion-to-elbow: 0.186 H), forearm dead-on (0.144 H), so the hanging elbow
   sits 38 mm above the Drillis & Contini elbow height. The forearm being
   exact while the upper arm is short says this is the rig's pivot convention,
   not a scaling bug; it can only be fixed by regenerating the model with
   different arm proportions. Cosmetic priority: low (arms are seen swinging,
   not measured).
3. **Hip internal/external rotation is still data-only.** The footballer IR/ER
   values (Figueroa-Mayordomo 2026) are enforced by the anatomy audit but the
   leg IK has no hip-rotation DOF, so nothing drives them. Wiring it is the
   top candidate for the next realism pass (it is also the fix path for the
   reverse-180 twisted-ankle warning in the Phase 0 report).

## 5. Test results (Godot 4.7.2-stable, headless, Linux x86_64)

| test | result |
| --- | --- |
| tools/check_all.gd | PASS (0 parse errors) |
| tests/match_smoke.gd | PASS |
| tests/ball_physics_smoke.gd | PASS |
| tests/player01_integration.gd | PASS |
| tests/gait_metrics.gd | PASS (3 pre-existing cadence warnings, untouched) |
| tests/anatomy_limits.gd | PASS — **stable**, was ~50% flicker (header shE now 80.0/80.0) |
| tests/body_proportions.gd (new) | PASS |
| tests/body_variation.gd (new) | PASS (twice, identical) |
| tests/locomotion_smoke.gd | FAIL — PRE-EXISTING pelvis drop at walk/jog (Phase 0 bug 1, gait tuning, next phase's entry point; numbers unchanged) |
| tests/bone_diag.gd, grass_smoke, slow_motion, body_debug | PASS |

## 6. Not claimed

- No GPU/visual review: the guard convergence change alters nothing about the
  visible pose style (it clamps to the same 80 deg), but the header windup
  arms now stop a hair earlier than before the fix — worth one look on device.
- Determinism of the ONLINE path (e2e_stats with live Supabase) was not run.
- Android export untouched.

## 7. Recommended next steps (in order)

1. Decide the stature calibration: recalibrate `avatar_height_m` to the true
   visual height (1.9022) in a dedicated pass with visual review, then re-run
   the full suite + a device look.
2. Fix the pre-existing locomotion pelvis-drop failures (walk 1.5 / jog 3.5
   m/s; Phase 0 bug 1) — gait tuning.
3. Wire hip rotation into the leg solver with the footballer IR/ER limits
   (attacks the twisted-ankle warning too).
