# Phase 3 report — hip rotation wired into the legs, 2026-12-22

Phase 2's recommended next step 1, executed against `main` at `50339ce` ("Phase 2:
stature calibration + walk gait realism"). Every number below is from a real headless
run with **Godot 4.7.2.stable.official** on Linux.

## Scope

1. The gait_metrics **reverse-180 twisted-ankle warning** (Phase 2 finding: a planted
   foot stayed 1.63 rad — 93 deg — off the body heading while the anti-phase gate
   blocked its step).
2. The hip internal/external rotation data in `data/body_profile.json` (footballer IR
   24 / ER 33 deg, Figueroa-Mayordomo 2026) was stored but "enforced but idle" —
   nothing consumed it.

## What was built

### 1. The simulation: a planted boot PIVOTS instead of twisting the ankle

`locomotion_core.gd` gains `_update_planted_yaw()`: once a planted foot's yaw error
against the heading exceeds `hip_yaw_pivot` (new tuning, default 1.0 rad = the
footballer IR+ER budget), the boot pivots on the grass toward the heading at a bounded
`pivot_rate` (10 rad/s). This is what a player actually does in a spin turn — a
forefoot or heel pivot — instead of an anatomically impossible ankle twist. Two
safety properties, both measured:

- **The step is still requested.** The pivot budget is floored above `turn_limit`
  (`pivot_at = max(hip_yaw_pivot, turn_limit + 0.05)`), so the capped error (1.0 rad)
  keeps triggering the step request; the pivot only protects the joint during the
  blocked window. No foot can pirouette in place indefinitely.
- **Kicks never pivot.** While `kick_foot >= 0` the plant beside the ball stays where
  `begin_kick` put it; the strike geometry depends on it.

Measured (gait_metrics, reverse-180 at 4 m/s): max planted-foot yaw
**1.63 → 1.00 rad**, the twisted-ankle warning is gone (failures 0, warnings 3 → 2,
only the pre-existing cadence-CV warnings remain). Every dynamic A/B comparison is
state-identical again, and the cadence/cadence-CV numbers of every steady scenario
are unchanged (the pivot never engages below turn_limit).

### 2. The picture: a real hip rotation DOF in the leg solver

`procedural_locomotion.gd`'s `_leg_to()` previously bent the knee in a plane pinned
65 % to the body's forward — the boot's yaw went to the foot bone regardless, and the
difference read as ankle twist. The solve now mirrors the anatomy chain:

- **The pelvis's anatomical forward** (the pose-delta frame `pose * rest^-1`, the same
  frame `_limit_hip` uses) replaces the skeleton X as the pole's reference.
- **Hip rotation carries the boot's yaw**: the leg plane (the knee pole) rotates by the
  clamped IR/ER; the visible boot may only lead that plane by the ankle's transverse
  play (`ankle_twist`, 8 deg).
- The **kick foot keeps the authored surface yaw** (`fw_kick`): the strike geometry is
  solved against `inside_yaw`/`outside_yaw`, so the kicking boot must render exactly
  what the simulation aims — a clamp there would visibly detach the ball contact from
  the boot.

The audit caught a real bug in the first version: using the pelvis BONE's own X axis
as "pelvis forward" tilted both leg planes by the bone's authored rest rotation
(read as ~50 deg of phantom hip rotation during idle and cheer). The fix — the
pose-delta frame — is documented in the code.

### 3. Data

- `data/match.json` → `procedural_locomotion`: `hip_yaw_pivot` 1.0, `pivot_rate` 10.0
  (documented in `body_profile.json`: keep in sync with the footballer values).
- `data/body_profile.json`: new `ankle.twist` 8 deg (the transverse play of the
  ankle/subtalar complex — a working convention, not a cited mean); hip rotation
  comment updated (the values now drive the leg solver and the pivot budget); hip
  adduction allowance 15 → 20 with the reason re-cited to the in-game measurement
  (sprint turn: 41 deg of femur adduction with the pelvis-drop layers on top).
- `body_anatomy.gd`: the baked fallback gains `ankle.twist` 8.
- `procedural_locomotion.gd` wires it all through `apply_anatomy()` (per-body
  flexibility scales the hip rotation and twist limits like every other joint).

### 4. The audit: new channels + a reverse-180 pose phase

`tests/anatomy_limits.gd` gains:

