(ns decker.repl
  "Evaluate these examples individually while exploring decklists and card lookup."
  (:require [decker.card-file :as card-file]
            [decker.card-store :as store]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]))

(comment
  ;; Reload the parser after editing it, without restarting the REPL.
  (require 'decker.decklist :reload)

  (decklist/parse-mtgo "4 Icatian Javelineers\n20 Plains")

  (decklist/parse-arena "2 Island (RQS) 55\n1 Icatian Infantry (FEM) 12a")

  ;; File access stays outside the parser.
  (decklist/parse-mtgo (slurp "examples/plain.txt"))

  ;; Results are ordinary data, ready for Clojure's collection functions.
  (->> (decklist/parse-mtgo (slurp "examples/plain.txt"))
       (map :quantity)
       (reduce +))

  ;; Expected failures carry data as well as a message.
  (try
    (decklist/parse-arena "Deck\n2 Island")
    (catch clojure.lang.ExceptionInfo error
      {:message (ex-message error) :data (ex-data error)})))

(comment
  (def cards (card-file/read-cards "test/fixtures/cards.jsonl"))
  (def catalogue-store (store/open-memory cards))
  (def db (:db catalogue-store))

  (defn lookup [row]
    (catalogue/lookup-printing (first (decklist/parse-arena row)) db))

  (:id (lookup "2 Island (RQS) 55")) ; => "island-55"
  (lookup "2 Island (RQS) 999")  ; throws: missing printing
  (lookup "2 Plains (RQS) 55")  ; throws: printing belongs to Island

  ;; Close after exploring; db cannot be queried after this.
  (store/close! catalogue-store))

(comment
  ;; The reducer decides what to retain; this one keeps only a count.
  (card-file/reduce-cards (fn [n _card] (inc n)) 0 "test/fixtures/cards.jsonl") ; => 10

  ;; Stream the downloaded gzip snapshot with the same reducer.
  (card-file/reduce-cards (fn [n _card] (inc n)) 0 "data/cards.jsonl.gz")

  ;; Stop after the first card without processing the remaining rows.
  (card-file/reduce-cards (fn [_ card] (reduced card)) nil "test/fixtures/cards.jsonl"))
