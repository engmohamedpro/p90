# Video motion capture

Start with a short, authorized video of one full-body player. Use a fixed camera,
good lighting, visible feet and minimal occlusion. Capture separate takes of
walking, jogging, sprinting, turning, dribbling and kicking. Side views help with
stride analysis; a synchronized second view is useful for future 3D reconstruction.

## Extract poses

Use Python 3.11 in a virtual environment:

```sh
python3.11 -m venv .venv-mocap
source .venv-mocap/bin/activate
pip install -r tools/mocap/requirements-video.txt
python tools/mocap/video_pose.py /path/to/run.mp4 /path/to/run.pose.json
```

The output contains timestamps, MediaPipe's estimated 3D landmarks, image
landmarks and visibility scores. Frames without a detection contain null values.
The 3D estimate is hip centered and does not recover global travel or reliable
depth from a single camera.

## Next stage

The existing game plays retargeted CMU clips from `models/player/player.glb`.
Video landmarks are not yet playable clips. They need gap handling, smoothing,
coordinate conversion, bone orientation fitting, foot contact correction and
retargeting to the P90 skeleton before being baked into the GLB. Use the existing
`tools/mocap/retarget_clips.py` workflow as the reference for the target rig.
Capture multiple distinct athletes and takes per gait to build a variation library.
The runtime currently varies procedural gait and captured trunk lean per player;
additional video clips can later be selected per player and blended at footfalls.
