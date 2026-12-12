# P90_Player_01

First P90 football player character. Generated with MPFB2 2.0.18 +
Blender 4.5 LTS, fully scripted (see `Tooling/`), validated in Godot 4.8,
and now used by every on-pitch participant (both teams, both keepers and the referee).

## Files

```
P90_Character/
├── P90_Player_01.blend          # source scene (MPFB2 human + rig + kit)
├── P90_Player_01.glb            # HQ / presentation   98,286 tris  (2048 tex)
├── P90_Player_01_LOD0.glb       # DO NOT USE: body skin mesh is corrupt (cut-off head, holes)
├── P90_Player_01_LOD1.glb       # gameplay + crowd    15,161 tris  (1024 tex)
├── Textures/                    # P90 kit textures (2048 PNG source)
├── Documentation/               # production notes + validation + integration
├── Previews/                    # renders (front/back/side + pose tests)
└── Tooling/                     # the full regeneration pipeline scripts
```

The game loads the adapted runtime asset at `models/P90_Character_Runtime/P90_Character.glb` — a copy of LOD1 (15,161 tris; the LOD0 export has a corrupt body mesh) whose bones are
renamed to the game's Bip01 convention and rotated into its two facing spaces
(`Tooling/make_player01_glb.py`, plain Python, byte-reproducible). Quick Match
and the demo roster assign it to all 22 players and the referee. The legacy
`player_02.glb` and `player_03.glb` avatars have been removed from the project.

## Using in Godot 4

Drop the GLB into the project; all three LODs share the same 53-bone
`game_engine` skeleton (UE-style names: `spine_01`, `upperarm_l`, ...),
so animation retargeting and LOD swaps are drop-in. Character height
1.854 m, Y-up, meters. Rest pose (A-pose), no morph targets.

## Headless checks (Godot 4.7, from the project root)

```
godot --headless --path . --script res://tests/bone_diag.gd
godot --headless --path . --script res://tests/player01_integration.gd
godot --headless --path . --script res://tests/match_smoke.gd
```

See `Documentation/INTEGRATION_NOTES.md` for the full story.

## Kit

Charcoal-black jersey/shorts `#26282E` with champagne-gold `#C69E52`
detailing (collar, cuffs, hem, sock bands, sole line) + gold number 90 on
the back. All original assets CC0; no real club logos or player likenesses.

## Regenerating

See `Documentation/PRODUCTION_NOTES.md` §7.
