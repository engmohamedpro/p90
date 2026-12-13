# P90 football realism pass — 13 December 2026

## Research basis
- Elite-player scanning is context-dependent and associated with a small positive relationship to pass completion; pressure constrains scanning. Frontiers in Psychology (2020): https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2020.553813/full
- Defensive success is linked to local pressure and coordinated compactness around the ball, not simply squeezing the entire team. Bundesliga tracking study (153 matches): https://journals.sagepub.com/doi/10.1177/17479541231172695
- Defensive coordination patterns include first-defender pressure with nearby teammates covering the ball and dangerous space. Frontiers in Psychology (2021): https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2021.798201/full
- Passing mechanics differ by foot surface and body orientation; inside-foot passes trade peak speed for directional control. https://pubmed.ncbi.nlm.nih.gov/9624652/
- Soccer biomechanics review covering kicking and equipment: https://pubmed.ncbi.nlm.nih.gov/9596356/

## Applied
- Goal net shader now combines a local impact cup with an outward travelling damped wave, driven by elapsed time in the stadium update.
- Goal collision response now damps the back, side and roof panels while preserving enough ball motion for a natural settle inside the goal.
- Through-ball candidate generation evaluates short split passes and longer channel passes independently, considering runner speed, defender recovery, lane safety and passing attributes.
- Added a low driven ground-cross trajectory alongside existing floated/whipped deliveries.
- Receiving anticipation now considers aerial trajectories up to 2.35 m and allows upper-body control up to 2.25 m. Higher balls remain available to the existing header duel logic.

## Existing systems retained
- P90 already includes role-based support runs, staggered near/far-post and diagonal runs, defensive line/marking, pressing and cover, jockeying, interception prediction, pass risk scoring, first-time passes, placed/driven/finesse/chip/volley/half-volley shots and heading.
- This pass extends those systems rather than replacing them with a universal high press or one dominant passing style.

## Validation and limits
- Source-level edits only. Godot runtime/parser and visual scene testing were unavailable in the execution environment; this is not a verified in-engine build.
- No motion-capture clips were introduced. Player movement remains procedural and attribute/context driven.
- Net response is a damped visual deformation plus simplified ball/net collision, not a finite-element cloth simulation.
- No Supabase requests, writes or polling were added.
