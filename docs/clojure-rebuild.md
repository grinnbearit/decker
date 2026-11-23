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
   feeds exact Arena lookup. The optional [Datomic experiment](datomic-experiment.md)
   uses those same ten cards for a printing lookup, name search, and immutable
   database values, with equivalent SQL examples. This is a learning exercise;
   the choice of a persistent catalogue stays open. Reading full JSONL/gzip
   snapshots with bounded memory is a later slice.
3. **Printing selection and Arena output.** Add set ranges, exclusions, artwork
   cycling, stable ordering, and a thin command entry point. Complete the first
   offline workflow using existing snapshots and `sets.json`.
4. **TTS output.** Load and validate existing sheet indexes, find hosted images,
   and construct TTS data. Verify one-card objects, decks, and alternate faces.
5. **Sheet generation.** Separate pure slot planning from caching, rendering,
   and file publication. Verify a tiny synthetic sheet before using a real set.
6. **Data acquisition and completion.** Fetch cards and set metadata, preserve
   refresh behavior, and finish CLI documentation. Decide whether to keep HTML
   set scraping or use the sets API when working on this slice.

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
| Streaming | Scan large snapshots incrementally and validate the entire stream, including irrelevant rows and gzip integrity. |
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

`(decker.catalogue/lookup-printing entry cards)` returns the original card map
for a single English printing. Card maps use `:lang "en"`, `:name`, and the
same `:printing` shape as the entry. Optional `:faces` are maps with `:name`.
The caller keeps the quantity on the entry. No set metadata or file access is
needed. Multiple English records at the same coordinates are ambiguous, even
if only one name matches.

Lookup accepts the full name or the first face's name. It collapses whitespace
and lowercases with the root locale. This differs from Haskell's full Unicode
case folding for cases such as `ß` versus `ss`.

## Plain JSONL fixture reader

`decker.card-file/parse-card-line` decodes one Scryfall object using
[`clojure.data.json`](https://github.com/clojure/data.json). It retains the
ID, name, language, printing coordinates, and ordered face names. Other fields
are ignored for now. Collector numbers remain strings, including leading zeros
and suffixes. A missing or null `card_faces` becomes an empty `:faces` vector.

Scryfall import establishes the card shape; downstream functions can trust it.
`parse-card-line` lets the JSON parser report syntax errors and checks the fields
needed for lookup. `read-cards` adds the path and one-based physical line to a
row error once, preserving its message and cause. It skips blank lines and
realizes the vector before closing the reader. This function is intended for
small, plain files; it does not decompress or filter the full snapshot.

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
