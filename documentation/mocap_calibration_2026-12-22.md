# CMU Motion Capture Calibration Pass — 2026-12-22

## What this is

The procedural locomotion and action systems (phases 0-6) were tuned from
biomechanics literature and in-game measurement. This pass grounds them in
**real captured human motion**: the CMU Graphics Lab Motion Capture Database,
via B. Hahne's 2010 BVH conversion (mirror: github.com/una-dinosauria/cmu-mocap),
parsed and measured by a new tool, with the extracted reference committed as
data so the game's tuning always has a human-derived anchor.

Deliverables:

| File | Content |
| --- | --- |
| `tools/mocap/cmu_gait_reference.py` | downloader-free extractor: BVH parse, FK, contact detection, gait metrics, cycle curves, kick episodes, calibration vs game data |
| `data/mocap_ref/gait_library.json` | per-clip + per-class metrics and 101-point gait-cycle curves for walk (7 clips), jog (6), run (5) |
| `data/mocap_ref/kick_reference.json` | 11 measured soccer kicks (CMU subjects 10-11) |
| `data/mocap_ref/calibration_report.json` | machine-readable game-vs-CMU comparison rows |
| `tests/mocap_reference.gd` | headless guard test for the data (structure, biomechanical plausibility, pinned fix) |

Raw BVH files are **not** committed. CMU permits inclusion in commercial
products but prohibits reselling the dataset directly, including in converted
form. The source files remain local under the gitignored
`tools/mocap/source/`; see `licenses/CMU_MOCAP.md` for the exact terms.

## Source clips

Walk: 02_01, 05_01, 06_01, 07_01, 07_02, 07_03, 07_04 (slow), 08_01.
Jog: 07_12 (brisk), 08_05 (stride), 02_03, 16_35, 16_36, 08_01 (2.0 m/s).
Run: 09_01, 09_05, 16_45, 16_46, 35_17 (3.7-4.9 m/s).
Kicks: 10_01, 10_02, 10_03, 10_05, 10_06, 11_01 (soccer ball kicks).

## The scale caveat (read before using any length)

Hahne's BVH skeleton is a **normalized MotionBuilder rig**: joint rotations are
the real captured human motion, but bone lengths are stylized (legs ~57% of
stature vs ~53% in a real human). Therefore:

- **Timing and angles are used as captured** (cycle, swing, cadence, hip/knee/
  ankle/arm curves, kick timings).
- **All lengths are normalized by leg length** (hip joint -> ankle joint, "LL"),
  which is the same unit the procedural gait uses (`locomotion_core.gd`
  `leg_length` = 0.795 m). `speed_ms_approx` values additionally assume a
  1.75 m actor and are only used to classify walk/jog/run.

Foot contact detection is per-foot adaptive (5th-percentile contact level,
height + horizontal-speed hysteresis): slow CMU walks shuffle with the toe
barely leaving the floor, so a pure height gate under-counts steps. The Hahne
files also prepend a synthetic T-pose as frame 0; it is stripped everywhere.

## Measured human gait (medians)

| Metric | walk | jog | run | unit |
| --- | --- | --- | --- | --- |
| speed (approx) | 1.27 | 2.79 | 4.26 | m/s |
| cadence | 96.3 | 111.9 | 151.0 | steps/min |
| gait cycle | 1.24 | 0.81 | 0.73 | s |
| swing (foot off ground) | 0.55 | 0.61 | 0.58 | s |
| duty factor (stance share) | 0.53 | 0.25 | 0.22 | - |
| step length | 0.82 | 1.24 | 1.54 | LL |
| pelvis height | 1.16 | 1.16 | 1.15 | LL |
| pelvis bob (peak-to-peak) | 0.10 | 0.13 | 0.09 | LL |
| toe clearance (bone, max swing) | 0.146 | 0.20 | 0.42 | LL |
| knee flexion curve (min->max) | 5 -> 67 | 21 -> 81 | 11 -> 105 | deg |
| hip flexion curve | -20 -> 31 | -19 -> 37 | -31 -> 40 | deg |
| elbow flexion (median) | 24.5 | 64.2 | 109.5 | deg |
| trunk lean (median) | -4.5 | 0.8 | 4.8 | deg |
| pelvis yaw peak-to-peak | 23.1 | 17.7 | 12.3 | deg |

