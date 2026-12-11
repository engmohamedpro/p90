# P90 grass system

A match-day football pitch for Godot 4 (Mobile renderer, Android and iOS). It has two layers:

1. **Turf surface.** One 124 × 91 m plane, one draw call. A procedural shader draws the mowing
   stripes, colour drift, wear, stud scuffs, lines and nap normals. It comes in three tiers.
2. **3D blades.** Real tuft geometry in MultiMesh chunks, drawn only near the camera where a
   blade would cover several pixels: close-ups, replays, player-height shots.

The gameplay broadcast camera sits about 70 m away on a 10–19° lens, where a 35 mm blade is
about one pixel. It therefore draws **no blades** and pays nothing for them. The turf shader
carries the look there.

## Files

| Deliverable | File |
|---|---|
| Turf shader (shared code) | `shaders/grass/turf_common.gdshaderinc`, `shaders/grass/turf_surface.gdshaderinc` |
| Turf shader tiers | `shaders/grass/turf_high.gdshader`, `turf_medium.gdshader`, `turf_low.gdshader` |
| Blade shader | `shaders/grass/grass_blade.gdshader` |
| Materials | `materials/grass/turf_high.tres`, `turf_medium.tres`, `turf_low.tres`, `grass_blade.tres` |
| Blade meshes | `scripts/grass/grass_blade_mesh.gd` (built procedurally at load, no import step) |
| MultiMesh generation | `scripts/grass/grass_multimesh.gd` |
| LOD controller | `scripts/grass/grass_lod_controller.gd` |
| Quality configuration | `scripts/grass/grass_quality.gd` |
| Noise texture | `scripts/grass/turf_noise.gd` (moved out of `stadium.gd`, same output) |
| Pitch system / scene | `scripts/grass/pitch_grass.gd`, `scenes/pitch/pitch.tscn` |
| Preview / validation scene | `scenes/pitch/grass_preview.tscn`, `scripts/grass/grass_preview.gd` |
| Headless test | `tests/grass_smoke.gd` |

## Integration with the stadium

`scripts/stadium.gd` `_pitch()` now builds a `PitchGrass` node called `Pitch`. Its surface child is
still named `PitchSurface`, with the same plane size and position as before, so nothing around the
pitch moves.

- `stadium.set_pitch_lite(on)` keeps working. It switches the turf to the low shader, or back to the
  tier's shader.
- `stadium.set_grass_quality(tier)` is new. `main.gd` `apply_quality()` calls it with the same
  `low` / `medium` / `high` tier it already uses (one added line).
- The blades follow `get_viewport().get_camera_3d()`, so the live camera, the tactical view and
  the replay camera are all handled. `PitchGrass.set_camera()` can pin a specific camera.
- `"turf": "legacy"` in `data/match.json > environment` restores the original
  `pitch.gdshader` / `pitch_lite.gdshader` path unchanged. Both legacy shaders stay in the repo.
- `surface_wear` and `moisture` from `data/match.json > environment` still drive the turf. They
  now drive the blades too: worn turf has fewer, shorter blades.

## Turf shader

The shared code is in `turf_common.gdshaderinc`. The blades use the same functions, so a blade's
colour and lean always match the turf under it.

- **Mowing stripes.** 5.5 m bands across the pitch (three per penalty box), mown in alternating
  directions along z, plus a weaker cross-cut pass (6.8 m) that gives a light checkerboard. Each
  band stores a *lean direction*. Its brightness is `dot(lean, camera→surface)`: blades leaning
  away from the camera show their lit flanks. So, as on TV:
  - stripes swap light and dark when the camera moves to the other end;
  - stripes are strongest at grazing angles and fade (but don't vanish) looking straight down;
  - band edges are dead straight (laser-guided mowing, as at pro stadiums) and crisp: they blend
    over 8 cm, widened only as much as needed to stay anti-aliased in the distance.
    `mower_wobble` can add a hand-mown drift back if ever wanted.
- **Colour variation.** Five noise layers at roughly 3 mm, 30 cm, 3 m, 30 m and 80 m, each rotated
  by a different angle (34°, −69°, 17°) so no two layers share a grid with each other or with
  the pitch axes. The 80 m layer breaks up the 33 m repeat of the broad layer. Hue drifts slightly
  yellow-green or blue-green, and each band gets a ±2 % tone of its own.
- **Cut-leaf texture.** White noise stretched about 10× along the mowing direction, so texels
  read as leaves and the shadowed gaps between them instead of round, blurry mottling: a
  1.2 × 12 cm layer for mid range (medium and high) and a 3 mm × 3 cm layer for close-ups (high).
  Leaf shadows darken more than leaf tops brighten.
- **Palette.** A natural match-day green (light stripe sRGB 0.32 / 0.47 / 0.22, dark 0.25 / 0.39 /
  0.17, hue about 93°), at the same brightness as the original olive palette, so the exposure
  and floodlight balance are unchanged.
- **Density variation.** Thin areas let a little dry thatch colour through. They never show bare soil.
- **Wear.** A traffic map covers the goalmouths, the keeper's line, the penalty spots, kick-off, a
  faint central lane, and the assistant referees' strips (outside the touchline, the right-hand
  half of each side). Noise breaks it up so it never looks like a stamped shape. Wear is capped
  at 60 % so the pitch stays maintained, not muddy.
