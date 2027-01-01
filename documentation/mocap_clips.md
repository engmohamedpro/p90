# Motion-capture clips

All captured motion lives inside `models/player/player.glb` and is rebuilt with
`python3 models/player/tooling/make_player_glb.py` (which ends by running `tools/mocap/build_clips.py`).

| Step | File |
|---|---|
| Pack FBX -> per-bone rotation change from rest, 30 fps | `tools/mocap/dump_soccer_pack.gd` -> `data/mocap/soccer_pack_clips.json` |
| Which part of which take is a game clip (loop, contact, mirror, heading) | `data/mocap/clip_plan.json` |
| Cut, heading removal, retarget onto the rig, write into the glb | `tools/mocap/build_clips.py` -> `data/mocap/clip_meta.json` |
| Pick a take segment | `tools/mocap/analyze_pack.py <take>` (speed, heading, foot heights) |

The pack's takes are long free recordings (turns, travel, a T-pose in the first frames), so none is used whole.
`--raw` writes every whole take as `raw_*` for inspection. Heading is removed (`fixed` at the segment start, or
`follow` per frame for loops) and horizontal travel is dropped: the match moves the body.

## What triggers what (`PlayerView._cm_pick`)
- plain movement (players, keepers, referee and linesmen): `cm_walk` / `cm_jog` / `cm_run` (CMU loops, speed-scaled, with band hysteresis)
- carrying the ball at a walk or jog: `soc_dribble_a/b`; pressing the carrier: `soc_jockey`
- pass `soc_pass`; shot, cross, punt `soc_power_kick`; penalty `soc_penalty_01/02`; the `_m` twin is the other boot
- throw-in: `soc_throw_hold`, then `soc_throw_in`; tackle `soc_tackle`
- keeper: `gk_jump`/`gk_punch` `soc_gk_jump`, `gk_catch` `soc_gk_catch`, `gk_scoop` `soc_gk_low`
- goal celebration: `soc_celebrate_01..03`, then the clip's `_hold` loop
- referee yellow / red card: `soc_yellow_card` / `soc_red_card` (the signal runs at 0.42 rate to fit the gesture)
- not captured, so procedural: backward and sideways movement (the loops face forward; the pack has no real backpedal or side-step, its defend takes are under 0.5 m/s), other referee signals and the linesmen flag arm, falls, get-ups, stumbles, skills, headers, slides, keeper dives, idle

One-shots are time-warped so the clip's contact moment (clip_meta.json) lands on the simulation action's contact.
Tests: `cm_match_smoke` (triggers), `mocap_playback` (clips and pose sanity).
