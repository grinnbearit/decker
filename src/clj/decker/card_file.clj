(ns decker.card-file
  "Stream UTF-8 Scryfall JSONL files as lookup-ready card maps."
  (:require [clojure.data.json :as json]
            [clojure.java.io :as io]
            [clojure.string :as str])
  (:import [java.util Locale]
           [java.util.zip GZIPInputStream]))

(defn parse-card-line
  "Project one trusted snapshot row into a card map, preserving face order."
  [line]
  (let [card (json/read-str line)]
    {:id (get card "id")
     :name (get card "name")
     :lang (get card "lang")
     :printing {:set (.toLowerCase ^String (get card "set") Locale/ROOT)
                :collector-number (get card "collector_number")}
     :faces (mapv (fn [face] {:name (get face "name")}) (get card "card_faces"))}))

(defn- parse-row [path number line]
  (try
    (parse-card-line line)
    (catch Exception cause
      (throw (ex-info (str path ":" number ": " (ex-message cause))
                      {:path (str path) :line number}
                      cause)))))

(defn reduce-cards
  "Reduce f over card maps in file order, starting with init.
  Expect one JSON object per UTF-8 line, decompressing paths ending in .gz.
  Retain no card collection beyond what f accumulates. Row failures carry :path
  and one-based physical :line. Close the input on completion, failure, or reduced.
  Early termination stops processing the remaining rows."
  [f init path]
  (with-open [input (io/input-stream path)
              reader (io/reader (if (str/ends-with? (str path) ".gz")
                                  (GZIPInputStream. input)
                                  input)
                                :encoding "UTF-8")]
    (transduce (map-indexed (fn [i line] (parse-row path (inc i) line)))
               (completing f)
               init
               (line-seq reader))))

(defn read-cards
  "Read a small JSONL or .gz file into a vector. Use reduce-cards for large files."
  [path]
  (reduce-cards conj [] path))