- **Stud scuffs.** At most one elongated mark per 55 cm cell (on a rotated grid), likelier where
  traffic is high. They are pure ALU with no texture reads, and they fade out once a pixel is
  bigger than a mark.
- **Normals** are built in world space, so there is no tangent-space ambiguity:
  - mowing nap of about 4° along the band's lean, so the stripes also respond to light direction;
  - blade-scale detail;
  - a ground undulation well under 1°;
  - scuffed turf is disturbed.
- **Distance-aware detail.** Every high-frequency layer fades to its average from the pixel
  footprint (`fwidth`), so the broadcast view is calm instead of shimmering. The grain and blade
  normals go first, then the streaks.
- **Roughness / specular.** Roughness stays between 0.68 and 0.97, with specular at about 0.22 (more
  when wet). This avoids the plastic floodlight hotspots of a smooth surface.

| Tier | Texture reads / px | Normal map | Specular | Cleats | Extra |
|---|---|---|---|---|---|
| high | 13 | nap + blade + undulation | yes | yes | coarse + fine cut-leaf texture, 2nd macro layer, band wobble |
| medium | 8 | nap + blade | yes | yes | coarse cut-leaf texture, band wobble |
| low | 2 | none | off (`specular_disabled`, Lambert) | no | — |

## 3D blades

- **Tuft mesh** (`grass_blade_mesh.gd`). A clump about 9 cm across, made of four blade shapes:
  upright, arched, short-broad (new growth) and fine-tall (fescue). Each blade is a tapered strip
  along a true circular arc, so bending never stretches it. Heights are 19–48 mm, a match-day cut.
  - LOD0 has 3 segments per blade (5 triangles).
  - LOD1 has 2 segments (3 triangles) and uses the *first* blades of LOD0 at the same roots.
- **Instances** (`grass_multimesh.gd`). Tuft positions follow a Halton (2, 3) sequence, which is
  evenly spread at any count. LOD1 is a *prefix* of the LOD0 pattern. All chunks of one LOD share
  one MultiMesh, so following the camera only moves nodes and never rewrites buffers.
- **Per-instance variety** comes from a hash of the world position in the shader: extra yaw,
  ±20 % height, tint, plus the band's mowing lean and a slow sway.
- **No popping.** Instances thin out with distance by hash and shrink to nothing before they go.
  The instances and blades that LOD1 lacks shrink away over the last 30 % before the LOD switch,
  so the switch itself changes nothing visible.
- **Matching the ground.** A blade's colour is the turf colour at its root, as the camera sees it
  (stripe, hue, wear, lines). Blades on a line are painted white.
- **Mobile choices.**
  - Opaque, no alpha test, no shadow casting.
  - Normals are bent 62 % towards the sky so blades light like the turf.
  - The back-face normal flip is undone, so blade backs don't go black.

### LOD controller (`grass_lod_controller.gd`)

1. From the camera's vertical FOV and the 3D render height (`scaling_3d_scale` included), work out
   how many metres one pixel covers at each distance.
2. LOD0 runs out to where a pixel is `near_px`, and blades stop where it is `far_px`, capped at
   `max_distance`.
3. If the camera is higher than that reach, every chunk is hidden. This is the gameplay case, and
   then the script does no further work.
4. Otherwise a `grid × grid` pool of chunk nodes is laid toroidally over the ground in front of the
   camera. A chunk node only moves when it falls off the back. Each chunk becomes LOD0, LOD1 or
   hidden according to its nearest distance. Off-turf and behind-camera chunks are skipped.
5. Godot frustum-culls each chunk by its AABB. One chunk is one draw call.

## Sharpness settings (`scripts/quality.gd`)

- Below full render resolution (low 65 %, medium 80 %), the 3D view is upscaled with AMD FSR 1.0
  (`"upscale": "fsr"`, sharpness 0.2) instead of a soft bilinear stretch.
- Anisotropic filtering: medium 4×, high 8× (was 2× / 4×). The turf is seen at shallow angles from
  the broadcast gantry, where low anisotropy is the main source of blur.

