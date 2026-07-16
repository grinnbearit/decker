# Decker

A small Haskell learning project that scrapes the set name, edition code, and
release date from [Scryfall's sets page](https://scryfall.com/sets).

## Run it

```sh
cabal run scrape-sets
```

This writes `sets.json` in the current directory:

```json
[{"code":"fra","name":"Reality Fracture","released_at":"2026-10-02"}]
```

Run the parser tests with:

```sh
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

The program is split into two parts:

- `main` performs effects: HTTP in and a file out. This lives in `IO`.
- `parseSets` is a pure function from HTML text to either an error or a list of
  sets. It can be tested without the network.

That boundary is a useful first Haskell pattern: keep the impure shell small and
put parsing and domain logic in a pure core.
