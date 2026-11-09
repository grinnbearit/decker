(ns decker.card-file
  "Read small, plain UTF-8 Scryfall JSONL files into lookup-ready card maps."
  (:require [clojure.data.json :as json]
            [clojure.java.io :as io]
            [clojure.string :as str])
  (:import [java.util Locale]))

(defn- required-text [object field]
  (let [value (get object field)]
    (when-not (and (string? value) (not (str/blank? value)))
      (throw (ex-info (str "Expected a nonblank string for " field)
                      {:type ::invalid-card :field field})))
    value))

(defn parse-card-line
  "Decode one JSON object. Preserve textual collector numbers and face order."
  [line]
  (let [card (json/read-str line :extra-data-fn json/on-extra-throw)
        faces (get card "card_faces")]
    (when-not (map? card)
      (throw (ex-info "Expected a card object" {:type ::invalid-card})))
    (when-not (or (nil? faces) (vector? faces))
      (throw (ex-info "Expected an array for card_faces" {:type ::invalid-card :field "card_faces"})))
    {:id (required-text card "id")
     :name (required-text card "name")
     :lang (required-text card "lang")
     :printing {:set (.toLowerCase ^String (required-text card "set") Locale/ROOT)
                :collector-number (required-text card "collector_number")}
     :faces (mapv (fn [face] {:name (required-text face "name")}) faces)}))

(defn- parse-row [path number line]
  (try
    (parse-card-line line)
    (catch Exception cause
      (throw (ex-info (str path ":" number ": " (ex-message cause))
                      (merge {:type ::invalid-json :path (str path) :line number}
                             (select-keys (ex-data cause) [:type :field]))
                      cause)))))

(defn read-cards
  "Read a JSONL file into a vector in file order, skipping blank lines.
  Bad rows throw ExceptionInfo with :path and the one-based physical :line."
  [path]
  (with-open [reader (io/reader path :encoding "UTF-8")]
    (into []
          (keep-indexed (fn [i line]
                          (when-not (str/blank? line)
                            (parse-row path (inc i) line))))
          (line-seq reader))))
