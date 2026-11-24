# Incremental Clojure rebuild

## Baseline

- Branch: `Clojure`, created from `haskell` at `2418b99`.
- Reference: the existing Haskell source, README, and synthetic test fixtures.
- Baseline verification: `cabal test --offline` passed on 2026-10-26, covering
  parsing, selection, card data, sheets, caching, TTS structures, and CLI workflows.
- Runtime: Java 17 and Clojure 1.12.6, pinned in `project.clj`. Use Leiningen for
  dependency management, tests, and the REPL, matching the preferred workflow.
- Keep both implementations runnable while comparing their behavior. Haskell
  modules remain in `src/Decker` and `src/Scryfall`; Clojure namespaces live in
  `src/clj/decker`, avoiding case-insensitive filesystem collisions with
  `src/Decker`. Existing JSON files, decklists, and hosted indexes stay usable.

The Haskell tests are a source of examples, not a requirement to reproduce its
internal architecture. Record deliberate behavioral changes here as we encounter
them. Compare parsed data and meaningful output fields, not JSON key order.

## Checkpoints

1. **Baseline and parser — implemented.** Minimal `project.clj`, REPL
   examples, and separate MTGO/Arena parsers. Review the data shape before adding lookup.
2. **Card data and exact lookup — in progress.** The plain JSONL fixture now
   feeds exact Arena lookup through an in-memory Datomic catalogue. The optional
   [Datomic walkthrough](datomic-experiment.md) uses those same ten cards for
   printing lookup, name search, and immutable database values, with equivalent
   SQL examples. A reducing reader now streams plain JSONL and gzip snapshots
   without collecting all cards. Batched Datomic import, disk persistence, and
   snapshot refresh remain later slices.
3. **Printing selection and Arena output.** Add set ranges, exclusions, artwork
   cycling, stable ordering, and a thin command entry point. Complete the first
   offline workflow using existing snapshots and `sets.json`.
4. **TTS output.** Load and validate existing sheet indexes, find hosted images,
   and construct TTS data. Verify one-card objects, decks, and alternate faces.
5. **Sheet generation.** Separate pure slot planning from caching, rendering,
   and file publication. Verify a tiny synthetic sheet before using a real set.
6. **Data acquisition and completion.** Fetch cards and set metadata, preserve
   refresh behavior, and finish CLI documentation. Validate Scryfall data against
   the internal snapshot contract before publishing it. Decide whether to keep
   HTML set scraping or use the sets API when working on this slice.

Each checkpoint should have a concrete example, focused tests, a REPL walkthrough,
and a review before starting the next one. Add libraries when the slice needs
them; the parser needs only Clojure itself.

## Behaviors to preserve

| Area | Contract |
| --- | --- |
| Deck input | Positive quantities, original line numbers, blank lines and full-line comments, optional Deck header. Explicit MTGO and Arena parsers. Reject empty decks and unsupported section headers. |
| Printing identity | Lowercase set codes; collector numbers remain strings, including suffixes and leading zeros. Check names during lookup, not parsing. |
| Resolution | Exact requests retain their printing even outside selection bounds. Name-only requests choose English paper printings from the newest eligible set. |
| Determinism | Inclusive date bounds and explicit tie-breaking. Cycle distinct artwork in collector order, continuing across duplicate rows. Bulk-file order must not change choices. |
| Existing assets | Preserve JSON formats, sheet slots, published URLs, and per-sheet card backs. |
| Failure handling | Invalid inputs fail before replacing outputs. Protect input paths, use temporary files for publication, and refuse to overwrite published indexes. |
| Streaming | Scan large snapshots incrementally. Readers trust the internal format; the future Clojure fetcher validates the entire upstream snapshot before publication, including irrelevant rows and gzip integrity. |
| TTS | Use exact printings and hosted sheets; validate missing or overlapping indexes, slots, and URLs. Support single cards and double-faced states. |

These are later checkpoints as well as parser requirements; the first slice does
not claim to implement the entire table.

## First slice: data and error conventions

```clojure
{:line 1
 :quantity 2
 :name "Island"
 :printing {:set "rqs" :collector-number "55"}}
```

`:printing` is `nil` for name-only entries. Keep rows in a vector, including
duplicates, so resolution can later account for artwork cycling. Collapse name
whitespace while preserving spelling and case. Lookup compares names separately.

Public functions are `decker.decklist/parse-mtgo` and `parse-arena`. They
accept strings and either return the full vector or throw `ex-info`. Errors carry
`:type :decker.decklist/invalid-decklist`, a `:reason`, and a one-based `:line`
where applicable. Empty-deck errors have no line. This replaces Haskell's
`Either String` with a Clojure exception carrying data; a later CLI can catch it
and display the message without a stack trace.

The parsers deliberately replace automatic format detection and mixed-format
parsing. MTGO reads `count name`, preserving all text after the count as the name,
including parentheses. Arena requires `count name (SET) collector-number` on
every row. Each has its own line parser; only line preparation, ignored lines,
quantity validation, and error construction are shared. Card-name validation
remains the responsibility of later lookup, so Arena-looking text given to the
MTGO parser is a literal name, not a printing request.

