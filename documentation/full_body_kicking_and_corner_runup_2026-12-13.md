# Full-body Kicking and Corner Run-up Pass — 2026-12-13

## What changed

### Shooting, passing and crossing
- Replaced the previous mostly shared kick upper-body pose with distinct shot, pass and cross weight-transfer profiles.
- The preparation phase now loads the pelvis and shoulders opposite the kicking side.
- The strike phase releases the pelvis and trunk in sequence, with a counterbalancing non-kicking arm and a bent kicking-side arm.
- Follow-through carries the trunk and arms beyond contact rather than stopping at the instant the ball leaves the boot.
- The gait core remains responsible for the actual kicking-leg trajectory and ball contact. The visual pose does not fake a second foot swing or change ball velocity.

### Corner delivery
- Corner takers now begin approximately 2 metres behind the ball rather than 0.45 metres behind it.
- After the restart wait, the taker performs a short approach run-up using the existing locomotion gait, alternating foot plants, root acceleration and shoulder counter-rotation.
- The approach ends just behind the ball, then the normal cross action begins. The restart ball and cross target logic are unchanged.

### Dribbling and moving-ball situations
- Existing dribble touches continue to use the locomotion core's timed boot-to-ball trajectory and the existing touch reaction pose.
- Passes, shots and crosses continue to aim at the predicted ball position, so moving-ball contact remains coordinated with the procedural foot swing.
- No new network calls, Supabase tables, polling or remote assets were added.

## Biomechanics used

- Instep kicking is a whole-body, proximal-to-distal sequence: pelvis/hip motion precedes rapid knee extension and foot acceleration; the support foot and trunk contribute to the transfer of momentum. Review: Kellis & Katis, *Biomechanical characteristics and determinants of instep soccer kick* (2007), https://pmc.ncbi.nlm.nih.gov/articles/PMC3786235/
- Approach angle and whether the ball is stationary or rolling change support-leg, swing-leg and upper-body kinematics. Bertozzi et al., *Foot dominance and ball approach angle affect whole-body instep kick kinematics in soccer players* (published 2025 issue; online 2022), https://pubmed.ncbi.nlm.nih.gov/35993147/
- The support leg regulates deceleration and helps coordinate pelvic and kicking-leg angular momentum. Augustus, Hudson & Smith (2021), https://pubmed.ncbi.nlm.nih.gov/34034623/
- Inside-foot passing differs mechanically from a full-instep kick: pelvis and foot orientation change to present the medial surface at contact. Levanon & Dapena (1998), https://pubmed.ncbi.nlm.nih.gov/9624652/

## Validation

- Updated `scripts/action_poses.gd`, `scripts/sim/shape.gd`, `scripts/sim/match_sim.gd`, and `data/anim_meta.json`.
- No Supabase usage was added.
- The editing environment does not have a Godot executable, so I could not run the Godot parser, headless match smoke test, or visual playback. Treat this as code committed for in-engine verification, not as a visually signed-off animation pass.

## In-engine acceptance checklist

1. Compare shots and passes from stationary, walking, jogging and sprinting approaches; check that the support foot plants beside the ball and does not slide through contact.
2. Test left- and right-foot strikes, including the weaker foot and balls arriving from different angles.
3. Compare driven shots, placed shots, short passes, through balls and crosses; the body should not use one identical upper-body gesture for all.
4. Watch a corner from the broadcast camera and a close sideline camera: taker should visibly start back, take a short run-up, plant and cross without stepping through the ball.
5. Check dribble touches while changing direction; body/arms should counterbalance without masking the ball or producing excessive torso twist.
6. Check 30 Hz simulation determinism and the existing match smoke tests after running in Godot.

## Known limitation

This is still procedural animation over the current skeleton, not motion-captured football technique. It improves sequencing, weight transfer, approach and timing, but the highest visual fidelity will come from licensed kick/pass/cross motion clips retargeted to the P90 skeleton, with procedural foot IK retained to keep contact aligned to the live ball.
