# assets/presets.json

The radio settings, default scope and suggested channels usual in each country, by ISO 3166-1 alpha-2
code. The app reads it at start (`lib/src/radio/preset_table.dart`) and offers a change of radio
settings only from it. It has no network permission, so the file changes with a release only.

## What enters the file

- A preset (country or sub-area) only when two independent sources agree on all four values:
  frequency (kHz), bandwidth (Hz), SF and CR. The sources go in `sources` next to it.
- Several presets and none for the whole country (Portugal, Australia): the app offers no change.
- A default `scope` only where the country's own community documents it. Never a parent such as `eu`.
- `channels` only where the country's own page names them. Suggestions; the app never joins them.
- A sub-area whose values are not on record from two sources is listed with `presets: []` and a
  `note`, so the split is known.
- Never a power value. Never a guessed value: leave it out.

Research: `planning/newcomer-app/presets-by-location-20261219.md` in the Mesh-Health workspace.

## Before each release

1. `dart run tool/check_presets.dart` (no network): every record by the app's rules, and the records
   checked more than six months ago. A record with a problem is left out by the app, so fix it.
2. By hand, with network (not in the tests): fetch the official app's list at
   `https://api.meshcore.nz/api/v1/config` and the CC0 catalogs `marcelverdult/meshcore-regions` and
   `marcelverdult/meshcore-channels`, and diff them against this file. New or changed presets and new
   country codes are leads for a person to check against the country's own community page; the
   catalogs are harvests, never a source on their own.
3. Update `checked` on each record that was re-read.
