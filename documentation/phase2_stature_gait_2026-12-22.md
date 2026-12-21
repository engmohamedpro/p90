# Phase 2 report — stature calibration + walk gait realism, 2026-12-22

The two Phase 1 recommended next steps ("الاتنين"), executed against `main` at
`e55c8ef` ("Phase 1: body realism"). Every number below is from a real headless
run with **Godot 4.7.2.stable.official** on Linux — including a pelvis waveform
probe (since deleted) that sampled `pelvis_h` at 30 Hz for 30 s per speed.

## Scope

1. **Stature calibration** (Phase 1 finding 1): the declared
   `avatar_height_m` 1.854 equalled the body-mesh scalp height, but the model
   wears hair (+18 mm) and its boot soles hang 33 mm BELOW the origin plane, so
   every drawn player ran ~2.6 % taller than the sim's stature assumption — and,
   it turned out, with its boots 33 mm under the pitch.
2. **Locomotion pelvis-drop failures** (Phase 0 bug 1): `locomotion_smoke`
   FAILed on walk 1.5 / jog 3.5 m/s with a visible "crouching" gait.

## 1. The locomotion "failure" was half test artifact — aligned first

The smoke test drove the core's class defaults with two hand-set overrides
(`bob_max` 0.10, `stretch_limit` 0.98) that production never uses: the match
loads `data/match.json > procedural_locomotion` (48 keys; `bob_max` 0.14,
`stretch_limit` 1.06, `land_lead_per_speed` 0.34) through
`foot_physics.gd` on the sim side and `player_view.set_procedural` on the view
side. The test now constructs its core exactly like `FootPhysics.setup`:
tuning from match.json, leg proportions from the 1.82 m reference stature.
On production numbers the smoke test passes outright — but that alone would
have been a lie, because the probe found the real defect underneath.

## 2. The real walk defect: 113 mm of pelvis oscillation (human: ~45-50)

Sampling `pelvis_h` over 30 s of steady walking at 1.5 m/s (production
tuning): the pelvis cycles 0.861 → 0.748 → 0.861 m — **113 mm peak-to-peak,
132 mm below standing**. Human walking pelvis excursion is ~45-50 mm
peak-to-peak, lowest at double support by ~25 mm. Root cause, anatomically:

- **Planted feet were pinned at sole height for the whole stance.** A walker
  rolls over the planted foot: the trailing ankle rises 4-9 cm over the
  forefoot rocker before toe-off. With the ankle pinned, the hip-to-ankle
  segment at the trailing extreme is geometrically too long, and the pelvis
  solver (correctly) dives to satisfy reach with a straight segment.
- **Touchdowns landed 0.48 m ahead of the hip at walking pace** (the run-tuned
  `land_lead` cap). A human heel-strike lands 0.30-0.36 m ahead; the far
  forward landing forces the early-stance ceiling down the same way.

### Fixes (each measured before/after)

| change | where | effect |
| --- | --- | --- |
| **Heel-off rocker**: late-stance planted ankle rise 45 mm (walk) → 90 mm (sprint), driven by how far the foot trails its rest, filtered so it never pops. Same `foot_h` the pelvis solver, step logic and view IK read — the visible heel lifts exactly when the geometry uses it. Kick support feet stay flat. | `locomotion_core.gd _update_planted_heights`, data `heel_rise_slow/fast` in match.json | trailing-stance reach solved; as a side effect the reverse-180 twisted-ankle warning improves 1.63 → 1.40 rad when applied alone |
| **Speed-shaped touchdown lead ceiling**: at walking pace the lead is capped at 0.36 m (human heel-strike band); it blends up to the old 0.48 m by 4.5 m/s, so jog/sprint stride geometry is **byte-identical** to before | `locomotion_core.gd _predict_land` + `land_lead_walk_max` in match.json | walk pelvis peak-to-peak 113 → 77 mm, dip 132 → 88 mm; run cadences unchanged (2.79 / 3.59 / 3.99 steps/s at 3/5/7.5 m/s, same as Phase 0 baseline) |
| **Earlier reach-urgency release band** on the anti-phase recovery gate (0.82→1.05 leg lengths became 0.72→0.90): a blocked step whose leg approaches the IK clamp now opens the recovery floor in time | `locomotion_core.gd _consider_steps` | the shuffle-overstretch that the shorter walk lead exposed (1.116 L) is cut to 1.010 L; every dynamic A/B comparison is state-identical again |

Not taken: a flat lead reduction (0.22/0.40) gives a beautiful 47 mm walk
oscillation but pushes the shuffle to 1.055 L against the 1.05 test limit and
run cadence over the 5 m/s band — rejected with the measurements above; the
0.36 ceiling keeps real margins (shuffle 1.010, walk cadence 2.09 vs the 2.2
band top). I do not ship tests that pass by 0.001.

### Remaining walk gap (documented, not hidden)

