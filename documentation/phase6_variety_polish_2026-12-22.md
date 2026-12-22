# Phase 6 report — variety and polish, 2026-12-22

Executed against `main` at `f89b9cc` (Phase 5), committed as `3ff52f0` plus
the loading-response follow-up `6acb6e0`. Verified headless (Godot 4.7.2,
Linux) with the full suite: 17 tests green. No GPU or device numbers.

## Per-player builds and movement styles

Bodies already varied (Phase 1: stature ±, per-position builds). This phase
adds the movement signature so two players are not the same runner under
different skins.

`data/match.json` `movement_style` (all gains in data):

| Knob | Gain | Meaning |
| --- | --- | --- |
| stride_gain | 0.06 | ± stance length and touchdown lead |
| cadence_gain | 0.05 | ± swing time |
| arm_gain | 0.16 | ± arm swing carriage |
| twist_gain | 0.12 | ± pelvis twist |
| bob_gain | 0.10 | ± pelvis bob |
| lean_gain | 0.10 | ± forward lean |
| jitter_gain | 0.5 | the share of each gain that is pure per-player jitter |

`foot_physics.gd _style()` applies it to each player's gait core — the same
core the simulation steps and the view renders, so the signature you see is
the body that touches the ball. Build drives it (tall/heavy → longer stride,
slower cadence, more bob; compact/agile → light quick steps), plus a stable
hash-seeded jitter per player id, plus safety: every multiplier clamped within
25 % of whatever the data tuned (absolute ceilings flattened every stride on
retuned data — the build caught it: all four probe players measured the same
2.844 m stride).

Measured ensemble spread (`tests/movement_styles.gd`): arm swing 11.2 %,
pelvis twist 10.4 %, bob 14.4 %, step length at 5 m/s 0.18 % (cadence/step
stay inside the Phase 2-calibrated human bands on purpose — the visible
signature is the ensemble, not one giant knob).

Determinism: the same seed rebuilds identical styles; substitutes get
re-styled (`refresh_body`).

## Celebrations

Already per-player from Phase 4: four authored styles (wings bank, fist pump,
arms to the sky, low roar) assigned deterministically
(`shape.gd: (id * 7 + score * 3 + clock) % 4`) with the planted-boot 180°
pivot. No change needed; documented here because the plan lists it.

## Facial expression — not feasible without an asset change

The plan's rule: if the project contradicts the plan, trust the project and
say so. The P90_Character skeleton is 53 bones, all body (Bip01 Spine/Neck/
Head/limbs/fingers/toes) — no face, eye, jaw or blendshape channels exist in
the runtime GLB. Head tracking, shoulder scans, breathing, sweat and the
tired hunch are already in (Phases 2–3, player_view). Real facial expression
requires re-exporting the model with face bones or morph targets — an asset
pipeline decision for the owner, not a code patch. Not faked with eyelash
mesh scaling; that reads as a glitch.

## Fatigue on show

Already shipped by earlier passes: breathing rate/depth scale with effort
and fitness, sweat sheen past a threshold, hands-on-hips breather when
winded, sprint crouch, tired hunch; the reaction system now also slows every
reflex by up to +35 % at the fatigue cap (Phase 5).

## Exit: 22-player frame budget

`tests/match_perf.gd` (new, PASS): with all 22 players + referee and the feet
system live, one 30 Hz simulation tick costs **1.78 ms average, 6.66 ms worst
sampled** against a 33.3 ms budget (headless CPU, this box). That leaves the
view the rest of the frame; the GPU half (22 skinned bodies, grass, crowd)
must be measured on the target device — on-device numbers are the standing
gap in every phase report, and this one is no different.

## The Phase 2 open item, closed on the way

The loading-response pass (walk pelvis oscillation 77 mm → human 45–50 mm):
at heel strike the ankle rides high on a dorsiflexed boot and the sole rolls
flat over 0.16 s; the effective ankle lift (`heel_strike_rise`, 0.029 m) is
data-tuned into the pelvis reach ceiling exactly where the double-support dip
bottomed out. Measured walk peak-to-peak: **76.3 → 46.6 mm**. The
weight-transfer ceiling-ramp variant from the same Phase 2 design was
prototyped and dropped — interacting with the pelvis reach filter it broke
step timing (a fresh plant lifted after two ticks and the pelvis crashed
0.22 m); the dorsiflexion model alone reaches the target. gait_metrics still
shows only its two pre-existing cadence-CV warnings.

Also closed here: the Phase 4 finding (gait `pelvis_yaw` computed from foot
lag during planted kicks) — the stride twist is now filtered to zero while
`kick_foot` is set so the pose channels own the strike pelvis.

## Not claimed

- On-device: frame rate with 22 players + grass + crowd on the phone, the
  visual read of the movement signatures at broadcast camera distance, and
  the keeper set stance silhouette. These need a phone run.
- Style gains are first-pass numbers from geometry, not from video reference
  of specific player archetypes. Tuning them is data-only now.

## Questions for the owner

1. Face rig: want the MPFB2 re-export with face bones/morphs (a pipeline
   task, then a small view system), or is head/eye behaviour enough?
2. The style jitter is currently identity-seeded, so a given shirt always
   moves the same way in a given match — replays stay identical. Acceptable?
3. Motion capture (the plan's standing offer): limits and styles now make the
   bodies honest; the audit doc's standing recommendation stands — the
   licensed Animo pack remains the highest-leverage next buy if you want
   broadcast-grade skill motion.
