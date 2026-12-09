# Shared football catalogue

The shared offline Data Manager is registered as the `DataManager` autoload in `project.godot`.

## Countries and competitions

Source file: `res://data/shared/countries.json.gz`

The file is a GZIP-compressed UTF-8 JSON array. The Data Manager decompresses and parses it on first access, then caches the parsed source and the Quick Match view in memory. No Supabase request is made.

Each country record uses:
- `id`
- `name`
- `flag`
- `continent`
- `competitions` (array)

Competition records use `id`, `name`, `type`, `group`, and `url`.

Quick Match maps the source continents into its region step, then filters each country's competitions using the exact condition `type == "League"`. Cup, Playoffs, Super Cup, and other competition types are intentionally excluded from this flow.

## Quick Match selection shape

The Data Manager adapts the source catalogue to the picker shape:

```json
{
  "regions": [
    {
      "id": "europa",
      "name": { "en": "Europe", "ar": "أوروبا" },
      "countries": [
        {
          "id": "country-id",
          "name": "Country name",
          "flag": "🏳️",
          "leagues": [
            {
              "id": "league-id",
              "name": "League name",
              "type": "League",
              "teams": []
            }
          ]
        }
      ]
    }
  ]
}
```

The teams array remains empty until the club dataset is added. The picker supports two independent selections (your team and opponent), resets downstream selections when an upstream choice changes, and lets the player revisit completed steps.

## Adding future datasets

Use `DataManager.load_gzip_json(path)` for additional compressed JSON datasets. It caches parsed results by resource path. Keep shared, mode-independent data under `data/shared/`; keep mode-specific datasets under `data/modes/` and load them only when that mode is entered.
