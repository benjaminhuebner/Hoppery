# Hoppery Catalog

This folder holds the curated part of the Hoppery catalog: hand-checked text for popular apps, the featured
stories and the editorial collections. A build script merges it with public Homebrew and CaskFlow data into one file
that the app understands (`CuratedCatalog`, schema v1, in `BrewCore/Models/CuratedCatalog.swift`).

```
Catalog/
  entries/<kind>-<token>.json   one curated entry per app or command line tool (source of truth)
  editorial.json                featured stories and collections for Discover (source of truth)
  catalog.json                  generated, pretty-printed; the Hoppery API serves it as /v1/catalog.json
Tools/catalog-seed/build_seed.py
Packages/HopperyKit/Sources/BrewCatalog/Resources/SeedCatalog.json   generated, minified; bundled in the app
```

Don't edit `catalog.json` or `SeedCatalog.json` by hand. Change the sources and rebuild.

## Rebuild

```sh
python3 -I Tools/catalog-seed/build_seed.py --cache ~/.cache/hoppery-seed
```

Python 3.9 or later, standard library only. `-I` runs Python isolated, which matters because the script reads
downloaded files.

| Option | Effect |
|---|---|
| `--cache DIR` | Keep downloads in `DIR` and reuse them on later runs. Without it, everything is downloaded to a temporary folder. |
| `--refresh` | Download again even if the cache has a copy. Use this before a release. |
| `--offline` | Never download; fail if a cached file is missing. |
| `--check` | Validate everything but write nothing. Use this in CI and before opening a pull request. |
| `--todo FILE` | Also write the most installed apps and tools that have no curated entry yet (candidates for new entries). |
| `--todo-limit N` | Items per kind in `--todo` (default 50). |
| `--strict` | Treat warnings as errors. |
| `--entries`, `--editorial`, `--seed-output`, `--catalog-output` | Override the default paths. |
| `--max-seed-bytes N` | Size budget for the seed (default 1,500,000). |

Set `SOURCE_DATE_EPOCH` to pin `generatedAt` for byte-identical rebuilds. The script exits with status 1 and writes
nothing when any check fails, and it lists every problem at once.

### Inputs

