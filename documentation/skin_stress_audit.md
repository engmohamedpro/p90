# Skinning audit (tools/audit/skin_stress.py)

`python3 tools/audit/skin_stress.py [glb]` skins every mesh of the runtime GLB through single-joint extreme poses
(thigh 92°, calf 130°, arm 92°, spine 35° ...) with plain linear-blend skinning and reports the worst edge stretch.
Use it after any change to `football_kit.py` or the character GLB.

First audit (before the fixes), worst edge stretch: shorts crotch 9-10x, shirt armpit/shoulder 4.3x, boots carried
26-56% calf weight on the sole and ankle (whole boot bent with the shin).

Fixes in `football_kit.py`:
- shorts: one position-based weight field shared by the hip tube and the leg tubes (their coincident rings used to
  disagree) -> 2.5x worst case.
- shirt shoulder/armhole: weights borrowed from the nearest body-skin vertices and Laplacian smoothed -> 2.6x.
- boots: below the ankle the boot is foot/toe only, the calf takes over smoothly up the collar.

After a mesh rebuild: `python3 models/P90_Character/Tooling/make_player01_glb.py && python3 tools/mocap/rehost_cmu_animations.py`.

## Athletic build and body weights
`football_kit.athletic()` gives the stock slim body a footballer's build in the bind pose (shoulders +2.2 cm each side,
chest depth +3 cm, neck +8%, thighs +7%, calves +6%), applied identically to the body, shirt, shorts and socks so the
cloth keeps its clearance. Joints do not move, so animation and IK are unchanged. Shoulder and hip skin weights of
the body are Laplacian-smoothed (`smooth_skin_weights`).

## Skin poking through the shorts (tools/audit/poke.py)

`poke.py` counts body-skin vertices that end up outside a garment after a pose that was not outside at rest.
The old shorts used their own hand-made weights, so a thigh in motion came straight through the cloth
(60–90 pokes up to ~10 cm; visible as large holes while walking). The shorts are now skinned from the body
(`transfer_body_weights`, `keep_own=0`) and kept 3 cm off the skin (`clearance=0.03`), which reads as loose
football shorts. The nearest-vertex metric is noisy near the crotch (it can pick the other leg), so the
real close-up render (walk, run) is the final check.
