# P90 gameplay realism implementation and validation plan

Updated: 13 December 2026

## Implemented in this pass

- Off-ball interception now estimates player arrival using current momentum, directional turning time, acceleration, fatigue-adjusted top speed, and a reachable-speed cap instead of assuming an instant constant-speed sprint.
- Loose-ball receiver selection compares the candidate's arrival with the nearest opponent's arrival. A clearly losing race is not automatically committed unless the player is the designated receiver; anticipation still affects whether a rival reads the play.
- Ball arrival time is taken from the simulated ball path. The previous flat-distance / current-speed shortcut could be wrong when drag, spin, bounce and rolling resistance changed the trajectory.
- Procedural kick wind-up now varies by technique:
  - Side-foot placed shots use a shorter, more compact swing.
  - Driven / low / one-time shots use a longer, faster laces swing.
  - Finesse and chip shots use different swing length and rise.
  - Volley and half-volley actions use a distinct intermediate swing.
  - Ground crosses / cutbacks use a low inside-foot action; whipped and floated crosses use different swing profiles.
  - Short / one-two passes retain a compact inside-foot action; through / driven and lofted passes use a longer action and the appropriate contact surface.
- Added `MatchSim.quality_snapshot()` as a read-only per-match metrics export for regression tooling: goals, shots per 90, goals per 90, conversion, on-target rate, xG/shot, pass completion, crosses, tackles and interceptions.

## Existing gameplay systems retained

The current project already contains role-based support and attacking runs, check/third-man movement, near/far-post and diagonal runs, overlap/underlap, defensive line and marking, a first/second/third-man press structure, jockeying, counterpress transitions, interception prediction, short/long through-ball candidates, ground/floated/whipped/cutback crosses, placed/driven/finesse/chip/volley/half-volley/first-time shots, headers, and ground/chest/thigh/aerial receiving.

This pass extends the movement/technique layer rather than replacing those systems with a universal formation or press.

## Validation matrix

Run at least 100 deterministic seeds per tactical profile, with the same roster strength and match settings. Compare aggregate totals, not individual matches.

| Metric | Initial reference band | Interpretation |
|---|---:|---|
| Goals per match | 2.5–3.0 | Broad top-league calibration target |
| Total shots per match | 24–28 | Both teams combined |
| Goals / shots | 10–11% | Aggregate conversion, not a per-match target |
| Pass completion | Context-dependent | Split by zone, pressure and pass length |
| xG per shot | Context-dependent | Check shot selection and chance quality |
| Interceptions / tackles | Context-dependent | Split by defensive block and press intensity |

Required scenarios:
1. Open-play ground pass into a moving receiver, both with and without pressure.
2. Lofted through ball with a defender recovering from goal-side and another chasing from behind.
3. Ground cross and floated cross into near-post, central and far-post lanes.
4. Low, placed, driven, finesse, chip, volley and half-volley shots from repeatable locations.
5. Chest and thigh control under pressure, plus contested aerials and headers.
6. High, mid and low blocks; balanced press and counterpress; both teams using different shapes.
7. Wet and dry pitch surface, with identical random seeds.

Regression gates:
- No player may receive the same loose ball twice in one flight.
- A player cannot be selected as an interceptor if his estimated arrival is later than the ball.
- No offside player can be selected to receive a pass or cross.
- No pass/cross technique should bypass the existing ball solver or foot-contact limits.
- No single formation, player attribute or press setting should dominate every scenario.
- Compare per-team results as well as match totals to catch one-sided tuning.

## Not yet verified / remaining work

- Godot parser, runtime and visual tests have not been run in this execution environment. The edits are pushed source changes, not a verified game build.
- The procedural swing profiles do not create new motion-captured clips. A convincing dedicated double-kick / disguised second-contact animation needs an authored animation or a new procedural action state, plus visual QA.
- Body-specific receiving poses are still constrained by the existing control/chest/header action set. The simulation recognizes thigh/upper-body variants, but that is not equivalent to a fully authored thigh-control animation.
- The net remains a damped visual deformation and simplified collision response, not a cloth/finite-element simulation.
- The metrics snapshot is ready for batch tooling; a 100+ seed batch has not been executed here.
- No Supabase calls, writes, polling or new cloud dependencies were introduced.

## Recommended verification order

1. Open the project in the exact target Godot version and run the parser/import pass.
2. Fix parser/runtime errors before tuning values.
3. Run the receiving and interception scenarios above; inspect clips at normal and slow playback.
4. Run the 100-seed metrics batch and compare aggregate baselines.
5. Only then tune thresholds. Do not adjust several interacting systems from one match sample.
