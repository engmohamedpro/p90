# P90_Player_01 — Game Integration Notes (2026-12-11)

How the P90_Character asset became avatar `01` in the match: what the game
expects, what was built, what had to change, and the tests that prove it.
Everything below was executed headless on Godot 4.7.stable (the project's own
engine version); all numbers are from the actual runs.

## 1. The game's avatar contract

The match has no animation clips at all — the pose is rebuilt from the rest
pose every frame by `procedural_locomotion.gd` (gait + leg IK), `pose_rig.gd`
(full-body targets through springs and IK), `action_poses.gd` (per-action
targets) and `ragdoll_body.gd` (falls). An avatar is expected to provide:

| Requirement | Where it comes from |
|---|---|
| Bone names | `Bip01 Pelvis`, `Bip01 Spine/Spine1/Spine2`, `Bip01 Neck/Head`, `Bip01 L/R Clavicle/UpperArm/Forearm/Hand`, `Bip01 L/R Thigh/Calf/Foot/Toe0`, `Bip01 L/R Finger{0..4}` + `{d}1` + `{d}2` |
| Skeleton space (IK and twist math) | +X forward, Y up, −Z left |
| View space (what `view.rotation.y = atan2(face.x, -face.y)` aims) | +Z forward |
| Ankle-height floor in `calibrate_from_rest` | written for cm skeletons at 0.01 scale (see §3) |

Measured with `tests/bone_diag.gd`, the reference avatars (player_02/03:
80 bones, centimetre skeleton under a root node that carries a −90° Y rotation
and a 0.01 scale) face exactly +X in skeleton space and +Z in root space.

## 2. What was built: `models/player_01.glb`

A copy of `P90_Player_01_LOD0.glb` (33,708 tris, 53 bones, metres) with three
changes and nothing else — geometry, weights, UVs, materials and bind matrices
untouched (`Tooling/make_player01_glb.py`, plain Python, byte-reproducible):

1. **Bone rename** — MPFB `game_engine` names → the Bip01 convention above
   (including the legacy `Finger{d}/Finger{d}1/Finger{d}2` finger pattern).
2. **Root bone +90° about Y** — the raw export faces +Z; the motion math needs
   +X forward with −Z left in skeleton space. (−90° would have mirrored the
   body instead of turning it.)
3. **Scene root −90° about Y** — the game aims characters assuming +Z forward
   in view space; player_02's own root node carries exactly this rotation.

The P90 kit (charcoal `#26282E` + champagne gold `#C69E52`, gold number 90 on
the back) is baked into the GLB's own materials, and the team-kit texture pass
in `player_view.gd` (which overrides materials named `body*`) does not match
any of them — verified by the integration test.

## 3. Game-side changes (kept minimal)

| File | Change | Why |
|---|---|---|
| `core/match_session.gd` | Quick-Match roster: home outfield (slots 1–10) get avatar `01` | the generated roster decides bodies |
| `data/roster.json` | demo roster: same change, 10 avatar lines | the match scene's fallback roster |
| `data/match.json` | `anthropometry.avatar_height_m["01"] = 1.854` | stature scaling divides by the avatar's native height |
| `scripts/procedural_locomotion.gd` | ankle floor `maxf(3.0, drop)` → `maxf(0.03 / unit, drop)` (and the toe-fallback `10.0` → `0.1 / unit`) | the 3.0 floor was centimetre skeleton units; on a metres-scaled avatar it put the pelvis 3 m in the air. For legacy avatars `0.03 / 0.01 = 3.0` exactly — zero behaviour change |
| `scripts/pose_rig.gd` | one `var want := …` → `var want: Vector3 = …` | the committed file did not parse at all (see §5) |
| `models/P90_Character/.gdignore` | stop the editor importing the asset folder | source assets, not game resources; also unblocks headless imports (§5) |

## 4. Tests (all executed, exit 0)

- **`tests/bone_diag.gd`** — rest-pose geometry of all three avatars side by
  side: skeleton facing +X and root facing +Z for player_01/02/03 alike.
- **`tests/player01_integration.gd`** — the full `PlayerView` pipeline on
  avatar 01 **and** legacy 02 through idle / walk / jog / sprint / sideways
  shuffle / pass / shot / header / fall (ragdoll) / get-up / celebration, with
  numeric assertions (pelvis-height bands, feet near the ground, facing,
  leg swing, NaN checks, P90 kit intact). Result: `PLAYER01-INTEGRATION-PASS`,
  with the new avatar inside the legacy envelope:

  | phase | pelvis 01 (m) | pelvis 02 (m) | stride 01 | stride 02 |
  |---|---|---|---|---|
  | idle | 0.933–0.943 | 0.845–0.854 | — | — |
  | jog | 0.854–0.913 | 0.781–0.820 | 1.02 m | 0.90 m |
  | sprint | 0.843–0.921 | 0.792–0.835 | 1.09 m | 0.98 m |
  | shot | 0.912–0.968 | 0.830–0.886 | 0.60 m | 0.65 m |
  | header (jump) | up to 1.223 | up to 1.109 | — | — |
  | fall → get-up | 0.093 → 0.981 | 0.036 → 0.891 | — | — |

  (01 stands taller and strides longer because its legs are 0.926 m vs the
  legacy 0.803 m — a body-proportion difference, not a defect; both are scaled
  to the same 1.82 m reference stature by their `avatar_height_m` entries.)
- **`tests/match_smoke.gd`** — boots the real `scenes/match.tscn` headless and
  counts skeletons: **10 × P90 (53 bones) + 13 × legacy (80 bones) = 23**.
- **`tests/gait_metrics.gd`** (pre-existing) — `GAIT-METRICS-PASS`, no
  regression from the ankle-floor change.

## 5. What was actually broken before this commit

1. **The committed game code did not compile.** `scripts/pose_rig.gd` failed
   to parse ("Cannot infer the type of want…"), so `player_view.gd` and
   `main.gd` could not load either. The character validation done for
   commit 32ba502 imported GLBs only (`Tooling/godot_test`) — it never loads
   game scripts, which is why it passed while the game code was broken.
   Any Godot 4.x rejects the line; it was never a version difference.
2. **Headless imports silently produced nothing.** `models/P90_Character/
   P90_Player_01.blend` is first in the import queue, and `godot --headless
   --import` aborts its queue on the missing Blender binary — 0 files
   imported, exit code 0. The `.gdignore` removes the folder from the scan
   (the game consumes only the copy at `models/player_01.glb`), and imports
   now complete with the .blend in place.

## 6. Known limitations (honest list)

1. All ten home outfield players share one baked body and haircut — this
   avatar has no blend shapes (the legacy `muscle/waist/face_slim/hair_crop`
   system cannot vary it), and team-kit texture variants would need kit
   textures painted for MakeHuman UVs. Shirt numbers come from the Label3D.
2. Keepers, the away team and the referee still use the legacy avatars.
3. 33.7 K tris per outfield player (inside the 25–45 K gameplay budget of the
   brief, but ~4× the legacy avatar). A runtime LOD swap to the 15.2 K LOD1
   for distant players is the obvious next optimization.
4. Skin tone / hair colour per player is not applied to this avatar yet (its
   baked skin shows); the `set_skin`/`set_hair` passes skip it safely.

## 7. Reverting

The avatar is data: restore the ten `"avatar"` lines in `data/roster.json`,
the line in `core/match_session.gd::_roster_entry`, and the match is exactly
as before. The other changes (ankle floor, parse fix, .gdignore) are strict
improvements that stand on their own.
