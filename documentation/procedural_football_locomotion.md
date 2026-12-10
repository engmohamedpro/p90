# P90 Procedural Football Locomotion

## Decision

P90 already contains a substantial procedural locomotion implementation. Do not replace it with a second controller or add a generic AnimationTree locomotion stack on top. The current architecture is closer to a simulation-driven, procedural full-body rig than a conventional animation blend tree:

- `scripts/locomotion_core.gd`: deterministic gait state, planted/swinging feet, pelvis, lean, arm swing, kick/touch trajectories.
- `scripts/sim/foot_physics.gd`: one gait core per match participant, stepped with the 30 Hz match simulation; boot/ball contacts use swept spheres and impulses.
- `scripts/procedural_locomotion.gd`: skeleton measurements, two-bone leg IK, pelvis and upper-body application.
- `scripts/pose_rig.gd`: full-body pose reconstruction from the rest pose, spring-smoothed action targets, planted hand/foot targets and IK.
- `scripts/action_poses.gd`: action-specific procedural pose targets.
- `scripts/player_view.gd`: maps simulation state into the visible skeleton and applies the rig.
- `data/match.json > procedural_locomotion`: tuning data, separate from code.

The match simulation is fixed-step (30 Hz) and does not read rendered transforms. The view consumes the simulation's locomotion core rather than independently inventing foot positions. Preserve that separation: it is essential for repeatable replays and consistent ball contacts.

## Research distilled into implementation principles

### 1. Foot placement is the foundation

A believable gait is not just alternating sine waves. Each foot has a stance phase (fixed world-space contact) and a swing phase (trajectory to a predicted landing point). Landing position should respond to root velocity, acceleration, facing, turning, leg reach and lateral displacement.

P90 already follows this model in `LocomotionCore`: stance feet remain planted; swing feet travel to predicted landing points; emergency stretch, side error and foot yaw can trigger a step; an anti-phase gate prevents implausible simultaneous lifts at walking speed and permits a short flight phase while sprinting.

Keep contact state explicit. Do not infer planted state from animation phase alone.

### 2. Balance and body response

Foot placement should support the body's motion. Pelvis height/sway, forward lean, lateral bank and hip/shoulder counter-rotation should respond to velocity, acceleration and turn rate. Spring filters are useful for secondary motion, but they must not create delayed foot contact or alter the authoritative simulation trajectory.

Research foundations:
- de Lasa, Mordatch & Hertzmann, *Feature-based locomotion controllers* (2010): https://doi.org/10.1145/1778765.1781157
- Coros, Beaudoin & van de Panne, *Generalized biped walking control* (2010): https://doi.org/10.1145/1833349.1781156
- Kenwright, *Generating Responsive Life-Like Biped Characters* (2012): https://doi.org/10.1145/2538528.2538529

The practical lesson is to drive a small set of meaningful features (supporting foot, centre of mass/pelvis, lean, end effectors), rather than adding arbitrary bone oscillations.

### 3. IK is a correction layer, not a replacement for gait logic

Use two-bone IK to reach the desired ankle/hand targets while preserving measured limb lengths and a stable bend plane. Foot orientation should follow the ground/contact normal when uneven ground is introduced. Avoid stacking multiple modifiers that write the same bones in the same frame.

For Godot, `SkeletonModifier3D` is the current extension point for post-animation skeleton modification. `SkeletonIK3D` is documented as deprecated in current Godot documentation; P90's custom two-bone solver is a better fit for its measured rig and deterministic target positions:
- https://docs.godotengine.org/en/stable/classes/class_skeletonmodifier3d.html
- https://docs.godotengine.org/en/stable/tutorials/animation/animation_tree.html

### 4. Football needs contact-aware actions

Running is only the base gait. Football actions are short, asymmetric, contact-rich motions:
- pass, shot and cross: support foot placement, hip rotation, backswing, acceleration, ball contact, follow-through and recovery;
- receive/control: foot or thigh target follows the incoming ball, then cushions velocity;
- dribble: shortened steps, lower centre of mass, asymmetric touch foot and ball-relative gaze;
- tackle/block: reach and brace while preserving a recoverable support base;
- jump/header: pelvis lift, leg tuck, trunk/head target and landing recovery;
- goalkeeper dive: temporarily override the gait with a full-body action/fall pose, then blend into get-up.

