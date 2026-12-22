# CMU Gait Curve Blend — Runtime Pass — 2026-12-22

## What this is

The calibration pass (`mocap_calibration_2026-12-22.md`) measured the game against
the CMU Graphics Lab Motion Capture Database and fixed one number. This pass goes
one step further: the measured human gait is now **in the runtime**, not just in
the report. The upper-body amplitudes the procedural gait emits — pelvis twist,
arm swing, elbow flexion, trunk lean — are anchored to the captured human values
at the walk/jog/run speeds, instead of being one hand-tuned constant per channel
shared across all speeds.

| File | Role |
| --- | --- |
| `data/mocap_ref/gait_blend.json` | the runtime contract: three anchors (speed + four channels), derived from `gait_library.json` |
| `scripts/gait_reference.gd` | loads and validates the anchors; samples them by speed with per-channel above-anchor policies |
| `tools/mocap/cmu_gait_reference.py --blend-only` | regenerates `gait_blend.json` from the committed library (no BVH sources needed) |
| `tests/gait_reference.gd` | guards the file, the sampler directions/policies, the fallback path, and a live spun core |
| `scripts/locomotion_core.gd` | `_upper_body()` consumes the anchors; constants stay as the no-data fallback |
| `scripts/sim/foot_physics.gd` | per-player style factors now ride on top of the human baseline (`arm_style` / `twist_style` / `lean_style`) |

`match.json` gains `"gait_ref_enabled": true` under `procedural_locomotion`. Turn
it off and the game falls back to the previous flat tuning, unchanged.

## Why the flat constants were wrong (measured medians, CMU)

**Pelvis twist.** The game twisted the pelvis by one amplitude at every speed
(`twist_amount = 0.24` rad, plus a drive that scaled it UP with speed). Humans do
the opposite: pelvis yaw peak-to-peak **falls** from 23.1° walking to 17.7°
jogging to 12.3° running. The old tuning was inverted at both ends — too little
twist at a walk, nearly double at a sprint.

**Arm swing at a walk.** The walk arms swung ±0.48 rad (27.5°) — about double the
captured human walk (±15.3°). A player strolling to a corner flag now moves his
arms like a person strolling, not like a marcher.

**Elbows.** The two-point lerp (0.45 walk → 1.6 run) sat far under the measured
elbow flexion at jogging and running pace (64.2° and 109.5° median). Mid-speed
elbows now bend like a jogger's.

**Trunk lean.** The old baseline was a straight line through the origin
(`lean_per_speed * speed`, always forward). Humans at a casual walk hold the
trunk slightly BACK (−4.5° median), upright at a jog (+0.75°), and lean forward
4.8° at a run.

## What the runtime does now

`scripts/gait_reference.gd` samples the four channels piecewise-linearly between
the anchors. Above the fastest measured human (run anchor, 4.26 m/s; the fastest
CMU clip is 4.9 m/s with amateur actors) each channel has its own documented
policy — nothing is silently extrapolated:

| Channel | Policy above the run anchor | Why |
| --- | --- | --- |
| pelvis twist | HOLD at the run anchor (0.107 rad) | the measured trend is unambiguous: twist falls with speed |
| arm swing | RAMP linearly back to the legacy design value, reaching it at sprint speed (5.84 m/s) | CMU has no elite-sprint clip; the earlier calibration pass deliberately kept the wider elite arm swing, and this preserves that decision while being human-true below 4.3 m/s |
| elbow | HOLD at the run anchor (1.91 rad) | the measured 109.5° already exceeds the legacy 1.6 |
| trunk lean | SLOPE (keeps the measured jog→run slope, ≈0.048 rad per m/s), capped at the legacy line for the same speed | lean keeps rising with speed but never past the old allowance |

