# CMU Mocap Bake: Real Captured Animations on the P90 Character

Date: 2026-12-22
Pass: real CMU motion-capture clips retargeted onto the P90_Character
skeleton and baked as glTF animations. The runtime switch is now active:
CMU clips own forward locomotion and supported strike actions; the procedural
rig remains the fallback for idle, lateral/backward movement, carries,
celebrations, falls and keeper-specific motion.

## What exists now

`models/P90_Character_Runtime/P90_Character_CMU.glb` — the full skinned
P90 character plus four animations on one AnimationPlayer:

| Clip | Source (CMU) | Frames @30 Hz | Speed (game scale) | Bob | Notes |
|---|---|---|---|---|---|
| `cm_walk` | subject 07 trial 04 (007/07_04, frames 99-443) | 87 (2 cycles) | 1.11 m/s | 9.3 cm | cycle 1.450 s |
| `cm_jog` | subject 16 trial 36 (016/16_36, frames 83-177) | 24 (1 cycle) | 3.01 m/s | 10.8 cm | cycle 0.783 s, autocorr r=1.00 |
| `cm_run` | subject 16 trial 45 (016/16_45, frames 56-135) | 20 (1 cycle) | 4.39 m/s | 10.1 cm | loop seam pose-optimized (short clip) |
| `cm_kick` | subject 10 trial 01 (010/10_01, frames 538-682) | 37 | 1.02 m/s entry | 18.7 cm | real soccer kick, peak foot speed ~11 m/s |

All clips are in-place (linear horizontal drift removed, bob kept) and
grounded (lowest foot contact sits on the character's rest ground plane,
Y=0.006). Speeds are measured on the source motion before in-place
conversion; game scale = target leg length 0.9398 m.

## Pipeline (tools/mocap/cmu_retarget.py + retarget_lib.py)

1. **BVH parse** — reuses the parser from the calibration pass
   (cmu_gait_reference.py). The Euler-order ambiguity (Hahne BVH lists
   `Zrot Yrot Xrot`) is resolved per clip by the jerk test: the wrong
   composition explodes the skeleton; the smooth one wins.
2. **Clip selection** — each class has candidates; the tool keeps clips
   whose gait-cycle autocorrelation (left-ankle height) is trustworthy
   (r >= 0.6) and picks the one closest to the class median speed
   (1.27 / 2.79 / 4.26 m/s from data/mocap_ref/gait_library.json).
3. **Windowing** — cycle from autocorrelation; start at a planted-left-foot
   frame; the loop end is then refined by pose-seam matching (hip-relative
   joint positions at end vs start), so even the weak-autocorr run clip
   loops cleanly. The kick window is the right-foot speed peak ±0.5/0.7 s,
   skipping the clip edges (first-frame mocap glitch reads as 38 LL/s).
4. **Retarget** — world-rotation transfer onto the Bip01 rig:
   the BVH bind pose has identity local rotations, so the target joint's
   animated world rotation is `target_rest_world × source_animated_world`
   (bind-delta transfer). Interior joints then get a **swing correction**:
   the bone direction is forced onto the aligned source bone direction,
   which makes limb transfer exact. Clavicles, hands, head, toes keep pure
   bind-delta (no direction anchor / multi-child ambiguity), which keeps
   the shoulder sockets anatomically sane.
5. **Root** — pelvis world position from the source hips (scaled), with
   horizontal drift removed and a ground clamp so the lowest foot contact
   lands on the rest ground plane.
6. **Bake** — 22 joint rotation tracks + 1 pelvis translation track per
   clip, 30 Hz, shortest-arc quaternion continuity, appended as glTF
   accessors inside a copy of P90_Character.glb (existing bufferViews,
   meshes and skins untouched).

## Verification (numbers, not eyeballs)

Re-measured per frame on the retargeted skeleton vs the aligned source:

- **Limb segments (thigh/shank/foot/upper arm/forearm, both sides):
  max error 0.000 deg** on all four clips — the swing correction makes
  limb transfer exact by construction; any nonzero number here means the
  math broke, and the tool hard-fails above 0.5 deg.
- **Torso aggregate (pelvis->neck)**: 1.9-6.1 deg mean, 3.8-7.3 deg max.
  This is a structural approximation, not a bug: the target torso is
  4 bones (Pelvis->Spine->Spine1->Spine2->Neck) vs 3 in the source
  (Hips->LowerBack->Spine->Spine1->Neck1), so bending distributes
  differently along the chain. Gate: mean <= 7, max <= 9.
- **Round-trip**: the written GLB is re-read and FK-compared against the
  in-memory retarget — 0.000 mm on all clips.
- Full numbers: `data/mocap_ref/retarget_report.json` (also pinned by the
  playback test).

## Tests

- `tests/mocap_playback.gd` — headless guard: GLB loads, all four clips
  present, lengths pinned to the bake report (frames-1)/30, >= 20 tracks
  each, full 53-bone rig, and the pose actually advances during playback.
  Run: `godot --headless --path . --script res://tests/mocap_playback.gd`
- `tests/cm_match_smoke.gd` — runtime ownership, speed-band selection,
  all four clip availability, kick playback, procedural hand-back and
  resume. Run: `godot --headless --path . --script res://tests/cm_match_smoke.gd`.
- The bake/retarget and runtime tests are separate: a successful numerical
  bake does not prove the imported GLB exposes every named animation.

## Runtime usage

`scripts/cm_motion_player.gd` — attach under the character root:

```gdscript
# every frame, from your movement code:
$CMMotionPlayer.set_speed(velocity.length())
# on strike:
$CMMotionPlayer.play_kick()   # locomotion resumes automatically
```

Speed bands (walk <= 1.9, jog <= 3.4, else run) align with
data/match.json locomotion states. Each in-place clip is time-scaled every
frame against its measured source speed (walk 1.1134, jog 3.0086, run
4.3855 m/s), so root velocity and foot cadence stay synchronized while
the player remains inside a band. The kick is piecewise time-warped around
the captured foot-speed peak (0.5 s into the source clip) so it lands on
each action's authored contact fraction from `anim_meta.json`; wind-up and
follow-through use separate rates. Crossfade 0.18 s.

## Known limitations / next steps

- ~~The baked clips are **in-place loops**; hooking them to the existing
  match locomotion~~ — done the same day, see
  `cm_runtime_switch_2026-12-22.md`: the clips now drive the match through
  CMMotionPlayer + the `cm_mocap` section in data/match.json.
- Jog torso lean differs ~5 deg from the source (the 4-vs-3-bone spine);
  acceptable at gameplay camera distance. If it reads wrong in play, tune
  the Spine bind delta rather than the data.
- Fingers stay at the rest pose (unmapped, as in every CMU-style retarget
  without finger solve).
- Kick clip speed is measured over the whole window (1.02 m/s entry);
  the strike itself peaks around 11 m/s at the foot.

## License

Animations are derived data from the CMU Graphics Lab Motion Capture
Database (BVH conversion by B. Hahne, 2010; mirror
github.com/una-dinosauria/cmu-mocap). Terms and attribution:
`licenses/CMU_MOCAP.md`. Raw BVH sources stay gitignored under
`tools/mocap/source/` (CMU terms prohibit reselling the dataset directly, including in converted
form; see `licenses/CMU_MOCAP.md`).