The simulation must own action timing and contact events. Visual pose generation must consume those events/timestamps; it must not decide independently when a kick or touch occurs.

Relevant contact-rich motion research:
- Starke et al., *Local motion phases for learning multi-contact character movements* (2020): https://doi.org/10.1145/3386569.3392450
- Komura, Leung & Kuffner, *Animating reactive motions for biped locomotion* (2004): https://doi.org/10.1145/1077534.1077542

These papers motivate local phase/contact-aware action handling. They do not mean P90 needs a neural network or reinforcement learning to get good results.

## P90-specific assessment

The existing code already implements several difficult pieces:
- independent simulation-side gait cores for players and referee;
- gait stepping at match simulation rate, with view-side skeleton posing;
- foot trajectories and two-bone leg IK;
- body lean, pelvis motion, counter-rotation and arm swing;
- procedural action pose targets with critically damped springs;
- kick/touch boot trajectories and physical ball impulses;
- swept boot/ball collision checks;
- detail/LOD controls and data-driven gait tuning.

Therefore the next work should be validation and targeted improvements, not a wholesale rewrite.

### Priority roadmap

1. **Instrument before tuning.** Add a debug overlay/draw mode for each player's left/right foot: planted vs swing, current target, landing target, foot velocity, gait phase, core speed, pelvis height and IK reach error.
2. **Build repeatable gait tests.** Test idle, 1 m/s walk, 3 m/s jog, 6–8 m/s sprint, start/stop, 90°/180° turns, lateral shuffle, backwards movement and sudden direction changes. Record foot sliding distance during stance, foot penetration/hover, step cadence and pelvis acceleration.
3. **Validate the sim/view contract.** Compare the visible ankle positions against `LocomotionCore` world-space foot positions over replays and at different render frame rates. Rendering must never feed back into simulation.
4. **Audit action transitions.** Test pass/shot/cross/contact, receiving, dribbling, tackles, falls and get-ups for foot anchoring, support-leg stability and pose discontinuities.
5. **Add pitch contact queries.** When the pitch has slopes/unevenness, raycast each planned landing point and align the sole to the sampled surface. Keep this visual correction separate from authoritative flat-pitch ball simulation unless gameplay explicitly requires terrain physics.
6. **Improve style variation only after correctness.** Store player gait style (cadence, stride preference, arm carriage, lean, turn response) as data. Keep variation bounded and deterministic from player ID/seed; never use per-frame random noise.
7. **Profile at target scale.** Measure 22 players plus referee on low-end Android. Keep the existing detail tiers; skip expensive secondary motion and distant skeleton updates before reducing the quality of nearby players.

## Acceptance criteria

A change is not accepted because it looks good in one idle preview. It must pass:

- planted foot world position remains stable through stance (target: under 1–2 cm drift on flat pitch, excluding deliberate foot roll);
- no visible foot skating during steady walk/jog/sprint;
- no double-support violations at walking pace and no artificial hopping;
- turns and stops produce steps instead of twisting planted ankles;
- kick foot reaches the ball at the simulation's contact time;
- replay at different render FPS produces the same simulation events and ball trajectory;
- no NaN transforms, IK limb stretch, or bone-name failures;
- performance remains within the mobile frame budget with 23 visible bodies.

These are engineering targets to measure, not claims that the current build already passes them.

## Video references

The two user-provided references are:
- https://www.youtube.com/watch?v=gxtMXox27lI
- https://www.youtube.com/watch?v=OMSDSfWSuQ8

Their watch pages were not accessible to the research tool in this pass, and searching the IDs returned no metadata. Their exact techniques therefore have not been attributed or reverse-engineered here. Add titles, transcripts, or screenshots to this document once available so their content can be assessed accurately.

## Scope note

This document records the research synthesis and the architecture/validation plan for the existing P90 implementation. It does not claim that a runtime code change or a Godot editor/device test was performed.
