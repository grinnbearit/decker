(ns decker.decklist
  "Parse one deck into ordered entries without reading files or resolving cards."
  (:require [clojure.string :as str])
  (:import [java.util Locale]))

(defn- lower-case [s]
  (.toLowerCase ^String s Locale/ROOT))

(defn- invalid! [reason line message]
  (throw (ex-info (if line
                   (str "Decklist line " line ": " message)
                   message)
                 (cond-> {:type ::invalid-decklist :reason reason}
                   line (assoc :line line)))))

(defn- parse-quantity [line text]
  (let [quantity (parse-long text)]
    (when-not (and quantity (pos? quantity))
      (invalid! :invalid-quantity line "expected a positive quantity within the signed 64-bit range"))
    quantity))

(defn- parse-mtgo-line [line text]
  (if-let [[_ quantity name] (re-matches #"([0-9]+) (.+)" text)]
    {:line line
     :quantity (parse-quantity line quantity)
     :name name
     :printing nil}
    (invalid! :invalid-entry line "expected MTGO format: count name")))

(defn- parse-arena-line [line text]
  (if-let [[_ quantity name set-code collector-number]
           (re-matches #"([0-9]+) (.+) \(([\p{L}\p{N}]+)\) (\S+)" text)]
    {:line line
     :quantity (parse-quantity line quantity)
     :name name
     :printing {:set (lower-case set-code)
                :collector-number collector-number}}
    (invalid! :invalid-entry line "expected Arena format: count name (SET) collector-number")))

(defn- ignored-line? [text]
  (or (str/blank? text)
      (str/starts-with? text "#")
      (str/starts-with? text "//")
      (= "deck" (lower-case text))))

(defn- parse-deck [parse-line text]
  (let [lines (str/split-lines (str/replace text #"^\uFEFF+" ""))
        entries (into []
                      (keep-indexed
                       (fn [index raw]
                         (let [line (str/join " " (re-seq #"(?U)\S+" raw))]
                           (when-not (ignored-line? line)
                             (parse-line (inc index) line)))))
                      lines)]
    (when (empty? entries)
      (invalid! :empty-deck nil "The decklist contains no cards"))
    entries))

(defn parse-mtgo
  "Parse MTGO text (count name) into a vector of entry maps.

  Entries contain :line (one-based), :quantity, :name, and :printing nil.
  Everything after the count is the name; no printing information is inferred.
  Preserve row order and duplicates, and collapse whitespace in names.
  Ignore blank lines, full-line # or // comments, and Deck headers.

  Invalid or empty input throws ExceptionInfo with :type ::invalid-decklist,
  a :reason keyword, and :line when the error belongs to a specific line."
  [text]
  (parse-deck parse-mtgo-line text))

(defn parse-arena
  "Parse Arena text (count name (SET) collector-number) into entry maps.

  Entries contain :line, :quantity, :name, and a :printing map with :set and
  :collector-number. Lowercase set codes and keep collector numbers as strings.
  Every row must specify a printing. Whitespace, comments, ordering, and errors
  follow the same conventions as parse-mtgo."
  [text]
  (parse-deck parse-arena-line text))