| Cache file | Source |
|---|---|
| `cask.json`, `formula.json` | `https://formulae.brew.sh/api/{cask,formula}.json` |
| `analytics-cask-install-30d.json` | `https://formulae.brew.sh/api/analytics/cask-install/30d.json` |
| `analytics-install-on-request-30d.json` | `https://formulae.brew.sh/api/analytics/install-on-request/30d.json` |
| `caskflow-categories.json`, `caskflow-app_identities.json` | Release assets of [CaskFlow](https://github.com/alielsokary/CaskFlow) (MIT) |

The Homebrew data is used to check that every referenced app exists and isn't disabled, and the analytics rank the
`--todo` list. CaskFlow provides the bulk data described below.

## Output

`catalog.json` and `SeedCatalog.json` contain the same object:

| Key | Content |
|---|---|
| `schemaVersion` | `1` |
| `generatedAt` | ISO 8601 UTC timestamp |
| `apps` | Curated entries keyed by AppID (`cask:rectangle`, `formula:jq`). The `id` and every `_` key are removed. |
| `categories` | `cask:<token>` → Hoppery categories, primary first. From CaskFlow, then overridden by curated entries (which also add `formula:` keys). |
| `bundleIdentifiers` | `cask:<token>` → bundle ID. From CaskFlow app identities (read from the real app bundles); for app casks CaskFlow doesn't cover, the cask's single `uninstall quit` ID. Curated `bundleIdentifier` values win. |
| `iconTokens` | Cask tokens that have a CaskFlow icon at `https://cdn.jsdelivr.net/gh/alielsokary/CaskFlow@icons/<token>.png` |
| `collections`, `stories` | From `editorial.json` |

The seed must stay under 1.5 MB; the build fails otherwise.

CaskFlow categories map to Hoppery categories like this (secondary categories are appended, duplicates dropped):

| CaskFlow | Hoppery | CaskFlow | Hoppery |
|---|---|---|---|
| developerTools | developer-tools | securityPrivacy | security |
| browsers | browsers | financeCrypto | finance |
| communication | communication | cloudStorage | networking |
| productivity | productivity | scienceEducation | education |
| utilities | utilities | menuBar | menu-bar |
| designGraphics | design | officeTools | productivity |
| audioMusic | music-audio | screensaverWallpaper | utilities |
| videoMedia | photo-video | ai | ai |
| games | games | other | other |

A new CaskFlow category without a mapping produces a warning and is skipped.

## Curated entries

One file per app in `entries/`, named `<kind>-<token>.json` where kind is `cask` or `formula`
(`cask-rectangle.json`, `formula-python@3.15.json`, `cask-logi-options+.json`).

```json
{
  "id": "cask:rectangle",
  "subtitle": "Snap windows with keys or drag",
  "description": "Rectangle moves and resizes windows with keyboard shortcuts or by dragging them to screen edges and corners. It covers halves, thirds, quarters, maximize and moving windows between displays.\n\nIt is based on the discontinued Spectacle app. A separate Rectangle Pro app adds more layouts and features.",
  "categories": ["utilities", "menu-bar"],
  "tags": ["window-management", "keyboard-shortcuts", "snapping"],
  "developer": "Ryan Hanson",
  "isOpenSource": true,
  "_sources": ["https://rectangleapp.com/", "https://github.com/rxhanson/Rectangle"],
  "_checkedAt": "2026-09-24"
}
```

| Field | Required | Rules |
|---|---|---|
| `id` | yes | AppID; must match the file name and exist in Homebrew's data (not disabled). Fonts aren't curated. |
| `name` | optional | Display name override when Homebrew's cask name is wrong, too long or starts with the developer, which the product page shows right under the name (e.g. "Firefox" for "Mozilla Firefox", "AppCleaner" for "FreeMacSoft AppCleaner"). Use the app's own name, as in Finder. At most 40 characters. |
| `subtitle` | recommended | At most 30 characters, concrete, no final period, no em dash. Think App Store subtitle: what it does, not how good it is. |
| `description` | recommended | 1 to 3 short paragraphs separated by one blank line (`\n\n`), at most 900 characters. What it does, then who it's for and notable facts (works offline, needs an account). One paragraph is enough when that's all there is. Never mention open source, free (as a price), prices, plans or licenses, and leave out paid tiers, subscriptions, add-ons and other editions ("Raycast Pro adds …", "The optional Powerpack adds …"): a reader takes them as included. Don't name the developer or say again what the subtitle or the product page already shows (the developer is linked under the subtitle, "Updates itself" is a fact of its own, and an `appStoreID` shows an "App Store" tag, so the text doesn't say the app is in the Mac App Store). |
| `categories` | recommended | Known `AppCategory` raw values, primary first. For casks the primary must be an app category, for formulae a command line category (both lists are read from `AppCategory.swift`). |
| `tags` | recommended | 3 to 6 lowercase tags, words joined with `-`. |
| `developer` | recommended | Company or person, verified. Leave it out when you can't verify it. |
| `isOpenSource` | optional | Only when known. Source-available licenses (Commons Clause, CC BY-NC, SSPL) are not open source: leave the field out. The field is data only, no text mentions it. |
| `bundleIdentifier` | optional | Only to correct the bulk data. |
| `appStoreID` | optional | Mac App Store `trackId` when the same bundle ID is listed there (iTunes lookup, `kind == "mac-software"`). |
| `iconURL`, `screenshots` | optional | `https` URLs. Add screenshots only after checking that each one shows the real app interface. |
| `editorsNote` | optional | At most 300 characters. |
| `_anything` | optional | Workflow metadata, ignored by the build: `_sources` (URLs consulted), `_checkedAt` (date), `_notes`. |

Unknown fields without a `_` prefix fail the build, so typos don't disappear silently.

## Copy rules

The build enforces these for every subtitle, description, editor's note, story and collection:

- No exclamation marks and no emoji.
- None of these words or their forms: powerful, seamless, supercharge, unlock, effortless, revolutionary,
  game-changer, cutting-edge, robust, elevate, unleash, all-in-one, next-level.
- At most one em dash per text (none in titles and subtitles). Use commas and full stops instead.
- No double spaces or stray whitespace.

`swift test` (`CatalogCopyTests` in `Packages/HopperyKit`) also fails on price and license words in every entry and
in `editorial.json`: "open source" (also "open-source", "opensource", "OSS", "FOSS"), "free" as a price (hyphenated
words such as "distraction-free" and "free up space, disk or memory" are fine), price, priced, pricing, paid, license
and licence, GPL, MIT license and Apache. Hoppery's users don't care how an app is licensed or paid for.

The checker can't catch everything. Also avoid: claims you can't verify, comparisons like "the best", "not X, but
Y" constructions, and filler such as "whether you're a beginner or a pro". When unsure, say less. Use the
typographic apostrophe (’).

## Translations