Quantity validation retains the existing positive signed 64-bit range. Parsing
does not validate card existence, available sets, or collector-number formats
beyond treating the collector number as one token. A `//` inside a card name is
preserved; comments are only recognized at the start of a line after whitespace.

Run `lein test`. To explore, run `lein repl` and evaluate the examples in
`dev/decker/repl.clj`. File reads happen in the caller, not inside the parser.

## Exact lookup in memory

`(decker.card-store/open-memory cards)` imports normalized card maps into a fresh
Datomic catalogue and returns a handle containing an immutable `:db` value.
Pass that value to `(decker.catalogue/lookup-printing entry db)` to return a
single English printing in the reader's normalized shape: `:id`, `:name`,
`:lang`, `:printing`, and an ordered `:faces` vector. The caller keeps the quantity
on the entry. Multiple English records at the same coordinates are ambiguous,
even if only one name matches.

The store owns schema, transactions, and the candidate query; the catalogue
still owns name matching and domain errors. Faces are component entities with
explicit positions, so Datomic's unordered reference collection does not lose
their order or repeated names. Both the reader and store trust the snapshot contract.

Call `decker.card-store/close!` with the handle when finished, using `finally`
in scripts. Database values must not be used after closing their catalogue.
This API performs an initial import into memory; it does not update an existing
snapshot or persist data across runs.

Lookup accepts the full name or the first face's name. It collapses whitespace
and lowercases with the root locale. This differs from Haskell's full Unicode
case folding for cases such as `ß` versus `ss`.

## Streaming JSONL reader

`decker.card-file/parse-card-line` decodes one Scryfall object using
[`clojure.data.json`](https://github.com/clojure/data.json). It retains the
ID, name, language, printing coordinates, and ordered face names. Other fields
are ignored for now. Collector numbers remain strings, including leading zeros
and suffixes. A missing or null `card_faces` becomes an empty `:faces` vector.

The snapshot is an internal format. Its reader assumes one JSON object per
physical line, with nonblank string fields `id`, `name`, `lang`, `set`, and
`collector_number`. Optional `card_faces` is absent, null, or an array of objects
with nonblank string `name` fields. Blank lines are not part of this contract;
a final newline is fine.

The existing Haskell fetcher saves downloaded bytes directly, so this currently
relies on Scryfall's format. When porting the fetcher to Clojure, explicitly
validate these requirements before publishing the snapshot and fail if Scryfall
does not match them. Readers do not repeat schema validation or add recovery
paths for unexpected shapes. Row decoding failures gain the path and one-based
physical line once, preserving the original cause without classifying the error.

`(decker.card-file/reduce-cards f init path)` reads UTF-8 JSONL in file order,
decompressing paths ending in `.gz`. It calls `f` with
the current accumulator and each normalized card. The reader retains no card
collection; memory use depends on the largest line and what the reducer keeps.
`read-cards` is the convenience wrapper `(reduce-cards conj [] path)` for small
files and fixtures.

Reduction happens inside `with-open`, so the stream closes on completion,
parsing or reducer failures, and early termination with `reduced`. A full
reduction decodes every row and reads through the gzip trailer. Early termination
stops processing subsequent rows and does not guarantee a trailer check.

## Local verification after switching to Leiningen

On 2026-10-26, Leiningen 2.12.0 ran all 8 parser tests (41 assertions) successfully
using the previously cached Clojure 1.12.4 runtime with a command-only override:

```sh
lein -o update-in : assoc :dependencies '[[org.clojure/clojure "1.12.4"]]' -- test
```

On 2026-10-27, the separate MTGO/Arena parsers passed 10 tests (69 assertions)
using the same override, covering both grammars and their shared input conventions.

On 2026-11-07, plain `lein test` passed all 13 parser and catalogue tests (78
assertions) on the pinned Clojure 1.12.6 runtime. The version override is no
longer needed locally.

On 2026-11-23, the integrated in-memory Datomic catalogue passed `lein test`
(20 tests, 110 assertions) and `lein with-profile +datomic test` (21 tests,
123 assertions). A REPL run also verified fixture import, exact and first-face
lookup, missing-printing and name-mismatch errors, and catalogue cleanup.

The initial streaming-reader increment passed `lein test` (24 tests, 149 assertions)
and the Datomic profile (25 tests, 162 assertions). Tests cover both file formats,
physical error lines, early termination, stream cleanup, and damaged gzip input.
A full count of the existing `data/cards.jsonl.gz` completed with 118,624 cards
under a 128 MiB JVM heap limit, without collecting the card maps.

On 2026-11-24, simplifying the reader to trust the internal snapshot contract
passed the Datomic profile (25 tests, 158 assertions), including the normal suite.
The revised error tests cover JSON syntax failures and blank lines with their
file/line context and original cause, rather than a custom error taxonomy.
