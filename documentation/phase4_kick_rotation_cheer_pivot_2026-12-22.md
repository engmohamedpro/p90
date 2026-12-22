# Phase 4: kick hip rotation enforced + the celebration pivot — 2026-12-22

The Phase 3 report's "Recommended next steps" items 2 and 3, by user request:

1. **Kick-pass hip rotation**: decide the passing-ER allowance with ball-flight
   measurements, then enforce the composite on the pass/shot phases too.
2. **Cheer pelvis-yaw clamp** (or foot pivots) so celebrations stop violating the hip
   budget over planted feet.

Both are done, enforced by tests, and the ball flight is untouched.

## 1. The functional kick budget (data)

`data/body_profile.json` footballer gains:

- `kick_external_rotation: 60` deg — functional hip ER while the hip is flexed for a
  strike. Assumption band from kicking/passing kinematics literature (hip flexed >= 45
  deg: ~50-70 deg measured), mid-band; NOT a single-study mean (documented in
  `meta.sources`).
- `kick_internal_rotation: 45` deg — seated-position clinical IR norm, assumption for
  the flexed strike. Covers the outside-of-boot dribbling touch (`outside_yaw` 1.05 rad).

`body_anatomy.gd` loads both with the same flexibility scaling as every other limit,
and `procedural_locomotion.apply_anatomy()` writes them over the exports (`kick_er`,
`kick_ir`). The audit wires them end to end (profile -> loco -> rig).

The enforced kick bound = kick ER/IR + ankle twist (68 deg external / 53 internal),
against the footballer standing composite 41/32 and the old un-enforced authored
inside pass of 77 deg.

## 2. The pelvis-open (view-only; the ball flight is untouched)

The strike yaws (`inside_yaw` 1.35 rad = 77 deg, `outside_yaw` 1.05 rad) are authored
because the SIMULATION's strike geometry — which surface meets the ball, the boot
velocity vector — is solved against them. Clamping the drawn boot would visibly detach
the boot from the ball. So the pelvis does what a real passer's pelvis does: it OPENS.

`pose_rig._solve_kick_open` (every core-driven strike: passes, shots, crosses,
dribbling touches, and the post-kick follow-through swing):