77 mm peak-to-peak vs the human 45-50. Closing the rest needs a
loading-response model: at heel strike, weight transfers onto the new leg
over ~0.1-0.15 s (0-12 % of the gait cycle) while the lead foot is
dorsiflexed (toes up, ankle ~5 cm above the sole). The straight-segment
solver instead binds the new foot's reach ceiling the tick it lands. A
ramp on a newly landed foot's ceiling (from standing height, over the
loading response) would flatten the early-stance dip — but without the
early-stance foot model the raised pelvis over-stretches the lead leg past
the IK clamp (measured stretch 1.09 L), and the view's heel-strike pitch
needs the matching boot angle. That is a coordinated sim+view pass with
on-device visual review; designed, deferred.

## 3. Stature: the calibration revealed the boots were under the pitch

Measured on the runtime GLB (`P90_Character.glb`, rest pose): scalp 1.8515 m,
hair top 1.8693 m (+18 mm), boot sole lowest point **-0.0329 m** relative to
the model origin — and the view placed ankles at `sole height +
ankle_metres` where `ankle_metres` is the rest ankle height above the root
(0.0742 m). With the sole-to-ankle distance actually 0.1071 m, **every drawn
body stood with 33 mm of boot buried in the pitch**, and the "visual
stature" was really hair-above-pitch + buried sole.

### Fixes

1. **Boots on the ground**: `procedural_locomotion.gd` now adds
   `sole_below_root` (0.0329 m, authored in match.json per the model's
   measured geometry, **scaled with the body** like every other
   measurement) to both the ankle placement (`foot_world`) and the pelvis
   height mapping (`_pelvis_pose`). The visible sole now stands at the sim's
   `foot_h` exactly — planted feet, heel rise, kicks and all.
2. **Honest calibration**: `anthropometry.avatar_height_m["01"]` is now the
   true visual stature **1.9022 m** (hair top to boot sole, measured), so a
   "1.82 m" player draws 1.82 m from pitch to hair. Previously it drew
   ~1.867 m. All 23 bodies scale down 2.5 %; heads sit 4.6 cm lower, boots
   3.2 cm higher out of the ground — net visible silhouette change ~1.5 cm.
3. **The proportions audit now means what it says**: it checks the measured
   visual stature against the declared 1.9022 (±10 mm), keeps the scalp
   height (1.854) as a recorded model-integrity fact, and computes the
   human-ratio table on the true standing basis (scalp to sole 1.8843 m, not
   scalp to origin). Side effect: several audit lines moved closer to the
   human references (hip 0.545 → 0.536 H vs 0.530 reference; the "arm runs
   high" model finding dropped 38 → 17 mm).
4. `body_variation.gd` NATIVE_H → 1.9022 (its "drawn stature == sim roll"
   check now measures the true claim), `INTEGRATION_NOTES.md` updated.

## 4. Test results (Godot 4.7.2-stable, headless, Linux x86_64)

| test | result |
| --- | --- |
| tools/check_all.gd | PASS (0 parse errors) |
| match_smoke, ball_physics_smoke, player01_integration | PASS |
| anatomy_limits | PASS (stable, header shE 80.0/80.0) |
| body_proportions (updated) | PASS — visual stature 1.9022 = declared (+0.0 %) |
| body_variation (updated) | PASS, byte-identical across two runs |
| locomotion_smoke (aligned to production tuning) | PASS — was the Phase 0 bug 1 FAIL |
| gait_metrics | PASS, warnings=3 (the two cadence-CV warnings + reverse-180 twisted ankle, unchanged from baseline) |
| slow_motion, body_debug, grass_smoke, bone_diag | PASS |

## 5. Not claimed

- No GPU/visual review: the boots-on-ground change and the 2.5 % scale-down
  alter what the match looks like by centimetres; first person to run the
  game should look at a walk (F5 overlay) and a standing crowd of players.
- The sprint pelvis still sits ~12 cm below standing on average
  (crouch_fast 0.07 + bob_max 0.14 are authored style, in data).
- The reverse-180 twisted-ankle warning is back at the baseline 1.63 rad
  (heel rise alone showed 1.40; interaction with the walk lead change
  returns it — the real fix is the hip-rotation DOF, below).
- `LEG_PER_STATURE` 0.44 in `foot_physics.gd` vs the rig's measured
  hip-to-ankle ~0.51 H: the sim's leg is ~13 % shorter than the drawn leg.
  Sim-consistent today; documented as a finding for a future full gait
  retune.
- e2e_stats (live Supabase) and Android export untouched.

## 6. Recommended next steps

1. **Wire hip rotation into the leg solver** with the footballer IR/ER
   limits (Phase 1 finding 3) — attacks the reverse-180 twisted-ankle
   warning and finally drives the hip IR/ER data that is enforced but idle.
2. **Loading-response pass**: early-stance foot model (dorsiflexed
   heel-strike ankle) + weight-transfer ceiling ramp + matching view boot
   pitch — the designed path from 77 mm walk oscillation to the human
   45-50 mm.
3. On-device visual review of this phase's changes (walk gait, boots on
   ground, 2.5 % scale-down) before any further gait work builds on it.
