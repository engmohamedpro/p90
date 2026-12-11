# P90_Player_01 — Validation Report (2026-12-11)

All tests executed on the actual exported files. Nothing below is claimed
without a test.

## 1. GLB re-import (Blender 4.5.17 glTF importer)

| Check | HQ | LOD0 | LOD1 |
|---|---|---|---|
| Imports without error | PASS | PASS | PASS |
| Meshes have UV layers | PASS (9/9) | PASS (9/9) | PASS (9/9) |
| Meshes have materials | PASS (9/9) | PASS (9/9) | PASS (9/9) |
| Skinned meshes have armature modifier | PASS | PASS | PASS |
| Single armature, 53 bones | PASS | PASS | PASS |
| Skeleton complete (spine/neck/head/arms/hands/pelvis/legs/feet) | PASS | PASS | PASS |
| Textures embedded and loaded | PASS | PASS | PASS |
| Total triangles | 98,286 | 33,708 | 15,161 |
| Total vertices | 52,702 | 19,560 | 9,577 |

Note: Blender's glTF importer adds an "Icosphere" custom bone-shape helper
object on import (no material, no vertex groups). Verified by JSON chunk
inspection of the GLB: it is NOT part of the exported file.

Bone hierarchy sample (from import): Root → pelvis → spine_01 → spine_02 →
spine_03 → clavicle_l → upperarm_l → lowerarm_l → hand_l → fingers;
legs: pelvis → thigh_l → calf_l → foot_l → ball_l.

## 2. Body proportions

Height 1.854 m (auto-calibrated target 1.86 m ± 8 mm). Athletic male
physique (muscle 0.80 / weight 0.35). Verified visually in renders.

## 3. Visual inspection (front / back / side)

Rendered from the re-imported HQ GLB (`Previews/glb_preview_*.png`) and
the source blend (`Previews/preview_*.png`), inspected with a vision model:

- Charcoal jersey with gold collar + sleeve cuffs: PASS
- Gold "90" on upper back: upright, readable, not mirrored: PASS
- Shorts visible above the knee with gold accents: PASS
- Knee-high socks with gold band: PASS
- Dark boots: PASS
- No mesh holes, no cloth/body intersections: PASS

## 4. Joint deformation test

Poses applied via bones on the imported GLB: thigh +50°, knee −65°,
upper arm +45°, forearm −60°, spine twist +25° (renders:
`Previews/preview_pose_front.png`, `preview_pose_side.png`).

Vision-model verdict: poses applied; **no mesh tearing, no candy-wrapper
artifacts, no limbs poking through clothing**; slight knee volume loss at
extreme bend (noted as limitation). Acceptable for a mobile game character.

## 5. Godot 4.8 headless import test

Engine: Godot 4.8.stable.official.6b1d9928d, Mobile renderer, `--headless --import`
exit code 0. Script-level load test (`Tooling/godot_test/verify.gd`):

```
models/P90_Player_01.glb       OK  meshes=9  skeleton=53 bones  body=86104 tris
models/P90_Player_01_LOD0.glb  OK  meshes=9  skeleton=53 bones  body=21526 tris
models/P90_Player_01_LOD1.glb  OK  meshes=9  skeleton=53 bones  body=9686 tris
GODOT_TEST_PASS
```

(The "RID leaked at exit" messages after the test are known Godot
headless dummy-renderer shutdown noise, not import errors.)

## 6. Issues found and fixed during validation

1. LOD1 was initially decimated from the subdivided HQ mesh (44K tris —
   higher than LOD0). Fixed: separate export copy, decimated from LOD0
   state (now 15K).
2. Morph targets were being exported, inflating GLBs to ~24 MB. Fixed with
   `export_morph=False`.
3. Back number "90" was upside-down/mirrored due to the jersey back UV
   island being rotated 90°. Fixed with an auto-orientation affine fit
   computed from the mesh (UV→world least squares).
4. Stray "Icosphere" object appearing after re-import was identified as a
   Blender glTF-importer bone-shape artifact, not exported data (verified
   in the GLB JSON chunk).

## 7. Verdict

**PASS** — game-ready for Godot 4 (Android/iOS target). Known limitations
are listed in `PRODUCTION_NOTES.md` §8.
