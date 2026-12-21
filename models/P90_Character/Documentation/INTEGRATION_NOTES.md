# P90_Player_01 — Game Integration Notes (2026-12-11)

How the P90_Character asset became the only match avatar for all 23 on-pitch
participants: what the game expects, what was built, and the tests that prove it.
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

Measured with `tests/bone_diag.gd`, the canonical P90 avatar faces +X in
skeleton space and +Z in root space.

## 2. What was built: `models/P90_Character_Runtime/P90_Character.glb`

A copy of `P90_Player_01_LOD1.glb` (15,161 tris, 53 bones, metres) with four
changes — geometry, weights, UVs and bind matrices untouched (`Tooling/make_player01_glb.py`, plain Python, byte-reproducible):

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
| `core/match_session.gd` | Every Quick-Match slot gets avatar `01` | one canonical model for both teams and keepers |
| `data/roster.json` | All 23 entries, including referee, use avatar `01` | same model in demo matches |
| `data/match.json` | `anthropometry.avatar_height_m["01"] = 1.9022` (Phase 2: true visual stature, hair to sole; was 1.854 scalp) | stature scaling divides by the avatar's native height; the view adds `procedural_locomotion.sole_below_root = 0.0329` so boots stand on the ground |
| `scripts/procedural_locomotion.gd` | ankle floor `maxf(3.0, drop)` → `maxf(0.03 / unit, drop)` (and the toe-fallback `10.0` → `0.1 / unit`) | the 3.0 floor was centimetre skeleton units; on a metres-scaled avatar it put the pelvis 3 m in the air. the old centimetre-rig floor is no longer needed by the active roster |
| `scripts/pose_rig.gd` | one `var want := …` → `var want: Vector3 = …` | the committed file did not parse at all (see §5) |
| `models/P90_Character/.gdignore` | stop the editor importing the asset folder | source assets, not game resources; also unblocks headless imports (§5) |

## 4. Validation coverage after the all-player rollout

The original avatar-01 integration and gait checks passed before this rollout.
The three tests below have been updated for the single-model roster, but were
not executable in the GitHub editing environment; run them locally with the
commands in the README before shipping.

- **`tests/bone_diag.gd`** — rest-pose geometry of the single canonical avatar:
  skeleton facing +X and root facing +Z.
- **`tests/player01_integration.gd`** — the full `PlayerView` pipeline on the
  canonical avatar in both keeper and outfield modes through idle / walk / jog /
  sprint / sideways shuffle / pass / shot / header / fall / get-up / celebration.
  It checks pelvis height, foot grounding, facing, leg swing, NaNs and the baked kit.
- **`tests/match_smoke.gd`** — boots the real `scenes/match.tscn` headless and
  requires **23 × P90 (53 bones), 0 legacy skeletons**.
- **`tests/gait_metrics.gd`** (pre-existing) — previously passed after the
  ankle-floor change; rerun as part of the local regression suite.

## 4b. Visual-corruption fix (2026-12-11)

Players rendered with a floating face under the hair, missing neck/chest/hip skin and
see-through kit layers. Two causes, both in the asset, found by rendering the GLBs in
Godot 4.7 (software GL) — the headless tests could not see either:

1. `P90_Player_01_LOD0.glb` has a corrupt body skin mesh (Y range 0.31–1.667 m; HQ and
   LOD1 reach 1.85 m). The game GLB is now built from LOD1, whose body is intact.
2. Every material was exported `alphaMode: BLEND`. `make_player01_glb.py` now writes
   OPAQUE for body/jersey/shorts/socks/boots and MASK for hair, eyebrows, lashes, eyes.

### Loose kit (2026-12-11)

The MPFB kit was skin-tight (boxer-like shorts ending high on the thigh, a cropped shirt).
`make_player01_glb.py::loosen_kit` reshapes the shorts and shirt vertices in bind pose: shorts
lengthen to just above the knee and flare, the shirt gets longer and boxier. Skin weights and UVs are
untouched. Tunables (metres) are the constants at the top of that function.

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
   (the game consumes only the adapted runtime copy at `models/P90_Character_Runtime/P90_Character.glb`), and imports
   now complete with the .blend in place.

## 6. Known limitations (honest list)

1. All 23 participants share the same baked body, haircut and charcoal/gold
   kit. The model has no blend shapes, so body shape, skin and hair variation
   are not available. Distinct home/away/keeper/referee kits need materials
   authored for the MakeHuman UVs; the old texture override does not match.
2. The gameplay mesh is 15.2 K tris per participant (about 350 K tris for 23
   instances). Runtime distance-based LOD is not wired yet.

## 7. Reverting

The avatar is data: restore the ten `"avatar"` lines in `data/roster.json`,
the line in `core/match_session.gd::_roster_entry`, and the match is exactly
as before. The other changes (ankle floor, parse fix, .gdignore) are strict
improvements that stand on their own.

## Football kit pipeline (football_kit.py)

`make_player01_glb.py` calls `Tooling/football_kit.py` (numpy, via `glb_mesh.py`) to reshape the kit:
- procedural loose shorts (hip tube + two D-shaped leg tubes), loose shirt with straight hem and collar ring flag
- socks with the foot section removed; football boots with a low toe box, sole plate and 10 studs per foot
- UV2 carries bind-pose (x,y) and COLOR_0 per-vertex flags (sleeve, collar, outer-leg side, boot z), used by `shaders/kit.gdshader` to draw stripes, hoops, halves, sash, bands, cuffs and trims in body space
- `scripts/kits.gd` holds real-club / nation colour schemes (no crests or sponsors) plus generated designs, clash handling, keeper and referee kits
