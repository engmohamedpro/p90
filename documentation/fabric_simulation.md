# P90 Hybrid Fabric Simulation

## Current integration state

The runtime bridge is in `scripts/fabric_simulation.gd`. It targets the existing skinned garment meshes in `models/player_01.glb`:

- Shirt: `Polo_t-shirt.004`
- Shorts: `jean_shorts.003`
- Body collider source: the mesh whose material is named `body`

The bridge uses GPU Cloth Sim's `GPUClothSolver` class when the addon is installed. It creates one solver per garment, binds both to the existing Skeleton3D, enables body capsules and mutual shirt/shorts collision, and applies three distance tiers:

| Camera distance | Solver |
| --- | --- |
| 0–12 m | 4 substeps, 5 constraint iterations |
| 12–28 m | 2 substeps, 3 constraint iterations |
| over 28 m | Disabled |

The existing fake deformation remains as a compatibility fallback until the addon and authored masks are present. This is intentional: disabling it before a valid cloth solver exists would leave static garments, not simulated fabric.

## Required external addon

Install **GPU Cloth Sim 3.x** from https://github.com/alien-life/gpu-cloth-sim into `addons/godot_gpu_cloth/` and enable its plugin in Project Settings. It requires Godot 4.5+ and the Vulkan Mobile or Forward+ renderer; Compatibility/OpenGL is unsupported.

The addon is not vendored into this repository by this integration commit. Do not copy only the solver script: it depends on its compute shaders and supporting scripts.

## Required Blender asset work

The current GLB has separate shirt and shorts meshes, skinned to the character skeleton, and both already contain `COLOR_0`. Inspection of the current exported GLB shows alpha is exactly **1.0 for every vertex** on both garments. That is not a usable cloth mask.

Paint the cloth weight into **COLOR.a** (alpha) for each garment:

- 0.0: tightly attached to the animated skeleton (shoulders, chest, waistband, crotch/seat attachment).
- 0.2–0.5: transitional area.
- 1.0: freely simulated areas (shirt hem, loose lower torso, sleeve ends, shorts legs).

Keep COLOR.r and COLOR.g untouched: the existing `shaders/kit.gdshader` uses them for sleeve/collar and shorts-side kit design. Export Vertex Colors and Skinning in GLB.

The runtime intentionally refuses to create solvers when either garment has a flat/invalid alpha mask. This avoids the common failure where the entire shirt becomes free cloth and falls away from the skeleton.

## Material integration

GPU Cloth Sim replaces the garment's vertex position path with its compute output. The current kit shader has a custom vertex stage for fake displacement, so it must be ported into a GPU Cloth Sim-compatible shader before enabling the solver in production. Preserve the existing UV2 pattern coordinates and COLOR.r/g garment flags. Do not assign the stock cloth shader and assume the team kit design will survive.

## Validation checklist

1. Enable the addon and open the project with Vulkan Mobile.
2. Export the alpha-weighted shirt and shorts from Blender.
3. Confirm the solver nodes are created at runtime (Remote Scene tree).
4. Enable the addon's collider debug overlay; verify torso/arm/leg capsules cover the body without engulfing the garments.
5. Test sprint starts/stops, sharp turns, tackles, falls and goalkeeper dives.
6. Test a low-end Android device with 22 active players. Keep GPU cloth only on the near tier; verify frame time and thermal behaviour.
7. Port the kit shader and compare every pattern, sleeve/collar flag, number, shorts trim and color combination.

## Important limitation

This commit adds the guarded runtime integration and documents the exact asset/addon prerequisites. It does **not** claim that true fabric is active yet: the current GLB has no authored cloth weights, the addon is not bundled, and the custom kit shader still needs a compatible vertex-stage port. Until those three items are completed, P90 safely retains the existing fallback.