- **Enforced (locomotion poses): the boot-yaw composite** — the visible boot's yaw
  against the pelvis's anatomical forward must stay inside hip rotation + ankle twist
  (ER 33 + 8 = 41 deg outward, IR 24 + 8 = 32 inward, per side). This is the quantity
  the solver constructs and the only clean goniometric measure: a boot pitched near
  the vertical is skipped (its yaw is undefined), and the split between hip and ankle
  is reported as a diagnostic only, because during swing reaches the leg plane's
  knee-deviation direction couples with the leg's abduction tilt and is not a clean
  joint measure (measured swings of 40+ deg in single ticks — documented in the test).
- **Report-only (kick and cheer actions)**: the pass/shot kicks hold their authored
  surface yaw (see findings), and the cheer pose twists the pelvis over planted feet
  beyond the hip budget (pre-existing; now a recorded finding).
- **A "reverse" phase**: run along the heading, then spin it 180 deg under the body —
  the pose-side twin of gait_metrics' reverse-180.
- Two tolerance shares are documented in the test: the composite and the hip->ankle
  elevation are measured AFTER the footfall and pelvis-dip springs, which trail/adduct
  a few degrees past the solver's own clamp (measured 5-6 deg; one swing tick 17).

Worst measured at pass (deg, vs limit): knee 122/145, hipF 102/132, hipAbd 49/44+8,
hip rotation composite 46/41+8 (turn/reverse), ankleD 26/25, elbow 128/145,
shE 80/85, spineF 28/90, spineYaw 35/35, neckYaw 47/80.

## Findings recorded on the way (not fixed in this phase)

- **The Bip01 pelvis bone's frame is authored tilted** (~30-50 deg in yaw). Any code
  that treats a pelvis/thigh bone's local axes as anatomical will measure or apply a
  phantom rotation. The pose-delta frame is the correct reference everywhere.
- **The bind pose's axial convention differs from the solver's leg-plane convention**
  by a large constant (~57 deg measured). It is invisible in the rendered body (the
  thigh/calf meshes are near-cylindrical and the boot is posed independently), but it
  makes any bone-frame-based twist measurement meaningless — the audit now measures
  joint channels from the solved geometry instead.
- **The cheer pose twists the pelvis ±57 deg over planted feet** (both hips beyond the
  footballer budget, alternating). Real players pivot the feet; the cheer channels
  need a clamp or a pivot. Report-only until authored content is revised.
- **The inside-foot pass presents the boot at 77 deg** (`inside_yaw` 1.35 rad) to the
  swing direction, while the footballer hip ER is 33 deg. The kick legs keep the
  authored yaw for geometric honesty (the strike sphere is solved against it); a
  future pass needs a functional passing-ER allowance (hip flexed, ~50-70 deg measured
  in passing studies) and/or a `inside_yaw` retune — with ball-flight measurements,
  not unilaterally.

## Test results (Godot 4.7.2-stable, headless, Linux x86_64)

| test | result |
| --- | --- |
| tools/check_all.gd | PASS (0 parse errors, 92 files) |
| gait_metrics | PASS, warnings=2 (twisted-ankle warning gone; the two pre-existing cadence-CV warnings remain) |
| anatomy_limits (extended) | PASS — includes the reverse phase and the hip-rotation composite |
| locomotion_smoke, match_smoke, ball_physics_smoke | PASS |
| player01_integration, body_proportions, body_variation | PASS |
| slow_motion, body_debug, grass_smoke, bone_diag | PASS |

## Not claimed

- No GPU/visual review: the knee now follows the hip rotation (the pole change touches
  every gait, though in steady running e is small and the plane barely moves) and the
  planted-boot pivot during hard turns is new visible motion. Review a reverse-180
  and a sprint turn on the device (F5 body inspector) before building on it.
- No Android performance measurement: the solver adds a handful of trig ops per leg
  per frame and one `get_bone_global_pose` per solve; the pivot is a per-planted-foot
  clamp at 30 Hz. Measure on the target device before trusting it.
- Kick and cheer poses keep their authored yaws (findings above); their hip-rotation
  enforcement is the next pass.
- Phase 2's loading-response work (walk pelvis oscillation 77 → human 45-50 mm) is
  still open; this phase did not touch it.

## Recommended next steps

1. **On-device visual review** of this phase (turn/reverse pivots, knee-follow at
   steady gait) before any further gait work builds on it.
2. **Kick-pass hip rotation**: decide the passing-ER allowance with ball-flight
   measurements, then enforce the composite on the pass/shot phases too.
3. **Cheer pelvis-yaw clamp** (or foot pivots) so celebrations stop violating the
   hip budget over planted feet.
4. **The loading-response pass** (Phase 2 item 2) — the designed path from 77 mm walk
   oscillation to the human 45-50 mm.
5. The audit doc's standing P0: an authored/licensed football motion library — limits
   make the body honest, they do not make it skilful.