**The double-counting trap.** The old code also scaled the drives by speed
(arm 0.60→1.0, torso 0.55→1.0 with a run blend). Since the anchors already carry
the speed profile, keeping those factors would have double-counted speed (walk
arms would have swung ±9° instead of the measured ±15°). When the blend is live
the hand-tuned speed scaling is switched off; only the stand-still gate
(`walk_drive`) remains, so the arms still settle at a standstill.

**Per-player style, re-based.** Phase 6 gave each player a movement signature by
jittering the constants. Those same factors (±12–16%, clamped ±25%) now multiply
the *human baseline* (`arm_style`, `twist_style`, `lean_style` on the core): a
signature is a deviation from a real human, not from a hand-tuned constant. A
tall heavy lope still lopes — relative to how humans actually move at that speed.

## Old vs new at the four speeds (effective amplitudes)

| Speed | pelvis twist | arm swing | elbow | trunk lean baseline |
| --- | --- | --- | --- | --- |
| 1.27 m/s (walk) | ±0.132 → **±0.202 rad** (7.6°→11.6°) | ±0.48 → **±0.267 rad** | 0.45 → **0.43 rad** | +2.3° → **−4.5°** |
| 2.79 m/s (jog) | ±0.147 → **±0.155 rad** | ±0.525 → **±0.439 rad** | 0.61 → **1.12 rad** | +5.1° → **+0.75°** |
| 4.26 m/s (run) | ±0.200 → **±0.107 rad** (11.4°→6.2°) | ±0.68 → **±0.375 rad** | 1.17 → **1.91 rad** (67°→110°) | +7.8° → **+4.8°** |
| 5.84 m/s (sprint) | ±0.24 → **±0.107 rad** | ±0.8 → **±0.8 rad** (design ramp) | 1.6 → **1.91 rad** | +10.7° → **+9.2°** |

## What deliberately did NOT change

- **Leg angles stay solver-driven.** Knee/hip/ankle flexion emerge from the
  planted-foot IK (feet and pelvis are physics); the CMU curves remain their
  validation reference, which the calibration pass already cross-checked against
  textbook ranges. Swapping them for playback curves would decouple the picture
  from the simulation that touches the ball.
- `swing_time_fast`, `bob_max` cap semantics — the earlier pass documented why
  they differ from CMU medians (flight-phase semantics, solver ceiling vs
  typical value).
- The arm-swing **shape** is still the foot-lag drive (well phase-locked to the
  solver); the measured 101-point arm-pitch curve shapes are available in
  `gait_library.json` for a future pass if the drive shape ever needs replacing.
- The forward-swing damp (×0.82) stays: the captured walk arm-pitch curve is
  biased backward (min −18.7°, max +3.2°), and that dampening matches it.

## Regeneration and tests

```sh
# gait_blend.json from the committed library (matches locomotion.sprint.speed
# from match.json; re-run if either changes):
cd tools/mocap && python3 cmu_gait_reference.py --blend-only

godot --headless --path . --script res://tests/gait_reference.gd
godot --headless --path . --script res://tests/mocap_reference.gd
```

`gait_reference.gd` fails if: the anchors stop ascending, a channel leaves the
human-plausible band, the sprint twist exceeds the run anchor, the arm ramp
misses the legacy value at sprint, a no-data core stops falling back to the
constants, or a live spun core leaves the measured elbow band at walk/sprint.

Full battery green on this pass: gait_reference, mocap_reference,
locomotion_smoke, gait_metrics, movement_styles, match_smoke, match_perf,
plus `tools/check_all.gd` (99 files, 0 errors).

(Note for fresh clones: run `godot --headless --path . --import` once before
`match_smoke` — the `class_name` registry needs the import cache, otherwise
`main.gd` fails to resolve `Kits`.)

## Credit

Same as the calibration pass: "The data used in this project was obtained from
mocap.cs.cmu.edu. The database was created with funding from NSF EIA-0196217."
BVH conversion by B. Hahne (2010). Raw data is not redistributed here —
`gait_blend.json` carries only derived aggregate medians.
