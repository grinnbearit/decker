# Decker

Decker uses Scryfall card data to convert decklists into Tabletop Simulator
objects, with reusable hosted artwork sheets.

## Incremental Clojure rebuild

The `Clojure` branch parses decklists, streams plain or gzipped JSONL card data, and
looks up exact Arena printings using in-memory Datomic. Printing selection,
downloads, image rendering, and TTS generation
still use the Haskell implementation described below.
See [the rebuild plan](docs/clojure-rebuild.md) for the baseline and checkpoints.

Use Java 17+ and Leiningen. Clojure 1.12.6 is pinned in `project.clj`.
From the project root:

```sh
lein test
lein repl
```

The first command runs the Clojure tests. In the REPL started by the second:

```clojure
(require '[decker.decklist :as decklist])

(decklist/parse-mtgo "4 Icatian Javelineers\n20 Plains")
;; => [{:line 1 :quantity 4 :name "Icatian Javelineers" :printing nil}
;;     {:line 2 :quantity 20 :name "Plains" :printing nil}]

(decklist/parse-arena "2 Island (RQS) 55")
;; => [{:line 1 :quantity 2 :name "Island"
;;      :printing {:set "rqs" :collector-number "55"}}]

(decklist/parse-arena (slurp "examples/arena.txt"))
```

Choose the parser for the input format: `parse-mtgo` reads `count name`, while
`parse-arena` requires `count name (SET) collector-number` on every row.
MTGO treats everything after the count as the name; it does not infer printings.
Both functions accept text and return a vector of maps. Invalid input throws
`ExceptionInfo` with a readable message and structured `ex-data`, including the
source line when applicable. More examples are in [dev/decker/repl.clj](dev/decker/repl.clj).

To look up a printing from the ten-card Scryfall fixture:

```clojure
(require '[decker.card-file :as card-file]
         '[decker.card-store :as store]
         '[decker.catalogue :as catalogue])
(def cards (card-file/read-cards "test/fixtures/cards.jsonl"))
(def entry (first (decklist/parse-arena "2 Island (RQS) 55")))
(def catalogue-store (store/open-memory cards))
(:id (catalogue/lookup-printing entry (:db catalogue-store)))
;; => "island-55"

;; When finished exploring:
(store/close! catalogue-store)
```

`open-memory` imports normalized card maps into a fresh, temporary catalogue.
Lookup takes its immutable `:db` value and returns the same card-map shape as
the reader, including ordered faces. Close the catalogue after use; scripts
should do this in `finally`. Disk persistence and snapshot refresh are later steps.

`read-cards` collects a small UTF-8 JSONL file into a vector. For large files,
use `reduce-cards` to accumulate only what you need:

```clojure
(card-file/reduce-cards (fn [n _card] (inc n)) 0 "test/fixtures/cards.jsonl")
;; => 10

;; Count the downloaded snapshot without collecting the cards:
(card-file/reduce-cards (fn [n _card] (inc n)) 0 "data/cards.jsonl.gz")
```

Both functions expect one JSON object per line and decompress paths ending in
`.gz`. They trust the snapshot's field structure; blank lines fail naturally in
the JSON parser. Row decoding failures retain the path, physical line number,
and original cause. The reader closes on completion, failure, or early termination
with `reduced`. A full reduction also reads through the gzip integrity checks.
`parse-card-line` still lets you inspect one JSON object's conversion directly.
Batched Datomic import is the next step; `open-memory` still accepts a small
collection of cards.

