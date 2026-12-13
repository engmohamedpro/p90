# Goalkeeper Readiness and Dynamic Recovery Pass — 2026-12-13

## Changes applied

### Goalkeeper set position
- The keeper now uses a lower centre of gravity and a slight forward trunk inclination when alert.
- Hands are held wider and forward at approximately chest height, rather than sharing the outfield player's narrow ready pose.
- Small deterministic weight shifts and vertical readiness pulses prevent a perfectly frozen idle pose without adding frame-random noise.
- Feet receive subtle separated support targets to reinforce a balanced base.
- Diving saves now use a near-side push-off leg and a recovery window that varies with lateral reach; longer extensions remain grounded longer.
- Throws include a forward support-foot plant and weight transfer. Punts plant the support foot before the kicking-leg follow-through.

### Falls
- The procedural ragdoll now inherits the player's current local movement velocity when a fall begins.
- Previously, the ragdoll was always started with zero velocity; only the collision jolt was passed in. This discarded sprint/cut momentum and made falls look disconnected from the preceding movement.
- The existing deterministic position-based body simulation remains in place. The match simulation still owns player position and gameplay state.

### Getting up
- Recovery timing now responds to the fall's recorded impact jolt.
- Lighter impacts use a quicker recovery window; stronger impacts take longer.
- A small deterministic per-action timing variation avoids identical rise timing without using nondeterministic random values.
- Face-up recovery retains a small additional time allowance.

## Design basis

- Goalkeeper set-position coaching guidance: balanced stance, weight slightly forward, feet around shoulder width, knees flexed, hands prepared early and eyes on the ball. Source: Liverpool FC International Academy Southern California, *Goalkeeper Curriculum*, technical information section on set position and handling: https://my.lfciasocal.com/pdfs/LFC%20IA%20GK%20Curriculum.pdf
- Godot's Skeleton3D supports skeletal pose manipulation and ragdoll workflows: https://docs.godotengine.org/en/stable/classes/class_skeleton3d.html
- Godot recommends SkeletonModifier3D as the extension point for custom IK, constraints and skeleton physics; the current P90 rig already has its own deterministic pose/IK pipeline, so this pass extends that pipeline rather than adding a competing AnimationTree or modifier stack: https://docs.godotengine.org/en/stable/classes/class_skeletonmodifier3d.html
- Procedural locomotion foundations: de Lasa, Mordatch & Hertzmann (2010), https://doi.org/10.1145/1778765.1781157 ; Coros, Beaudoin & van de Panne (2010), https://doi.org/10.1145/1833349.1781156

## Validation status

- Source changes committed directly to `main`.
- No Godot executable is available in this editing environment, so parser, headless scene, and visual runtime tests could not be run here.
- Do not treat this as visual acceptance. Validate in the project's Godot 4.7 setup using:
  1. keeper idle/set stance from front and side views, including alert and non-alert states;
  2. low, mid-height and high shots from both sides, checking set timing, shuffle distance, hand contact and landing;
  3. keeper catches, scoops, punches, throws and punts;
  4. falls from standing, jogging and sprinting, with forward/back/side impacts;
  5. get-up from face-down and face-up positions, comparing light and heavy impacts;
  6. match performance with all 23 skeletal bodies active on target mobile hardware.

## Important limitation

The active player GLB has a skeleton/rest pose but no authored animation tracks. This pass improves the existing procedural system; it does not create professional motion-capture-quality dives, throws or kicks. For that quality level, add licensed goalkeeper motion clips retargeted to the P90 skeleton, then keep the current procedural contact/IK corrections for ball alignment and foot placement.
