# Architecture

Presentation-only layer. Components own visual state; gameplay, economy, persistence and networking remain outside this foundation. Reuse shared theme tokens, compose scenes instead of duplicating styles, prefer containers/anchors, and design landscape layouts separately.

## Progression and economy (2026-12-08)

- The server stores only raw totals: `profiles.xp`, `profiles.coins`. The level is derived client-side from `data/progression.json` (base 120, exponent 1.7, cap 99) so there is exactly one source of truth and no drift between a stored level and the stored xp.
- One RPC per login: `sync_profile` (supabase/migrations/0002_progression.sql) ticks `last_login` AND returns `{xp, coins}`. The home HUD makes zero additional Supabase requests on top of that.
- Welcome bonus: 500 coins granted server-side by the `handle_new_user` trigger — the client only displays what the server returns, so there is nothing to fake client-side.
- The home HUD (avatar, level, segmented XP bar, coins) is sticky above the scrolling mode grid and is fed by `SupabaseAuth.stats_loaded`. If the RPC fails, the HUD silently falls back to the last known stats (level 1 / 0 coins on a cold start).
- Design language: dark carbon + gold, angular slanted panels (`StyleBoxFlat.skew`), Rajdhani display type with a bundled Noto Sans Arabic fallback chain owned by `core/theme.gd`. No reliance on OS fonts — every device renders identically.

## Verification

- `tests/e2e_stats.tscn`: real headless login through the SupabaseAuth autoload against the live project, asserting `stats_loaded` carries the expected `{xp, coins}` (driver: `scripts/e2e_run.py`).
- `tests/capture_home.tscn`: renders the home screen under Xvfb and saves EN/AR screenshots through the real language button.
- `tests/capture_xpbar.tscn`: visual unit test of the segmented bar at 7/12 fill.
