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
  (let [card (try
               (json/read-str line :extra-data-fn json/on-extra-throw)
               (catch Exception e
                 (throw (ex-info "Expected one complete JSON value" {:type ::invalid-json} e))))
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

(defn read-cards
  "Read a JSONL file into a vector in file order, skipping blank lines.
  Bad rows throw ExceptionInfo with :path and the one-based physical :line."
  [path]
  (with-open [reader (io/reader path :encoding "UTF-8")]
    (into []
          (keep-indexed
           (fn [i line]
             (when-not (str/blank? line)
               (try
                 (parse-card-line line)
                 (catch clojure.lang.ExceptionInfo e
                   (throw (ex-info (str path ":" (inc i) ": " (ex-message e))
                                   (assoc (ex-data e) :path (str path) :line (inc i))
                                   e)))))))
          (line-seq reader))))