Knee curve ranges sit exactly on textbook human values (walk: near-straight
stance limb, ~60-70 deg swing peak; run: >100 deg swing peak with the recovery
leg folding), which cross-validates the FK and the angle conventions.

## Kick reference (n = 11)

| Metric | median |
| --- | --- |
| peak foot speed (follow-through) | 10.7 m/s (6.3-13.3) |
| backswing (slow point -> peak speed) | 0.21 s (0.15-0.28) |
| follow-through (peak -> slow point) | 0.18 s |
| knee flexion, wind-up max | 92 deg (amateur actors; pros reach 120-140) |
| knee flexion at most-extended (best contact proxy) | 34 deg (26-43) |
| hip flexion at most-extended | 49 deg (41-64) |

Caveat: these CMU actors kick gently (amateurs, controlled studio takes). The
game's `max_foot_speed = 24 m/s` targets professional strike speeds, which is a
design choice, not a bug; the CMU band is the *human floor*. Backswing timing
(~0.2 s from deep knee flexion to the strike window) matches the kick clips in
`anim_meta.json` (contact at 0.53-0.58 of the clip).

## Calibration: game vs CMU

Full rows in `data/mocap_ref/calibration_report.json`. Summary:

**In band (CMU-verified):** walk cycle/swing/step-length/speed, jog
cycle/step-length/speed, run cycle/step-length, run elbow flexion
(1.60 rad vs 1.91 rad measured - game slightly conservative, allowed),
pelvis twist amplitude, run foot clearance.

**Changed in this pass:**

- `match.json procedural_locomotion.lift_slow`: **0.04 -> 0.07 m**. The walk
  swing sole clearance was measured at ~0.12 LL sole (~9.5 cm for the game's
  0.795 m leg); 0.04 m was less than half of what a real human's foot does.
  New value = 0.088 LL, inside the measured band [0.065, 0.173]. No test reads
  the old value; the fix is pinned by `tests/mocap_reference.gd`.

**Deliberately not changed (documented divergences):**

- `swing_time_fast = 0.36 s` (jog/run) vs CMU 0.58-0.61 s: the CMU "swing"
  includes the running flight phase; the game's gait is a grounded,
  always-one-foot-planted solver where the swing window must stay shorter than
  the half-cycle or steps overlap. Semantic difference, not an error.
- `bob_max = 0.14 m` (0.176 LL cap) vs CMU run p2p 0.09 LL: it is a ceiling
  for the pelvis drop solver, not a typical value; flagged for a look with the
  in-game debug view, but not tuned blind from a cap-vs-median comparison.
- `arm_swing_amount = 0.8 rad` vs CMU jog/run p2p 0.38-0.50 rad: CMU clips are
  amateur actors at 3.7-4.9 m/s; the game's sprint is 5.84 m/s where elite
  arm swing is markedly larger. No change without a sprint-speed clip.
- `locomotion.sprint.speed = 5.84 m/s` vs CMU max 4.9: the game's top speed is
  an elite-sprint design choice; CMU simply has no faster amateur clip.

## Re-running

```bash
# raw BVH clips go in tools/mocap/source/ (see WALK_CLIPS/RUN_CLIPS/KICK_CLIPS
# lists in the tool; fetched from the una-dinosauria/cmu-mocap mirror)
cd tools/mocap && python3 cmu_gait_reference.py
godot --headless --path . --script res://tests/mocap_reference.gd
```

The extractor prints a per-clip table; `data/mocap_ref/*.json` are regenerated
in place. The `licenses/CMU_MOCAP.md` attribution is shown in-game
(`scripts/hud.gd` credits screen).

## Credit

"The data used in this project was obtained from mocap.cs.cmu.edu. The database
was created with funding from NSF EIA-0196217." BVH conversion by B. Hahne
(2010). Free for research and commercial use; the raw data is not redistributed
in this repository - only derived metrics and curves.
