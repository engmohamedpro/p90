# P90_Player_01 — Production Notes

Generated: 2026-12-11 · Pipeline: MPFB2 + Blender (fully scripted, reproducible)

## 1. Environment

| Component | Version | Source |
|---|---|---|
| Blender | 4.5.17 LTS (portable, Linux x64) | download.blender.org |
| MPFB2 | 2.0.18 (official extension) | makehumancommunity/mpfb2 |
| Asset packs | makehuman_system_assets, shirts01, pants01, underwear04 (all CC0) | files.makehumancommunity.org |
| Godot (validation) | 4.8.stable.official.6b1d9928d | godotengine.org |

## 2. Character parameters (MPFB2 macros, all data-driven)

| Macro | Value | Rationale |
|---|---|---|
| gender | 1.0 | male |
| caucasian / african | 0.75 / 0.25 | Mediterranean-mixed features |
| age | 0.30 | mid-20s |
| muscle | 0.80 | athletic, not bodybuilder |
| weight | 0.35 | lean |
| proportions | 0.72 | wider shoulders, narrower hips |
| height (macro) | 0.7839 (auto-calibrated) | final mesh height 1.854 m |

Fine modeling targets applied (weights): measure-shoulder-dist-incr 0.55,
measure-waist-circ-decr 0.35, measure-hips-circ-decr 0.30,
torso-muscle-dorsi-incr 0.35, torso-muscle-pectoral-incr 0.25.

## 3. Assets used (all CC0, no real club logos or likenesses)

- Skin: young_caucasian_male2 (2048 diffuse) — GAMEENGINE material
- Eyes: low-poly · Eyebrows: eyebrow001 · Eyelashes: eyelashes01
- Hair: short01 (black)
- Jersey: namuhekam_male_polo_shirt (geometrically shortened 297 faces so
  the shorts are visible — football jersey cut)
- Shorts: cortu_jeans_shorts · Socks: joepal_crude_high_socks · Shoes: shoes02

## 4. P90 kit (custom painted on real UVs)

Charcoal-black base `#26282E` with champagne-gold `#C69E52` detailing.
Painting is done by rasterizing world-space rules through the actual UV
triangles of each garment (see `Tooling/p90_build_character.py`,
`rasterize_gold_mask`), preserving each garment's original texture
luminance as fabric shading:

- Jersey: gold collar ring, gold sleeve cuffs, gold "90" number on back
  (orientation auto-computed via least-squares UV→world affine fit)
- Shorts: gold side stripes + hem band
- Socks: gold top band
- Boots: charcoal tint, gold sole line

Textures are 2048×2048 PNG, saved in `Textures/` and embedded in the GLBs.

## 5. Rig

MPFB2 built-in `game_engine` skeleton — 53 bones, UE-style naming
(Root, pelvis, spine_01..03, clavicle_l/r, upperarm_l/r, lowerarm_l/r,
hand_l/r + fingers, thigh_l/r, calf_l/r, foot_l/r, ball_l/r, neck, head...).
Skin weights imported from MakeHuman weight data. The same skeleton is used
by every MPFB2 human, so it is reusable for all future P90 players.

## 6. Export variants

| File | Triangles | Vertices | Textures | Size |
|---|---|---|---|---|
| P90_Player_01.glb (HQ/presentation) | 98,286 | 52,702 | 2048 PNG | 20.1 MB |
| P90_Player_01_LOD0.glb (gameplay) | 33,708 | 19,560 | 1024 JPEG | 5.2 MB |
| P90_Player_01_LOD1.glb (distance/crowd) | 15,161 | 9,577 | 1024 JPEG | 4.6 MB |

- All three use the same 53-bone skeleton (LOD swaps are drop-in).
- HQ = baked body with 1× subdivision; LOD0 = native topology;
  LOD1 = 45% decimation of LOD0.
- Morph targets and animations are NOT exported (rest pose, skins only).
- Y-up, meters (character height 1.854 m).

Per-mesh breakdown (LOD0): body 21,526 · hair 3,678 · boots 3,064 ·
jersey 3,512 · shorts 500 · socks 696 · eyes 172 · brows 192 · lashes 368.

## 7. How to regenerate

```
blender --background --python Tooling/p90_build_character.py
blender --background download/P90_Character/P90_Player_01.blend \
        --python Tooling/p90_export_glbs.py
blender --background --python Tooling/p90_validate.py
```

Requires: Blender 4.5.x, MPFB2 2.0.18 installed as extension, the four CC0
asset packs installed into MPFB2's user data dir, Pillow in Blender's python.

## 8. Known limitations (honest list)

1. Hair is a CC0 mesh+texture hair (short01) — presentable but not
   strand-based/groomed.
2. Skin uses the GAMEENGINE material: one 2048 diffuse, no dedicated
   skin normal/roughness maps in this pass.
3. The jersey is a recut polo shirt; folds come from the original baked
   texture shading, not cloth simulation.
4. Socks are generic high socks; boots are adapted casual shoes (shoes02) —
   not football-specific cleat geometry.
5. Shin guards: absent (no legally-available CC0 asset found; shins are
   covered by the socks only).
6. Front chest crest ("P90" wordmark) was skipped by design: the jersey UV
   atlas has overlapping islands in the chest region which misplace
   stamped text. Back "90" is applied and verified.
7. No facial expressions / visemes / morph targets exported.
8. LOD1 decimation is uniform (no per-part budgeting, no normal-map baking
   from LOD0).
9. Minor knee volume pinching at extreme bends (typical linear-blend
   skinning); acceptable at gameplay camera distance, noted for a future
   corrective pass.
