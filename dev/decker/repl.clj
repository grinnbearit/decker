(ns decker.repl
  "Evaluate these examples individually while exploring decklists and card lookup."
  (:require [decker.catalogue :as catalogue]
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
  (def cards [{:id "island-55" :name "Island" :lang "en"
               :printing {:set "rqs" :collector-number "55"}}])

  (defn lookup [row]
    (catalogue/lookup-printing (first (decklist/parse-arena row)) cards))

  (lookup "2 Island (RQS) 55")   ; one card, regardless of quantity
  (lookup "2 Island (RQS) 999")  ; throws: missing printing
  (lookup "2 Plains (RQS) 55"))  ; throws: printing belongs to Island
