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

Country flag fields are remote image URLs. The current offline picker deliberately shows a neutral flag marker instead of printing the URL or making an image request. Team logo URLs are retained in the data but are not downloaded by the picker.

## Future compression

If the catalogue grows, store the same JSON payloads as actual `.json.gz` files and switch the loader to GZIP decompression. Do not merely rename a plain JSON file to `.gz`. GZIP reduces download/package size, but parsed JSON still occupies memory after loading.
