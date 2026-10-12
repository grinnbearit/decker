# Decker

A small Haskell learning project that scrapes the set name, edition code, and
release date from [Scryfall's sets page](https://scryfall.com/sets), and downloads
bulk card data for later processing.

## Run it

You'll need GHC 9.6 or newer and Cabal.

```sh
cabal run scrape-sets
```

This writes `sets.json` in the current directory:

```json
[{"code":"fra","name":"Reality Fracture","released_at":"2026-10-02"}]
```

Headers and unrelated table rows are ignored. A row containing a `set-name-text`
class or a `/sets/` link is treated as a set row. If it has an unexpected number
of cells, a missing or empty name/code, or an invalid release date, the scraper
reports the HTML table row number and reason and leaves `sets.json` untouched.
It also fails if no sets are found.

Build both executables and run the tests with:

```sh
cabal build all
cabal test
```

## Fetch card data

```sh
cabal run fetch-cards
```

This follows Scryfall's bulk-data metadata and streams the compressed Default
Cards JSONL file to `data/cards.jsonl.gz`. Each line is one complete card object,
so a later parser can process the file incrementally instead of loading the
entire dataset into memory. The `.part` temporary file is renamed only after a
successful download, preventing an interrupted request from looking complete.

The metadata used for the download is saved to `data/cards-metadata.json`. On
later runs, the download is skipped when both the card file exists and its saved
metadata matches Scryfall's current bulk version. A missing or invalid manifest
causes a safe full refresh.

## Why JSON?

JSON is the most boring choice here, in a good way. The `aeson` package is the
standard Haskell JSON library and maps naturally onto typed records. Haskell
does have EDN packages, but there is no EDN library with the same ecosystem
status as Clojure's built-in reader or Haskell's `aeson`.

## Project layout

- `app/Main.hs` fetches the sets page and writes `sets.json`.
- `app/FetchCards.hs` streams bulk card data and manages its saved metadata.
- `src/Scryfall.hs` defines sets and the pure `parseSets` HTML parser.
- `src/Scryfall/BulkData.hs` defines the bulk metadata and its JSON encoding.
- `test/Main.hs` checks HTML parsing and bulk metadata decoding and encoding
  without making network requests.

That boundary is a useful first Haskell pattern: keep the impure shell small and
put parsing and domain logic in a pure core.
