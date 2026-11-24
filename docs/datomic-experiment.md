# Ten cards in Datomic

This is a learning experiment using the existing JSONL fixture. It runs in
memory, with no server or account needed. Following the experiment, the Clojure
catalogue now uses Datomic too. The optional Leiningen profile adds this standalone
walkthrough and its tests; Datomic itself is a normal project dependency.

```sh
lein with-profile +datomic run -m decker.datomic-experiment
lein with-profile +datomic test
lein with-profile +datomic repl
```

In the REPL:

```clojure
(require 'decker.datomic-experiment)
(in-ns 'decker.datomic-experiment)
```

Evaluate the forms in the comment block at the end of
[datomic_experiment.clj](../experiments/decker/datomic_experiment.clj) one at a
time. They create a database, transact the schema, import ten cards, capture a
database value, and query it. Delete the experiment database with the last form
when finished.

## Model and queries

Each printing is an entity. Its Scryfall ID is a unique identity; transacting the
same ID again addresses the existing entity. Set and collector number are search
attributes, not a unique identity: two English records at the same coordinates
must remain visible as ambiguous data. Collector numbers remain strings.

The import projection trusts the normalized card shape. It maps the six attributes in our
experiment rather than serializing the original JSON. Full names and first-face
aliases become normalized values of the multi-valued `:card/name-key` attribute.
This set is for searching, not for preserving face order or rendering cards.

The integrated catalogue in `src/clj/decker/card_store.clj` instead stores faces
as component entities with explicit positions, then uses `pull` to reconstruct
the reader's card maps. Name matching stays in `decker.catalogue`, preserving
its error reporting and first-face rule. The experiment's alias query remains
here as a separate comparison with SQL; name-based selection is still a later step.

The two query values are deliberately visible in the source:

- `:find` names the output columns: ID, full name, set, collector number.
- `:in` declares inputs. `$` is a database value; the other inputs are parameters.
- Each `:where` clause matches a fact: entity, attribute, value.
- Repeating `?card` joins all those facts on the same entity.

`(printings-at db "rqs" "55")` returns the tuple
`["island-55" "Island" "rqs" "55"]`. A missing printing returns no tuples.
`(printings-named db "Plains")` returns five printings, including the two
records that share artwork. Name search does not select a set, filter paper
eligibility, or cycle artwork yet. Both queries filter for English.

These are candidate queries, not replacements for `lookup-printing`:
quantity expansion, name-mismatch reporting, and ambiguous-printing errors remain
domain responsibilities. Query results have no guaranteed order; the demo sorts
them solely for readable output.

## Equivalent SQL

For comparison, here is a relational schema for the same six attributes:

```sql
CREATE TABLE card (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  lang TEXT NOT NULL,
  set_code TEXT NOT NULL,
  collector_number TEXT NOT NULL
);
CREATE TABLE card_name (
  card_id TEXT NOT NULL REFERENCES card(id),
  name_key TEXT NOT NULL,
  PRIMARY KEY (card_id, name_key)
);

-- Same result columns as printing-query.
SELECT id, name, set_code, collector_number
FROM card
WHERE set_code = :set_code
  AND collector_number = :number
  AND lang = 'en';

-- Same result columns as name-query.
-- Normalize the parameter with the same rule used for stored name keys.
SELECT c.id, c.name, c.set_code, c.collector_number
FROM card AS c
JOIN card_name AS n ON n.card_id = c.id
WHERE n.name_key = :name_key AND c.lang = 'en';
```

The printing SQL is shorter: the fields already sit in one row. The alias query
needs a child table and an explicit join; Datomic expresses the aliases with a
multi-valued attribute. Both approaches describe the desired result and leave
execution to the database. Neither result is inherently ordered.

## A database value is an input

The import transaction returns `:db-before` and `:db-after`. Querying the former
still returns no cards after the import has completed. The tests also hold on
to the imported value while adding records through the connection; querying that
old value keeps returning the old results. This is a useful distinction between
the connection, which observes transactions, and an immutable database value.

SQL databases also offer transaction snapshots. Datomic makes the database value
an explicit argument that can be retained and passed to another function, without
keeping an SQL read transaction open.

The cost here is more schema declarations and a transaction-data conversion,
plus a new query language. There is no runtime benchmark in this experiment.
Repeated identical imports demonstrate identity, not a complete refresh design:
new assertions do not remove stale name aliases or cards absent from the next
snapshot. Retractions and refresh policy need a separate checkpoint before
adopting persistent storage.

## Verified checkpoint

At the initial experiment checkpoint on 2026-11-23, the normal suite passed
16 tests (96 assertions), and the Datomic profile passed 17 tests (109 assertions),
on the project's Clojure 1.12.6 runtime.
The command-line demo printed zero matches before import, then the Island
printing and all five Plains printings. The SQL above was also executed against
an in-memory SQLite database populated from the same fixture; exact lookup,
name lookup, missing-printing results, and the first-face alias matched the
expected Datomic results.

After integrating Datomic into exact lookup, the normal suite passed 20 tests
(110 assertions) and the experiment profile passed 21 tests (123 assertions).
The new coverage checks card-map round trips, ordered faces with repeated names,
independent catalogue lifetimes, and the existing lookup errors.

Start the walkthrough with the schema, then the printing query, then the name
query. The first comparison is concrete: SQL groups a card's scalar fields in a
row; Datalog joins attribute facts using the repeated entity variable. After
that, compare the multi-valued name attribute with SQL's separate alias table.
Leave disk persistence and refresh decisions for a later checkpoint.

References: [Datomic Local](https://docs.datomic.com/datomic-local.html),
[database values and pull](https://docs.datomic.com/client-tutorial/read.html),
[transactions](https://docs.datomic.com/client-tutorial/assertion.html).
