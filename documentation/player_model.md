# Player model

The gameplay avatar is `models/player/player.glb`, built from the supplied photo-real avatar
(`models/player/source/avatar.glb`, T-pose, Mixamo-style 73-bone skeleton) by
`models/player/tooling/make_player_glb.py`. The old P90_Character model, its hair textures and its build tooling were deleted.

What the build does (see the script header): renames bones to the `Bip01 ...` convention the motion stack uses, turns the
skeleton to +X forward, drops face morphs / teeth / eye covers / lashes, moves the toe joints onto the foot line, turns the
avatar's own shirt, shorts and shoes into the team kit (`shaders/kit.gdshader`), grows socks from the shins, loosens the
shirt and shorts so thighs do not push through, and adds the four CMU clips (`tools/mocap/retarget_clips.py`, from
`data/mocap/cmu_clips.json`, which `tools/mocap/extract_cmu_clips.py` made from the old model before it was removed).

Rebuild after any change: `python3 models/player/tooling/make_player_glb.py && godot --headless --path . --import`.

Game-side constants that follow the model: `data/match.json` `avatar_height_m` (1.8116) and `sole_below_root` (0.0361, the toe
joint's height above the sole), `PoseRig.FOREARM_ROLL` (the avatar's palms are down in rest).
