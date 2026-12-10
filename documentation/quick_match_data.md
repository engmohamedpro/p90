# Shared offline football catalogue

`DataManager` is registered as an autoload in `project.godot`. It reads local JSON files only; catalogue browsing does not call Supabase.

## Source files and schema

| File | Records | Fields |
|---|---:|---|
| `data/shared/countries.min.json` | 124 | `id`, `name`, `flag`, `continent` |
| `data/shared/competitions.min.json` | 618 | `id`, `name`, `type`, `group`, `url`, `countryId`, `country` |
| `data/shared/teams.min.json` | 6,272 | `id`, `name`, `logo`, `countryId`, `competitionId`, `marketValue` |

These files are minified JSON, not GZIP files. Their `.min.json` suffix means whitespace-minified JSON; they are still plain UTF-8 text.

## Quick Match data flow

1. Load countries and competitions when the Quick Match catalogue is requested.
2. Group competitions by `countryId`, and expose only records whose `type == "League"`.
3. Group countries by their source `continent` key.
4. Load the teams dataset only when a player opens the Team step for a selected league.
5. Filter clubs by exact `competitionId`, sort by club name, and cache that league's result.

The teams file is therefore not parsed during the initial region/country/league browsing. Once opened, the parsed source is cached in memory and each league's filtered list is cached separately. No Supabase requests or background polling are used.

## Data validation snapshot

The current files contain 124 unique countries, 618 unique competitions (473 classified as leagues), and 6,272 unique teams. All competition country IDs resolve to a country, all team competition IDs resolve to a competition, and all 124 countries have at least one competition. Thirty-one league records currently have no teams linked; those leagues will show an empty state rather than a broken selection.

Country flag fields and team logo fields are HTTPS image URLs. Quick Match now displays them through the `ImageCache` autoload. Downloads are throttled to three concurrent requests, duplicate in-flight URLs are de-duplicated, and successfully decoded images are cached under `user://p90_image_cache` for later sessions. Failed or unavailable images keep a readable flag/football fallback. The image cache uses ordinary HTTPS requests only; it does not call Supabase. The first visit to a country/team list therefore needs an internet connection, while previously cached images can load offline.

## Future compression

If the catalogue grows, store the same JSON payloads as actual `.json.gz` files and switch the loader to GZIP decompression. Do not merely rename a plain JSON file to `.gz`. GZIP reduces download/package size, but parsed JSON still occupies memory after loading.


## Remote image behavior

- Country flags are shown at approximately 38 × 26 logical pixels; team crests at 38 × 38.
- Only images needed by the currently displayed picker list are requested.
- At most three image requests run at once, and repeated URLs share one in-flight request.
- PNG/JPEG/WebP response bytes are decoded by Godot and saved as local PNG cache entries keyed by the source URL hash.
- If the host blocks hotlinking, the device is offline, or a URL is invalid, the picker keeps its fallback icon rather than blocking team selection.

## Squad database (players.json.gz) and the live match

`data/shared/players.json.gz` is the 173k-player squad database (a gzip stream of the plain JSON array, not a renamed file). At app start `DataManager.warm_players()` decompresses and parses it on a background thread — the gzip trailer's 4-byte ISIZE field supplies the exact decompressed length — and folds it into a per-team index of compact text rows, then drops the 49 MB raw payload. The auth gate shows a small "PREPARING PLAYER DATABASE" line while this runs. Quick Match kickoff can hold on that warm-up briefly; it never blocks the boot flow itself.

Selecting two clubs and pressing KICK OFF now arms `MatchSession` (the `core/match_session.gd` autoload) with both clubs and enters `res://scenes/match.tscn`, the broadcast match engine. The session builds a match cfg (real club names and short codes over the shipped `data/match.json` base) and a roster from the strongest available players per formation slot (position buckets with fallbacks, market value ordering; a handful of clubs with tiny squads get filler names so every fixture still fields a full XI). `scripts/main.gd` consumes that instead of the demo data when a session is armed, and an Exit button in the match HUD returns to the portrait home flow.
