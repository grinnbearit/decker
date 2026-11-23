(ns decker.catalogue-test
  (:require [clojure.test :refer [deftest is testing]]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]
            [decker.test-support :as support]))

(def island {:id "island-55" :name "Island" :lang "en" :faces []
             :printing {:set "rqs" :collector-number "55"}})

(defn- lookup [row cards]
  (support/with-cards cards
    #(catalogue/lookup-printing (first (decklist/parse-arena (str "Deck\n" row))) %)))

(defn- failure [row cards]
  (try (lookup row cards)
       nil
       (catch clojure.lang.ExceptionInfo e e)))

(deftest exact-printing
  (let [cards [(assoc (assoc-in island [:printing :set] "old") :id "old-island")
               (assoc (assoc-in island [:printing :collector-number] "055") :id "island-055")
               (assoc island :id "french-island" :lang "fr" :name "Île")
               island]]
    (is (= island (lookup "2 island (RQS) 55" cards))))
  (testing "an absent number is different from a number with the wrong name"
    (let [error (failure "2 Island (RQS) 999" [island])]
      (is (= {:type ::catalogue/lookup-error :reason :missing-printing
              :name "Island" :line 2 :printing {:set "rqs" :collector-number "999"}}
             (ex-data error))))
    (let [error (failure "2 Plains (RQS) 55" [island])]
      (is (= {:type ::catalogue/lookup-error :reason :name-mismatch
              :name "Plains" :actual-name "Island" :line 2 :printing (:printing island)}
             (ex-data error)))
      (is (= "Decklist line 2 (Plains): printing belongs to Island" (some-> error ex-message))))))

(deftest only-one-english-card-can-match
  (is (= :missing-printing (:reason (ex-data (failure "1 Island (RQS) 55" [(assoc island :lang "fr")])))))
  (is (= :ambiguous-printing
         (:reason (ex-data (failure "1 Island (RQS) 55" [island (assoc island :id "other" :name "Plains")]))))))

(deftest multiface-names
  (let [card {:id "double" :name "Day // Night" :lang "en" :faces [{:name "Day"} {:name "Night"}]
              :printing {:set "new" :collector-number "12a"}}]
    (is (= card (lookup "1 DAY // NIGHT (NEW) 12a" [card])))
    (is (= card (lookup "1 day (NEW) 12a" [card])))
    (is (= :name-mismatch (:reason (ex-data (failure "1 Night (NEW) 12a" [card])))))))