The existing fetcher saves Scryfall's bytes directly. The planned Clojure fetcher
will validate the snapshot contract before publishing a file; readers will
continue to trust that contract. See [the rebuild plan](docs/clojure-rebuild.md#streaming-jsonl-reader).

Lookup checks the English printing's set and collector number before comparing
names. This lets it distinguish a missing printing from a name typo at a known
printing. A name mismatch reports the decklist line and the actual card name.

### Datomic learning experiment

The optional experiment imports the same ten-card fixture into an in-memory
Datomic Local database:

```sh
lein with-profile +datomic run -m decker.datomic-experiment
lein with-profile +datomic test
```

See [the walkthrough](docs/datomic-experiment.md) for REPL steps, the two Datalog
queries, equivalent SQL, and the tradeoffs being explored.

### Haskell reference implementation

The following commands and documentation describe the existing Haskell version,
which remains runnable during the rebuild. It scrapes set names, edition codes,
and release dates from [Scryfall's sets page](https://scryfall.com/sets), and
downloads bulk card data for the conversion workflows.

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

Build all executables and run the tests with:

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

## Convert a plain decklist to Arena format

Fetch the card snapshot once with `cabal run fetch-cards`. For name-only lists,
also run `cabal run scrape-sets` to create the set dates used for selection.
Both conversion programs work offline against those files. The Arena file is
the boundary between selecting printings and generating a TTS object: you can
inspect, edit, and reuse it independently.

For a name-only list such as:

```text
4 Icatian Javelineers
3 Icatian Infantry
20 Plains
```

choose an inclusive range of sets and optionally skip individual sets:

```sh
cabal run deck-to-arena -- examples/plain.txt \
  --oldest fem --newest mir --skip chr \
  --output icatian.arena.txt
```

This writes only `icatian.arena.txt`, containing resolved printings and
quantities. Keep it to reproduce those choices after updating the card snapshot.
By default the output keeps the input's basename and is written in the directory
where you run the command: `decks/FEM/Creeping Bloom.txt` becomes
`Creeping Bloom.arena.txt` in the current directory. Use `--output` to choose
another path. Card images are not required at this step.

After writing the Arena file, the command prints each set used and its card-copy
count, largest first (ties by set code). Counts include all copies and artwork
variants, rather than just distinct card names. This gives immediate feedback
for adjusting selection: if `SUM` appears, rerun the original plain decklist with
`--skip sum` to choose other eligible printings. Rerun the plain input, since
explicit printings in an Arena file are preserved even when their set is skipped.

Both converters also show an image-quality breakdown for the whole deck and
within each set. For example:

```text
Sets used (card copies):
  NEW: 5 (highres_scan: 3, lowres: 2)
  OLD: 3 (unknown: 3)
Image quality (card copies):
  highres_scan: 3
  unknown: 3
  lowres: 2
```

These are Scryfall's `image_status` values: `highres_scan`, `lowres`,
`placeholder`, and `missing`. Absent or null metadata is reported as `unknown`;
new status values are preserved. Counts include every card copy, counting a
double-faced card once. Quality describes the downloaded metadata, not a fresh
inspection of the image URL. See the [Scryfall field definitions](https://github.com/scryfall/api-types/blob/main/src/objects/Card/CardFields.ts).

Selection rules:

- Set bounds use release dates from `sets.json`, including both endpoints.
  Omitted bounds are open; repeat `--skip` to exclude multiple set codes.
- Each name-only card uses its newest eligible set containing an English paper
  printing. This includes special/promo sets unless you exclude them.
- Copies cycle through distinct illustration IDs in that set, in collector
  number order. Duplicate rows continue the cycle. When illustration IDs are
  absent, image URLs identify artwork. Same-day set ties prefer `--newest` if
  applicable, then alphabetical set code.
- Arena rows retain their set and collector number, even outside the chosen
  range. The name must match that printing. Mixed exact/name-only lists work.
- Names and set codes are case-insensitive. Collector numbers remain text,
  including suffixes such as `12a`. Multi-face cards accept the full name or
  the first face's name.

## Build reusable set sheets

Generate a set's artwork once, upload it to Google Drive, and reuse it across
decks. The generator reads the downloaded card snapshot and fetches its images:

```sh
cabal run set-to-sheets -- FEM
```

This writes `fem.sheets.json` and PNGs such as `fem-001.png` **in the
`sheets` directory under the current working directory**, creating it if needed.
Each RGB PNG is a 10×7 grid with 69 usable slots and a
reserved final cell. Cells are 400×560 pixels, making each sheet 4000×3920;
187 single-faced printings fit in three sheets. English paper printings are
sorted by collector number. Every artwork/printing is retained, even if another
printing has the same illustration; identical source image URLs share a slot.
Double-faced cards occupy two slots, while split cards use their shared image.

Source images are cached in `data/images`, so interrupted runs can reuse completed
downloads. Use `--cards FILE`, `--cache DIR`, or `--output DIR` to change these
locations. Missing images and failed downloads stop generation; the index is
written only after all sheets succeed. Completed PNGs and cached images remain
available after a failed run.

If a download fails with `certificate has unknown CA` and your shell sets
`SSL_CERT_FILE` to a custom CA bundle, that bundle replaces Haskell's system
certificate store. On macOS, try the system store for just this command:

```sh
env -u SSL_CERT_FILE cabal run set-to-sheets -- drk
```

This keeps certificate verification enabled and leaves your shell configuration
unchanged. Cached downloads are reused. If the custom bundle is required for
your network, update it with the appropriate trusted CA certificates instead.

Upload the sheet PNGs and a card-back PNG to Drive and make them readable by your
players. In `sheets/fem.sheets.json`, fill in each sheet's `url` and `back_url`:

```json
"sheets": [
  {
    "file": "fem-001.png",
    "url": "YOUR_PUBLIC_SHEET_IMAGE_URL",
    "back_url": "YOUR_PUBLIC_CARD_BACK_IMAGE_URL",
    "columns": 10,
    "rows": 7
  }
]
```

The back is a single card image, shared by every slot on that sheet. Reuse the
same uploaded back URL across sheets, or choose a different back for each sheet.
New indexes leave both URLs `null`; both must be filled in for any sheet a deck
uses. For older indexes, add `back_url` to each sheet entry. The bundled indexes
explicitly retain the previous back URL until you replace it with your own.

Use the kind of Drive image URL you've verified in TTS; a browser preview link
may return an HTML page instead of image bytes. Uploading and sharing are manual
in this version. Only the PNGs need hosting; keep the index locally. Leave its
generated card IDs and slots unchanged. Names and rules text come from the card
snapshot when a deck is built, independently of its artwork sheet.

Keep published sheets and indexes together. PNG filenames use the set code and
page number. Generation refuses to replace an existing index, preserving any URLs
you've entered. For a new edition, use `--output another-directory` and upload
new files without replacing the old Drive images. Existing decks continue to
reference their original sheets. TTS loads a whole sheet even if a deck uses
only one of its cards.

## Convert an Arena decklist to Tabletop Simulator

An Arena list already specifies every printing, so it can go directly to TTS:

```text
2 Island (RQS) 55
2 Island (RQS) 56
```

```sh
cabal run set-to-sheets -- RQS
# Upload the PNGs and fill in sheets/rqs.sheets.json's URLs, then:
cabal run arena-to-tts -- examples/arena.txt \
  --name "Islands" --output islands.json
```

Or use the result of the first program:

```sh
cabal run arena-to-tts -- icatian.arena.txt \
  --name "Icatian deck" --output icatian.json
```

The converter reads the deck's set codes and automatically loads the corresponding
lowercase indexes from **`./sheets`**: a deck using FEM and
MIR loads `sheets/fem.sheets.json` and `sheets/mir.sheets.json`. Repeated cards and set codes
load each index only once; unrelated indexes are ignored. The summary from
`deck-to-arena` tells you which sets to prepare. All missing index paths are
reported before scanning card data or replacing the output.

To keep your indexes together elsewhere, specify one directory:

```sh
cabal run arena-to-tts -- icatian.arena.txt --sheets-dir data/sheets
```

For specially named or versioned indexes, `--sheets FILE` replaces automatic
discovery; repeat it for every index you want to use. When explicit indexes are
given, `--sheets-dir` is ignored.

Each copy references its
printing's slot, so twenty copies need only one hosted image. Multiple sheets
and sets can contribute to one deck. Only referenced sheets need upload URLs.
Missing printings, invalid slots, overlapping indexes, and missing URLs fail
before the output is replaced, with no fallback to Scryfall images.

This writes only the TTS Saved Object JSON. By default, `Creeping Bloom.arena.txt`
or `Creeping Bloom.txt` becomes `Creeping Bloom.json` in the current working directory, with
the TTS deck named `Creeping Bloom`. `--output` and `--name` override these defaults.
After writing, it prints the same set-code and card-copy summary as `deck-to-arena`.
It requires the card snapshot but no `sets.json`. It never selects a different printing:
name-only rows are rejected with a line number and a suggestion to run
`deck-to-arena`. Set-range and artwork-selection options belong to the first
program and are not accepted here.

Put the JSON in TTS's Saved Objects folder and load it through Objects → Saved
Objects. TTS loads card images from their URLs when you import the object.

Normal and split cards use their shared image. Double-faced cards have alternate
TTS states; each state uses the hidden back from its referenced sheet. A one-card
list generates a single card object. All card backs come from the sheet indexes;
there is no hardcoded fallback or `--back-url` override. After changing an index's
back URL, run `arena-to-tts` again to include it in the saved object.

Both programs accept blank lines, `#`/`//` full-line comments, and an optional
`Deck` header. They handle one deck at a time: sideboard/commander section
headers are rejected; put those cards in separate inputs. Invalid input or
missing data fails before replacing that program's output. Each output is
written through a temporary file, and input paths cannot be used as outputs.

Use `cabal run set-to-sheets -- --help`, `cabal run deck-to-arena -- --help`, or `cabal run arena-to-tts -- --help`
for options. Both accept `--cards` for a different `.jsonl`/`.jsonl.gz` snapshot;
only `deck-to-arena` accepts `--sets`.

The generator follows the [TTS save-file format](https://kb.tabletopsimulator.com/custom-content/save-file-format/).
Tests use small synthetic fixtures and cover parsing, selection, cycling,
compressed input, sheet pagination and rendered pixels, and TTS object structure;
they do not launch TTS or verify hosted Drive URLs.

`cabal test` also builds and exercises all three conversion commands in temporary
directories. These workflow tests cover output filenames, automatic sheet
discovery, directory overrides, saved upload URLs, and failure protection.
Synthetic cached images keep them offline. Separate cache tests inject a fake
downloader to check cache hits, invalid downloads, and corrupt cache entries.

## Why JSON?

JSON is the most boring choice here, in a good way. The `aeson` package is the
standard Haskell JSON library and maps naturally onto typed records. Haskell
does have EDN packages, but there is no EDN library with the same ecosystem
status as Clojure's built-in reader or Haskell's `aeson`.

## Project layout

- `app/Main.hs` fetches the sets page and writes `sets.json`.
- `app/FetchCards.hs` streams bulk card data and manages its saved metadata.
- `app/DeckToArena.hs` selects printings and writes an Arena decklist.
- `app/ArenaToTTS.hs` looks up exact printings and writes a TTS object.
- `app/SetToSheets.hs` parses options and reports the sheet-generation result.
- `app/Command.hs` shares command-line handling and summaries.
- `src/Scryfall.hs` defines sets and the pure `parseSets` HTML parser.
- `src/Scryfall/BulkData.hs` defines the bulk metadata and its JSON encoding.
- `src/Scryfall/Card.hs` decodes the card fields used by the converter;
  `CardFile.hs` scans JSONL incrementally, retaining only relevant printings.
- `src/Decker/Decklist.hs` parses decklists; `Catalogue.hs` looks up exact
  printings; `Resolve.hs` selects printings for name-only cards; `TTS.hs`
  generates TTS objects.
- `src/Decker/Printing.hs` owns printing identity and collector-number ordering,
  shared by card decoding, deck resolution, and sheet planning.
- `src/Decker/Sheets/Plan.hs` assigns images to sheet slots; `Image.hs` composes
  RGB images with JuicyPixels. Both are pure functions.
- `src/Decker/Sheets/Index.hs` owns the index format, validation, loading, and
  hosted-image lookup. `Build.hs` coordinates the set-to-sheets workflow.
- `src/Decker/ImageCache.hs` downloads, validates, and caches source images.
- `src/Decker/Files.hs` shares atomic writes and protection against replacing inputs.
- `test/Main.hs` checks HTML parsing and bulk metadata decoding and encoding
  without making network requests; `test/DeckTest.hs` covers deck conversion,
  `test/SheetTest.hs` covers sheet generation and TTS references, and
  `test/WorkflowTest.hs` checks caching and the complete CLI workflow.

That boundary is a useful first Haskell pattern: keep the impure shell small and
put parsing and domain logic in a pure core.
