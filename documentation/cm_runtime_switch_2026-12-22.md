# CMU Runtime Switch: Captured Clips Drive the Match

Date: 2026-12-22
Pass: option 1 of the CMU integration follow-up — the baked CMU clips
(P90_Character_CMU.glb, see cm_mocap_bake_2026-12-22.md) now drive the real
match, not just a test scene. This is the switchover the bake pass deferred.

## What changed

- `data/match.json` gained a `cm_mocap` section (all tuning lives here):

  | Key | Value | Meaning |
  |---|---|---|
  | `enabled` | `true` | match players load P90_Character_CMU.glb |
  | `walk_max_speed` | 1.9 | cm_walk / cm_jog boundary (m/s) |
  | `jog_max_speed` | 3.4 | cm_jog / cm_run boundary |
  | `crossfade_time` | 0.18 | clip-to-clip fade inside the capture |
  | `min_speed` | 0.35 | below this the procedural idle owns the body |
  | `max_side` | 0.6 | sideways share above which the rig owns (shuffle) |
  | `kick_peak_time` | 0.5 | where the captured boot peak sits in cm_kick |
  | `kick_actions` | pass, shot, cross, punt, fake_shot | sim actions that play cm_kick |

- `scripts/cm_motion_player.gd` — rewritten around MANUAL callback mode.
  The AnimationPlayer is stepped from `tick()` at one deterministic point in
  the frame, so the clip is always the base-pose writer and the light layers
  (head tracking, soft joints) apply after it, regardless of tree order.
  New: `play_kick(action_length)` time-scales cm_kick so the clip spans the
  simulation's action window, `suspend()`, `is_kicking()`, phase-matched
  first play (`set_speed(speed, phase)` starts the loop at the gait phase
  the procedural body left, so footfalls continue, not restart).

- `scripts/player_view.gd` — the seam:
  - `cm_mocap` (assigned by main.gd before `setup()`) picks the CMU model
    variant; setup attaches a CMMotionPlayer under the character and fails
    hard if the clips are missing (same contract style as the 53-bone check).
  - `_cm_decide()` runs every frame: the capture owns the body during plain
    forward locomotion and the kick actions; everything else — idle stance,
    sideways/backwards shuffle, celebrations, throw-ins, ball carries, falls
    and ragdolls, keeper work — stays procedural. Idle has hysteresis
    (enter at 0.35 m/s, leave at 0.245) so hovering at walking pace can't
    toggle ownership every other frame.
  - `_cm_layers()` — what runs on top of the capture: soft joints, head
    scale, breathing/cloth/flinch (close LOD only) and head tracking. The
    heavy procedural systems (spring body, athletic tone, dribble posture,
    receive reach, keeper stance, silhouette lifts) stay off — they are
    tuned for the rig's own poses and would fight real capture.
  - Ownership flips reuse the ragdoll capture/blend machinery
    (`RagdollBody.capture()` + `blend()` + the rig's spring `snap()`), so
    both directions dissolve over ~0.3 s instead of popping: procedural →
    clip dissolves from the pose the rig just drew; clip → procedural snaps
    the rig's springs from the captured clip pose. The kick end dissolves
    into locomotion the same way.

- `scripts/main.gd` — assigns `view.cm_mocap` before `view.setup(...)`.

## Strike sync (the numbers)

cm_kick is 1.2 s with the captured boot-speed peak at ~0.5 s. Each sim
action scales the clip to its own length, so the peak lands against the
authored contact:

| Action | Sim length (s) | Contact (s) | Peak lands | Error |
|---|---|---|---|---|
| pass | 0.800 | 0.393 | 0.333 | 60 ms early |
| shot | 1.133 | 0.533 | 0.472 | 61 ms early |
| cross | 1.133 | 0.533 | 0.472 | 61 ms early |
| fake_shot | 0.933 | 0.400 | 0.389 | 11 ms early |
| punt | 1.200 | 0.583 | 0.500 | 83 ms early |

The peak is always early (the clip starts at 0; a seek offset can't move it
later), which reads as the boot arriving at the ball through contact — the
right side to err on. Header, tackle, slide and all keeper saves stay
procedural by design.

## Verification

- `tests/cm_match_smoke.gd` (new): 13 checks — jog/run band selection, the
  captured pose actually advances, cm_kick plays on a shot with the right
  time scale, locomotion resumes after the kick, idle/celebrate/carry hand
  the body back and suspend the player, plain running takes it back again.
  Run: `godot --headless --path . --script res://tests/cm_match_smoke.gd`
- Live-match probe (one-off, not committed): after 180 frames the match
  held 23 CMMotionPlayers — 4x cm_walk, 10x cm_jog, 5x cm_run, 4 suspended
  (idle) — exactly the expected kickoff split.
- Suite after the switch: check_all (102 files, 0 errors), mocap_playback,
  match_smoke (23 P90 skeletons, now the CMU variant), player01_integration
  (base-model contract still holds with cm_mocap off), anatomy_limits,
  locomotion_smoke, gait_metrics, mocap_reference, slow_motion_smoke,
  match_perf — all PASS. e2e_stats fails with a pre-existing SupabaseAuth
  compile error unrelated to this pass (verified on the clean tree).

## Known trade-offs (deliberate, v1)

- Locomotion direction is always "forward": the clips don't know about
  strafing or backpedalling — those fall back to the procedural rig via
  the `max_side` / backwards rules. A blended diagonal-walk set is a later
  pass if it reads wrong in play.
- One kick clip (right-footed) serves every strike; left-footed and
  situational variation (volleys, outside-of-boot) stay procedural.
- Torso spine approximation from the bake (4-vs-3 bone chain) carries
  over; ~2-6 deg mean, documented in the bake pass.
- Toggle for free: set `cm_mocap.enabled = false` in match.json and the
  procedural match returns exactly as it was — nothing else changes.
