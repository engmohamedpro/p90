# P90_Player_01 — Photorealistic Footballer Character

Game-ready professional soccer player for **P90** (Godot 4.7, Mobile renderer, Android/iOS).

Generated with **MPFB2 2.0.18 + Blender 4.5.9 LTS**, custom P90 kit, UE-style game skeleton.

## Files

| File | Size | Triangles | Purpose |
|---|---|---|---|
| `P90_Player_01.glb` | 14.1 MB | **43,280** | Gameplay model (budget: 25K–45K) |
| `P90_Player_01_LOD0.glb` | 16.3 MB | **96,656** | High-detail (budget: 60K–100K), close-ups / cinematics |
| `P90_Player_01_LOD1.glb` | 13.5 MB | **24,398** | Distance LOD |
| `P90_Player_01.blend` | 18.6 MB | 43,280 | Source (textures packed, baked gameplay variant) |
| `Textures/` | 5 PNGs | — | Source textures (also embedded in every GLB) |
| `Previews/` | 6 PNGs | — | Validation renders (front/back/side/face/legs/pose) |

## Gameplay model breakdown (43,280 tris)

| Mesh | Tris | Notes |
|---|---|---|
| Body (skin) | 17,792 | MPFB2 basemesh, body-under-kit deleted via masks |
| Teeth | 7,120 | |
| Jersey | 4,300 | Charcoal + champagne-gold, athletic fit |
| Hair (short02) | 3,344 | |
| Boots (shoes01 CC0) | 3,320 | + 240 tris studs |
| Socks | 2,364 | Over-knee, tucked under shorts; gold band |
| Eyes (high-poly) | 2,040 | |
| Shorts | 1,772 | Gold hem band |
| Tongue / lashes / brows / guards / studs | 1,328 | Guards worn under socks (realistic) |

## Skeleton

- **53 bones**, UE/game-engine naming: `Root → pelvis → spine_01..03 → neck_01 → head`, `clavicle/upperarm/lowerarm/hand` + 5 fingers each (`index/middle/ring/pinky/thumb_01..03`), `thigh/calf/foot/ball` per leg.
- Rest pose: A-pose (arms ~45°, natural leg stance), Y-up, feet at origin.
- Skinning: canonical MPFB `game_engine` weights — **reusable across future P90 players** built from the same MPFB2 base.

## Materials & textures

13 materials, 12 embedded textures per GLB (no external files needed):
- `p90_jersey_diffuse.png` 2048², `p90_fabric_normal.png` 1024² (shared by jersey/shorts/socks/boots)
- `p90_shorts_diffuse.png` 1024², `p90_boots_diffuse.png` 1024², `p90_socks_diffuse.png` 512²
- Skin 2048², hair 2048², teeth 2048², eyes 1024², brows/lashes 512² (MakeHuman CC0 system assets)

## Validation (all executed, not assumed)

| Check | Result |
|---|---|
| Blender 4.5.9 GLB re-import (3/3 files) | PASS — 14 meshes, 53 bones, 13 mats, 12 textures each |
| Mesh integrity (vertex/attribute consistency) | PASS — verified after fixing Blender `to_mesh().copy()` corruption bug |
| Skeleton hierarchy | PASS — Root→pelvis chain + all 18 key bones present |
| Body proportions | PASS — 1.876 m athlete; mesh verified **identical** to fresh MPFB2 reference (0/19,158 verts differ) |
| Front / back / side inspection | PASS — see `Previews/` |
| Joint deformation test | PASS — 10 bones posed on the re-imported rig (arms up, stride, spine twist), no collapse/cloth poke-through |
| **Godot 4.7.2 headless import** | **PASS** — `--headless --import` zero errors; script check: 13 MeshInstance3D, 1 Skeleton3D, 53 bones, 13 materials, correct tri counts (`GODOT_VALIDATION_PASSED`) |

## Godot usage

1. Files are drop-in: copy the GLBs into `models/`, open the project (or run `godot --headless --import`).
2. Recommended: use `P90_Player_01.glb` for gameplay; swap to LOD1 by distance (e.g. >25 m). LOD0 for replay/close-up shots.
3. Skeleton is animation-ready for standard humanoid retargeting (mixamo-style UE names map 1:1).
4. Renderer tested: `mobile` (matches `project.godot`).

## Character recipe (reproducible)

MPFB2 MHM modifiers: Gender 1.0 male, Age 0.55, Muscle 0.78, Weight 0.45, Height macro 0.592 (→ 1.876 m), Caucasian 0.85; extra shoulder/waist/neck/calf muscle targets; facial asymmetry targets (asym-eye/jaw/mouth/nose/ear). Full MHM in `Documentation/P90_Player_01.mhm`.

## Pipeline notes / known limitations (honest)

- Body geometry under the kit is deleted (mask modifiers) — never visible, saves ~19K tris.
- Gameplay body shows slight faceting at extreme close-up by design — use LOD0 there.
- Jersey sleeve hems are single-boundary mesh (slightly rough at macro zoom).
- LOD1 is decimation-based (0.3–0.6 ratios); UVs slightly approximated.
- Shin guards are intentionally hidden under the socks (realistic); separate mesh available if ever needed.
- Asset licenses: MakeHuman/MPFB2 system assets are CC0 (see `licenses/` upstream); the character and P90 kit textures are P90 project property.
