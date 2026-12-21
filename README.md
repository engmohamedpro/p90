# P90 — Native Godot Football Game

P90 is a native **Godot 4.7** mobile-first football game project. The runtime is Godot; this repository does not use a Flutter/WebView or Unity gameplay runtime.

## What is in the repository

- A fixed-step football match simulation, separate from rendering, with 22 players and a referee.
- 3D player presentation with captured action clips, procedural locomotion, two-bone IK, pose springs and ragdoll falls.
- Broadcast, close and tactical camera presentation.
- Procedural stadium architecture, pitch/grass quality tiers, floodlights, advertising boards and a static painted crowd (animated 3D fans are optional via `Stadium.STATIC_CROWD`).
- Match HUD, touch controls, club/session integration and Supabase authentication scaffolding.

## Current status

This is an active game project, not a release-ready build. The default startup scene is the authentication gate; the match engine is a separate runtime flow. UI coverage, content completeness, device performance and production account flows still require validation.

Android and iOS export success is **not claimed** here. Export templates, signing, device builds and runtime testing must be verified in the target build environment.

## Smoke tests

Run from the repository root with Godot 4.7:

```sh
godot --headless --path . --script res://tests/grass_smoke.gd
godot --headless --path . --script res://tests/locomotion_smoke.gd
```

The grass test checks resource loading, mesh/LOD logic and stadium integration. The locomotion test checks that the procedural pelvis stays within its configured vertical excursion during walk, jog and sprint. Headless tests do not validate GPU shader compilation, visual quality, frame time or mobile thermal behaviour; those require real-device captures.

## Licensing

See [documentation/licensing.md](documentation/licensing.md). Original source and artwork are MIT licensed. Add the required licensed font binaries and their license texts before release.
