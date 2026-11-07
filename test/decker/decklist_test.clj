(ns decker.decklist-test
  (:require [clojure.test :refer [deftest is testing]]
            [decker.decklist :as decklist]))

(defn- parse-error [parse text]
  (try
    (parse text)
    nil
    (catch clojure.lang.ExceptionInfo error error)))

(deftest mtgo-decklist
  (is (= [{:line 1 :quantity 4 :name "Icatian Javelineers" :printing nil}
          {:line 2 :quantity 3 :name "Icatian Infantry" :printing nil}
          {:line 3 :quantity 20 :name "Plains" :printing nil}]
         (decklist/parse-mtgo (slurp "examples/plain.txt")))))

(deftest arena-decklist
  (is (= [{:line 1 :quantity 2 :name "Island"
           :printing {:set "rqs" :collector-number "55"}}
          {:line 2 :quantity 2 :name "Island"
           :printing {:set "rqs" :collector-number "56"}}]
         (decklist/parse-arena (slurp "examples/arena.txt")))))

(deftest formatting-and-line-numbers
  (doseq [[parse row printing]
          [[decklist/parse-mtgo "2\tIsland" nil]
           [decklist/parse-arena "2\tIsland   (RQS) 55"
            {:set "rqs" :collector-number "55"}]]]
    (is (= [{:line 5 :quantity 2 :name "Island" :printing printing}]
           (parse (str "\uFEFF\r\n dEcK \r\n  # comment\r\n\t// comment\r\n  "
                       row "\r\n")))))
  (is (= [{:line 1 :quantity 1 :name "Icatian Infantry" :printing nil}]
         (decklist/parse-mtgo "\u2003 1\u2003Icatian\tInfantry\u2003"))))

(deftest mtgo-preserves-names
  (is (= [{:line 1 :quantity 1 :name "Day // Night" :printing nil}
          {:line 2 :quantity 2 :name "B.F.M. (Big Furry Monster)" :printing nil}]
         (decklist/parse-mtgo "1 Day // Night\n2 B.F.M. (Big Furry Monster)")))
  (testing "MTGO treats all text after the count as a name, without format detection"
    (is (= [{:line 1 :quantity 2 :name "Island (RQS) 55" :printing nil}]
           (decklist/parse-mtgo "2 Island (RQS) 55")))))

(deftest arena-preserves-printings
  (is (= [{:line 1 :quantity 1 :name "Icatian Infantry"
           :printing {:set "fem" :collector-number "12a"}}
          {:line 2 :quantity 1 :name "Day // Night"
           :printing {:set "new" :collector-number "020"}}
          {:line 3 :quantity 2 :name "B.F.M. (Big Furry Monster)"
           :printing {:set "ugl" :collector-number "28"}}]
         (decklist/parse-arena
          "1 Icatian Infantry (FEM) 12a\n1 Day // Night (NEW) 020\n2 B.F.M. (Big Furry Monster) (UGL) 28"))))

(deftest duplicate-rows-remain-ordered
  (doseq [[parse row printing]
          [[decklist/parse-mtgo "1 Plains" nil]
           [decklist/parse-arena "1 Plains (NEW) 2"
            {:set "new" :collector-number "2"}]]]
    (is (= [{:line 1 :quantity 1 :name "Plains" :printing printing}
            {:line 2 :quantity 1 :name "Plains" :printing printing}]
           (parse (str row "\n" row))))))

(deftest empty-decks
  (doseq [parse [decklist/parse-mtgo decklist/parse-arena]
          text ["" " \n\t" "\uFEFF" "Deck\n# only comment\n// another comment"]]
    (testing (pr-str text)
      (let [error (parse-error parse text)]
        (is (= {:type ::decklist/invalid-decklist :reason :empty-deck}
               (ex-data error)))
        (is (= "The decklist contains no cards" (some-> error ex-message)))))))

(deftest invalid-entries-and-sections
  (doseq [[parse name] [[decklist/parse-mtgo "Plains"]
                       [decklist/parse-arena "Plains (NEW) 2"]]
          text [(str "-1 " name) (str "+1 " name) (str "1.5 " name)
                "2" "Plains" "Sideboard" "Commander"]]
    (testing text
      (let [error (parse-error parse (str "Deck\n1 " name "\n" text))]
        (is (= {:type ::decklist/invalid-decklist :reason :invalid-entry :line 3}
               (ex-data error)))
        (is (boolean (some->> error ex-message (re-find #"^Decklist line 3:"))))))))

(deftest quantity-range
  (doseq [[parse name] [[decklist/parse-mtgo "Plains"]
                       [decklist/parse-arena "Plains (NEW) 2"]]]
    (doseq [quantity ["0" "9223372036854775808"]]
      (is (= {:type ::decklist/invalid-decklist :reason :invalid-quantity :line 1}
             (ex-data (parse-error parse (str quantity " " name))))))
    (is (= Long/MAX_VALUE
           (:quantity (first (parse (str Long/MAX_VALUE " " name))))))))

(deftest arena-requires-well-formed-printings
  (doseq [text ["2 Plains (NEW)" "2 Plains (NEW) 2 extra" "2 Plains () 2"
               "2 Plains (NEW 2" "2 Plains (N-EW) 2" "2 (NEW) 2" "2 Plains"]]
    (testing text
      (is (= {:type ::decklist/invalid-decklist :reason :invalid-entry :line 1}
             (ex-data (parse-error decklist/parse-arena text))))))
  (let [error (parse-error decklist/parse-arena "2 Island (RQS) 55\n1 Plains")]
    (is (= {:type ::decklist/invalid-decklist :reason :invalid-entry :line 2}
           (ex-data error)))
    (is (= "Decklist line 2: expected Arena format: count name (SET) collector-number"
           (some-> error ex-message)))))
