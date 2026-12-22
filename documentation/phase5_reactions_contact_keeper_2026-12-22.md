# Phase 5 report — contact, reflexes and goalkeeper, 2026-12-22

Executed against `main` at `abe6ecb` (Phase 4), committed as `f89b9cc`.
Everything below was verified headless with Godot 4.7.2 on Linux by running the
new scenarios plus the full existing suite (17 tests, all green). Nothing was
tested on a GPU or on a device; the visual claims list what the owner must look at.

## What the project already had (and this phase kept)

The plan told us to check before building. Most of Phase 5's contact vocabulary
already existed from the 2026-12-13 passes and was audited, not rewritten:

- Standing tackle, slide tackle, jockey, jostle (shoulder duels with strength
  vs strength + balance resolution), shield, stumble clips, the articulated
  ragdoll fall with its own joint rods, and the balance-scaled get-up
  (`scripts/sim/contact.gd`, `decisions.gd` `_tackle_contact`, `match_sim.gd`
  `knock_down`/`stagger`, `ragdoll_body.gd`, `action_poses.gd` `_getup`).
- Keeper dives (low/high x left/right), catch, scoop, punch, jump-claim,
  smother-at-feet, throw, punt (`scripts/sim/keeper.gd`, anim_meta clips).
- Hits already move the struck body part: `jolt`/`jolt_serial` feed the view's
  spring body, and the ragdoll takes real impulses.

So this phase added the three things the plan asks for that were genuinely
missing: the human reaction-delay table, "cannot react to what he could not
have seen", and the keeper set stance + far-leg-first dive.

## The reaction-delay system

All bands live in `data/match.json` `tuning` as `[slow, fast]` seconds:

| Event | Band | Where it applies |
| --- | --- | --- |
| Expected pass to me | 0.15–0.25 | receiver holds his run after release, then adjusts |
| Deflection / unseen event | 0.25–0.40 | everyone within 12 m of the loose ball freezes their retarget |
| Shot at the keeper | 0.20–0.35 | keeper shot response (was a flat 0.11 s — superhuman) |
| Ball at head/face | 0.15–0.25 | flinch scheduled after the strike |
| Push or trip | 0.10–0.20 | recorded as the reference band; the existing balance-scaled get-up and stumble clips already live inside it |

- `TacticalAwareness.reaction_delay(sim, p, band)`: skill = reactions 70 % +
  anticipation 30 % places a player inside his band; fatigue slows everyone by
  up to +35 % at `fatigue_max`; ±12 ms gaussian jitter so a squad does not
  move as one metronome.
- `TacticalAwareness.ball_seen(sim, p)`: the ball inside roughly a ±100° arc
  of the facing is seen; within 4 m it is heard/felt (peripheral). A receiver
  with his back to the pass uses the surprise band and is marked blind; a
  blind frozen player is skipped by loose-ball chaser selection
  (`shape.gd _pick_chasers`), so the first mover is a man who watched it
  happen. Frozen players keep their last target (`_free_ball_targets`).
- `match_sim.gd`: `_surprise()` fires on `deflect()` and `body_rebound()`;
  `release()` stamps the receiver; `_pending_flinch` schedules the face-ball
  flinch on the match clock.

## The flinch

A ball striking a player above 1.35 m at > 8 m/s (`body_rebound`) schedules a
flinch after the face band: the view (`player_view.gd _flinch_pose`) turns the
head away from the ball's approach, tucks the chin, and raises both hands
between the face and where it came from, rising in ~70 ms and easing out over
the 0.45 s window. The rebound physics stay instantaneous — the wince is the
human part.

## Keeper

- Set stance: keeper cores carry `keeper_set`; while slow, each foot rests at
  37.5 % of leg length from the centre line (feet ≈ 75 % of leg length apart,
  the plan's number). The blend fades out by jogging pace and is filtered
  (0.25 s) so a planted boot never snaps sideways. The view adds the ready
  hands (elbows out, forearms forward, `player_view.gd _keeper_ready`).
- Dive drive: the plan's canon — step with the near foot, push off the FAR
  leg. `action_poses.gd _gk_dive` previously pushed off the near-side leg; the
  roles are swapped and the push-off angles follow each foot's side.
- Keeper reaction: the old `gk_reaction: 0.11` constant (scaled 0.079–0.136 s)
  was superhuman; it is now the 0.20–0.35 s band placed by skill and slowed by
  fatigue, same formula as every other event.

## Exit tests and measured values

`tests/reaction_delays.gd` (new, PASS) — band edges at both skill extremes
(unskilled ≥ 0.85 × slow end, best skilled ≤ 1.15 × fast end, fatigue ≥ +30 %),
receiver freeze seen vs blind (0.15–0.25 vs 0.25–0.40 s, blind is slower),
keeper commit in 0.20–0.35 s, surprise + vision gating (the watcher frozen but
not blind, the blind man excluded), flinch scheduled and fired after the band,
and the crowded-play exit: 900 ticks with two knots of players teleported into
each other at the centre — **min standing distance 0.636 m, max single-tick
step 0.862 m** (no clipping below 0.40 m, no teleport above 1.20 m; downed
players excluded — a man on the grass may be stepped near).

`tests/keeper_save_rate.gd` (new, PASS) — the goal-mouth balance regression:
50 lone-shooter shots, 49 on target, 48 saved (0.98). A set keeper facing an
unobstructed shooter from 9–17 m should stop nearly everything he can reach;
the assertion is the 0.60 floor — if the human reaction band ever quietly
breaks keeper balance, the rate collapses and the test fails. The reaction
change was NOT measured against the pre-phase save rate (stashing the tree
would have dragged 430 sandbox file-mode artifacts along); the honest
comparison is analytical: the commit moved ~0.15 s later, and the dive
reachability — not the commit time — decides most saves at these flight
times. Verify one full match on device before trusting the match-level save
rate.

## Not claimed

- No GPU/visual review of the new motion: the flinch (head + hands), the
  keeper set stance from a broadcast angle, and the far-leg dive push all need
  eyes on the device. F5 body inspector, then a shot at the keeper and a
  deflection into a crowd.
- The push/trip band is recorded in data but not wired to a new mechanism —
  the existing balance-scaled get-up and stumble clips already respond inside
  the band; the owner should confirm the look is enough before we author a
  dedicated delayed-recovery-step pose.
- Joint limits over a full match: enforced continuously by the same anatomy
  system Phase 1–4 tested (anatomy_limits now includes real kicks + pivots);
  the ragdoll has its own rods. A sampled full-match joint audit was not added.
- e2e_stats (live Supabase) untouched.

## Questions for the owner

1. Keeper save balance: commit is now 0.2–0.35 s like a human. If match save
   rates feel low in play, the lever is `gk_save` (multiplier), not the band.
2. The flinch currently plays on the struck man only. Want bystanders near a
   hard shot to duck too (cheap to add via the same scheduler)?
