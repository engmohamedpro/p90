# Quick Match catalogue format

Quick Match reads `res://data/football_teams.json` locally. Browsing the catalogue does not call Supabase.

The root object contains a `regions` array. Each level nests the next level:

```json
{
  "schema_version": 1,
  "regions": [
    {
      "id": "europe",
      "name": { "en": "Europe", "ar": "أوروبا" },
      "countries": [
        {
          "id": "england",
          "name": { "en": "England", "ar": "إنجلترا" },
          "flag": "🏴",
          "leagues": [
            {
              "id": "premier-league",
              "name": { "en": "Premier League", "ar": "الدوري الإنجليزي" },
              "teams": [
                {
                  "id": "club-id",
                  "name": { "en": "Club Name", "ar": "اسم النادي" },
                  "crest": "res://assets/clubs/club-id.webp"
                }
              ]
            }
          ]
        }
      ]
    }
  ]
}
```

## Fields

- `id`: stable unique identifier within its parent.
- `name`: localized object with `en` and `ar`; a plain string is also accepted.
- `flag`: optional country flag/marker shown on country cards.
- `crest`: optional project-relative texture path shown on team cards. Keep crests optimized WebP/PNG assets inside the project.
- `countries`, `leagues`, `teams`: child arrays for the next selection step.

The picker supports two independent selections (your team and opponent), resets downstream selections when an upstream choice changes, and lets the player revisit completed steps. The current committed catalogue is intentionally empty until the real dataset is supplied.