Every text a reader sees can carry translations beside the English, as `localizations.<language>` with the same field
names. An entry translates `subtitle`, `description` and `editorsNote`, a story `eyebrow`, `title` and `body`, a
collection `title` and `subtitle`. The app shows the translation for the language it runs in and the English for
any field without one.

```json
{
  "id": "cask:rectangle",
  "subtitle": "Snap windows with keys or drag",
  "description": "Rectangle moves and resizes windows …",
  "localizations": {
    "de": {
      "subtitle": "Fenster per Tastatur oder Ziehen anordnen",
      "description": "Rectangle verschiebt Fenster …"
    }
  },
  "categories": ["utilities", "menu-bar"]
}
```

Languages the build accepts: `de`, `fr`. A translation says the same as the English, nothing more. The copy rules
below hold for it too, with longer limits: subtitle 34 characters, description 1,100, editor's note 400, story title
60, collection title 48 and subtitle 90. When you change an English text, change its translations in the same edit.

- German uses „ “ quotes and no apostrophe before a genitive s, and none of these words or their forms:
  leistungsstark, nahtlos, mühelos, revolutionär, bahnbrechend, entfesseln, All-in-One, maßgeschneidert, ganzheitlich,
  einzigartig, spannend, Gamechanger, „auf das nächste Level“.
- French uses « » quotes with a no-break space (U+00A0) inside, a no-break space before : ; ?, the apostrophe ’, and
  none of these words or their forms: puissant, révolutionnaire, sans effort, sans accroc, tout-en-un, incontournable,
  de pointe, booster, ultime, « changer la donne », « niveau supérieur ».

## Editorial

`editorial.json` has two arrays. App lists use the key `apps`, matching the coding keys of `EditorialCollection`
and `FeaturedStory`.

```json
{
  "stories": [
    {
      "id": "first-apps",
      "eyebrow": "GET STARTED",
      "title": "Three small apps for a new Mac",
      "body": "Rectangle snaps windows into place, Maccy remembers what you copied, and Stats shows CPU and memory in the menu bar.",
      "apps": ["cask:rectangle", "cask:maccy", "cask:stats"],
      "tint": "#2D4A3E"
    }
  ],
  "collections": [
    {
      "id": "command-line-basics",
      "title": "Command Line Basics",
      "subtitle": "Tools many Mac developers install first",
      "apps": ["formula:git", "formula:gh", "formula:wget", "formula:jq", "formula:ripgrep", "formula:fd"],
      "style": "list",
      "requiresFormulae": true
    }
  ]
}
```

Stories:

- `id`: lowercase slug, unique.
- `eyebrow`: one of `GET STARTED`, `WORKFLOW`, `NEW ON HOMEBREW`, `FOR DEVELOPERS`, `MENU BAR`, `PRIVACY`.
- `title`: at most 48 characters. `body`: one or two sentences.
- `apps`: 1 to 3 AppIDs; the first is the hero app.
- `tint`: optional `#RRGGBB`, muted, with at least 4.5:1 contrast against white text (checked). Avoid purple and
  cyan.
- `imageURL`: optional https URL; without it the app composes the card from the hero app.

Collections:

- `id`: lowercase slug, unique. `title`: at most 40 characters; `subtitle`: at most 70.
- `apps`: 6 to 14 AppIDs, no duplicates.
- `style`: `shelf` (default), `grid` or `list`.

Anything that features a formula must set `requiresFormulae: true`, so people who only see Mac apps never get a
command line tool. Apps referenced in editorial content should have a curated entry; the build warns when one is
missing.

## Adding or updating entries

1. Pick candidates from `--todo` output: popular, not yet curated, not disabled.
2. Research from primary sources: the homepage, the GitHub repository and license, the Homebrew cask or formula. Put
   the URLs you used in `_sources`.
3. Write the entry, then run `python3 -I Tools/catalog-seed/build_seed.py --cache <dir> --check`.
4. Rebuild without `--check` and commit the entry together with the regenerated `catalog.json` and
   `SeedCatalog.json`.

## Current contents

Built on 2026-11-14 from Homebrew data of that day and CaskFlow release `caskflow-v2026.11.13`:

- 165 curated entries: 119 Mac apps (the most installed GUI casks of the last 30 days, without fonts, drivers, SDKs,
  JDKs, CLI-only packages and deprecated casks, plus Alfred, The Unarchiver, Amethyst and Loop for the collections)
  and 46 of the most requested formulae.
- 6 stories and 10 collections.
- 4,999 category assignments, 3,940 bundle identifiers and 4,561 icon tokens.
- `SeedCatalog.json` is about 510 KB.