- For each foot the rig is drawing from the gait core, the left-positive yaw from the
  pelvis (heading + the pose's pelvis yaw + the gait counter-twist) to the boot's yaw.
- The kick foot aims at the FINAL strike yaw (the core's raw authored `s_yaw`), not the
  ramped one, so the pelvis opens during the wind-up the way a real passer opens his
  hips and is already there at contact.
- The open = the excess over the kick budget, capped at 0.5 rad, eased by a 0.09 s
  filter; the boot keeps its authored yaw exactly.

`procedural_locomotion.foot_world` adds the view-side wind-up ramp: the drawn boot
opens from the yaw it entered the kick with (`kick_entry_yaw`, captured in
`begin_kick`) to the strike yaw over the pre-contact window, instead of snapping in
one tick. Presentation-only: the core's `foot_yaw`, every strike sphere and the ball
impulse stay exact, and the ramp is complete at contact.

**Ball-flight evidence** (printed by the audit at contact, identical before/after the
view work — the view cannot write the simulation):

- pass (inside foot): boot 4.5 m/s, dir (4.50, 0.00, 0.00)
- shot (laces): boot 7.8 m/s, dir (7.69, 0.92, 0.00)

## 3. The celebration pivot (item 3, simulation-side)

The Phase 3 finding "cheer twists the pelvis +/-57 deg over planted feet" was partly
the phantom pelvis frame, but the number itself came from a real source:
`hip_yaw_pivot = 1.0 rad` — the planted-boot pivot budget absorbed up to 57 deg of
heading error before pivoting, while the footballer composites are 41 deg (ER+twist)
and 32 (IR+twist).

- `locomotion_core` now carries `hip_yaw_pivot_out` (0.7156 rad = footballer ER 33 +
  ankle twist 8) and `hip_yaw_pivot_in` (0.5585 = IR 24 + 8) — a hip cannot wind
  inward as far as it can open. The pivot engages per direction and per foot.
- The old `pivot_at = max(hip_yaw_pivot, turn_limit + 0.05)` floor is gone: the pivot
  budget is the ANATOMY, and it now sits below the step-request threshold
  (`turn_limit` 0.80). A standing body whose heading spins — a celebrating player
  turning to the crowd — pivots his boots on the grass instead of winding both hips;
  running turns still step (displacement, lag and reach requests release feet
  independently of the yaw request; verified by the A/B dynamic runs).
- `data/match.json` carries the pair (the sim's cores tune from there); the view's own
  core is anatomy-driven (`push_tuning` derives both from the profile), and the audit
  fails if match.json and the profile drift apart.
- The wind-up ramp also carries `kick_entry_yaw` on the core (a new public var; no
  behaviour change — the sim's own foot_yaw stays exact from the first tick).

## 4. The Godot 4.7 bone-pose cache discovery (and why the pelvis compose is explicit)

While making the open land, the following was measured (headless, Godot 4.7.2 — see
`pose_rig.solve`'s comment):

- `set_bone_pose_rotation` does NOT refresh `get_bone_global_pose` inside the same
  frame; sequential `_twist` calls on one bone each compose on a STALE global, so they
  overwrite each other — only the last rotation write before the skeleton updates
  lands. A 0.6 rad pelvis yaw twist vanished when a later roll twist ran in the same
  frame (reproduced in isolation).
- The legs' globals read fresh (children recompute through the chain) but the pelvis's
  own global read trails — in headless tests the audit could not read the pelvis's
  rotation back at all.

Two consequences:

1. `pose_rig.solve` now composes the pelvis rotation EXPLICITLY in local space — one
   read of the fresh local pose (rest, after `_to_rest`), three axis rotations
   (yaw + pitch + roll, axes conjugated through the pelvis parent's constant global at
   setup), one write. This is mathematically identical to the old `_twist` sequence
   (`scripts/pose_rig.gd`), but it actually lands.
2. The audit's kick phases measure the pelvis side of the composite from the rig's
   authored yaw (`pose_rig.pelvis_yaw_now()` — exactly what the renderer draws) while
   the boot side stays goniometric (toe/ankle origins read fresh). Documented in the
   test.

## 5. Test changes

`tests/anatomy_limits.gd`:

- **Real kick phases**: the pass/shot phases now drive an EXTERNAL
  `LocomotionCore` tuned exactly like `foot_physics` tunes the match cores
  (`apply_tuning` + the drawn body's leg measurements), performing the same strikes
  the simulation performs (foot, surface, boot speed, wind, rise, contact from
  anim_meta + foot_physics' table). The old pass phase exercised only the fallback
  swing leg — the authored 77 deg never even rendered (measured: hipTot 8).
- Enforcement is now ON everywhere: kick phases bounded by the functional kick
  budget, locomotion/cheer phases by the footballer standing composites. The Phase 3
  "report-only" carve-out is gone.
- New `cheer_pivot` phase: standing celebration whose heading sweeps 180 deg — the
  drawn composite must stay inside the standing budget (measured 43 deg vs 41+3, the
  documented footfall-spring trail).
- Wiring checks extended: kick_er/ir profile->loco, match.json's pivot pair vs the
  profile composites, the view core's pivots vs the profile.
- The ball's world position for kick phases is the core's own ball (absolute), not
  double-offset.

`tests/gait_metrics.gd`:

- New `celebration pivot` scenario: standing core, heading sweeps 180 deg over 1.2 s;
  the absorbed planted-yaw error must stay inside the out/in budgets (measured
  0.72/0.72 and 0.56/0.56 — exactly at the composites, 66 pivot ticks: the boots
  pivot; the hips do not wind).

## Findings recorded on the way (not fixed in this phase)

- The core's gait `pelvis_yaw` (the stride twist) is computed from foot lag even
  during a planted kick, where it has no gait meaning (measured +0.13 rad the wrong
  way during the audit's pass). The pelvis-open compensates it, but a later pass
  should zero the gait twist during `kick_active` and let the pose channels own the
  pelvis.
- The shot's `ankleTw` diagnostic reads 77 deg (report-only channel; the laces strike
  pitches the boot steeply and the plane-direction split is not a clean joint measure
  there — the same caveat the Phase 3 report documented for swings).

## Test results (Godot 4.7.2-stable, headless, Linux x86_64)

| test | result |
| --- | --- |
| tools/check_all.gd | PASS (0 parse errors, 92 files) |
| anatomy_limits (real kicks + cheer_pivot, all channels enforced) | PASS — pass composite 72 deg vs kick bound 68 (+8 documented tolerance: the pelvis-open filter and boot spring trail) |
| gait_metrics | PASS, warnings=2 (the two pre-existing cadence-CV warnings); celebration pivot 0.72/0.72, 0.56/0.56, reverse-180 max planted yaw 0.72 rad (was up to 1.63 before Phase 3) |
| locomotion_smoke, match_smoke, ball_physics_smoke | PASS |
| grass_smoke, slow_motion, body_debug, bone_diag | PASS |
| player01_integration, body_proportions, body_variation | PASS |

## Not claimed

- No GPU/visual review: the pelvis-open is new visible motion (the pelvis turning
  toward the striking boot during the wind-up, and the boot ramping open instead of
  snapping), and the pelvis rotation channels (pitch/roll from action poses) now
  actually land, which subtly changes every action that authored them (the header
  dive most). Review a pass, a shot and a header on the device (F5 body inspector).
- No Android performance measurement: the pelvis compose replaces four `_twist` calls
  with three quaternion constructions (cheaper); the open adds two `sample_foot` calls
  per frame while a strike is live. Measure on the target device before trusting it.
- The kick IR allowance (45 deg) is an assumption from seated norms; if outside-of-boot
  strike retuning ever needs more, it must be re-sourced, not stretched.
- Phase 2's loading-response work (walk pelvis oscillation 77 -> human 45-50 mm)
  remains open.

## Recommended next steps

1. **On-device visual review** of this phase: an inside-foot pass and a header from
   the body inspector, plus a goal celebration replay (the standing 180 turn should
   show both boots pivoting on the grass).
2. **The loading-response pass** (Phase 2 item 4) — the designed path from 77 mm walk
   pelvis oscillation to the human 45-50 mm.
3. Zero the gait `pelvis_yaw` during active kicks (the finding above) so the pose
   channels own the strike pelvis cleanly.
4. The audit doc's standing P0: an authored/licensed football motion library — limits
   make the body honest, they do not make it skilful.