## Quality presets (`grass_quality.gd`)

| | low | medium | high |
|---|---|---|---|
| Turf shader | low (2 reads) | medium (8 reads) | high (13 reads) |
| 3D blades | off | on | on |
| Chunk / pool | — | 2.5 m / 6 × 6 | 2.5 m / 10 × 10 |
| Tufts per m², LOD0 / LOD1 | — | 40 / 16 | 72 / 28 |
| Blades per tuft, LOD0 / LOD1 | — | 9 / 5 | 12 / 6 |
| Triangles per chunk, LOD0 / LOD1 | — | 11 250 / 1 500 | 27 000 / 3 150 |
| LOD0 until pixel ≤ / blades until ≤ | — | 3.5 mm / 8 mm | 4 mm / 11 mm |
| Max blade distance | — | 9 m | 14 m |

The tier is chosen by `scripts/quality.gd`: phones start on low, or medium on a big phone, and
desktop starts on high. The player can change it with the existing HUD Quality / GFX button.

### Estimated blade load (calculated, not measured)

These numbers come from running the controller's layout logic offline, with an approximate
frustum test, for the preview cameras. They are an upper bound on what the GPU receives.

| Tier, resolution | Close-up camera | Player-height camera | Broadcast camera |
|---|---|---|---|
| medium, 720p | ~56k tris, 11 draws | ~23k tris, 9 draws | 0 (blades off) |
| medium, 1080p | ~104k tris, 17 draws | ~64k tris, 17 draws | 0 |
| high, 720p | ~152k tris, 18 draws | ~92k tris, 14 draws | 0 |
| high, 1080p | ~325k tris, 35 draws | ~177k tris, 26 draws | 0 |

## Validation

### Headless logic test (any machine)

    godot --headless --path . --script res://tests/grass_smoke.gd

This checks the following and ends with `GRASS-SMOKE-PASS` or `GRASS-SMOKE-FAIL`:
- every shader, material and scene loads;
- tuft triangle counts and normals;
- LOD1 roots sit on LOD0's;
- MultiMesh counts, bounds and the prefix property;
- the chunk pool per tier and per camera: no blades from the broadcast camera, blades near the
  close-up and player cameras, and the pool following a moving camera without new nodes;
- stadium integration, including `set_pitch_lite`, `set_grass_quality` and the `legacy` fallback.

The headless dummy renderer does **not** compile shaders.

### GPU capture (shader compilation, images, timings)

    godot --path . res://scenes/pitch/grass_preview.tscn -- --grass-capture=user://grass_capture

This renders every camera × lighting × tier combination: 3 × 2 × 3 = 18 shots. It saves the PNGs
and `grass_report.json` with these figures, then quits:
- frame time;
- GPU and CPU render time (`RenderingServer.viewport_get_measured_render_time_*`);
- draw calls and primitives;
- blade chunk counts.

Any shader compile error is printed to the console. Run it once on desktop, then on a device build.

### Interactive

Open `scenes/pitch/grass_preview.tscn` and press F6.
- Keys **1 / 2 / 3** switch cameras, **L** switches between daylight and floodlights, and **Q**
  cycles the quality tier. The on-screen buttons do the same on a phone.
- The overlay shows FPS, CPU / GPU ms, draw calls, primitives and the blade LOD state.

### What has and has not been validated (initial commit)

The system was written in an environment without a Godot binary.

**Done there:**
- Static review of every shader, with an expanded-preprocessor identifier check per tier.
- A CPU (numpy) port of the high-tier turf maths, rendered from the broadcast, reverse-end,
  player-height and close-up views and top-down. It was used to:
  - tune the undulation normal down (it was embossing the pitch);
  - check that the stripes swap correctly by viewing direction;
  - confirm no visible tiling across the full pitch.
- The offline LOD layout estimate above.

**Not done yet:** Godot shader compilation, scene loading in the engine, real renders, frame
timings and device tests. Run the two commands above.

## Tuning

- **Colours:** set `grass_light` / `grass_dark` / `grass_worn` / `grass_dry` / `soil_color`, either
  on the materials or at run time with `PitchGrass.set_turf_parameter()`. That sets the value on
  every tier and on the blades.
- **Stripes:** `stripe_width`, `stripe_strength`, `cross_cut` (0 turns off the checkerboard),
  `mower_overlap`, `mower_wobble`.
- **Condition:** `surface_wear`, `moisture`, `density_variation`, `cleat_density`,
  `colour_variation`.
- **Blades:** `blade_height_scale` (also `height_scale` per tier), `lean_strength`,
  `wind_strength`, `root_shade`, `soften_normals`. The density and distances are in
  `grass_quality.gd`.
