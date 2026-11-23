(ns decker.datomic-experiment-test
  (:require [clojure.test :refer [deftest is testing]]
            [datomic.client.api :as d]
            [decker.card-file :as card-file]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]
            [decker.datomic-experiment :as experiment]
            [decker.test-support :as support]))

(deftest fixture-queries-and-database-values
  (let [client (experiment/memory-client)
        cards (card-file/read-cards "test/fixtures/cards.jsonl")
        transactions (mapv experiment/card->tx cards)]
    (d/create-database client {:db-name "cards"})
    (try
      (let [conn (d/connect client {:db-name "cards"})]
        (d/transact conn {:tx-data experiment/schema})
        (let [{:keys [db-before db-after]} (d/transact conn {:tx-data transactions})
              entry (first (decklist/parse-arena "2 Island (RQS) 55"))]
          (testing "the learning query agrees with the integrated catalogue lookup"
            (is (= #{[(:id (support/with-cards cards #(catalogue/lookup-printing entry %))) "Island" "rqs" "55"]}
                   (set (experiment/printings-at db-after "rqs" "55"))))
            (is (empty? (experiment/printings-at db-after "rqs" "999")))
            (is (empty? (experiment/printings-at db-after "rqs" "055")))
            (is (= #{["infantry" "Icatian Infantry" "old" "12a"]}
                   (set (experiment/printings-at db-after "old" "12a")))))
          (testing "name search returns all candidates, including distinct printings with shared art"
            (is (= #{"plains-old" "plains-new-10" "plains-new-11" "plains-new-2" "plains-skip"}
                   (set (map first (experiment/printings-named db-after "  PLAINS  ")))))
            (is (= #{["double" "Day // Night" "new" "20"]}
                   (set (experiment/printings-named db-after "Day"))))
            (is (= (set (experiment/printings-named db-after "Day"))
                   (set (experiment/printings-named db-after "Day // Night"))))
            (is (empty? (experiment/printings-named db-after "Night"))))
          (testing "transacting the same IDs twice does not duplicate entities"
            (d/transact conn {:tx-data transactions})
            (is (= 10 (ffirst (d/q {:query '[:find (count ?card) :where [?card :card/id]]
                                   :args [(d/db conn)]})))))
          (testing "non-English records are excluded and coordinates are not unique identity"
            (d/transact conn {:tx-data [(assoc (experiment/card->tx (nth cards 5))
                                              :card/id "french-island" :card/lang "fr")]})
            (is (= 1 (count (experiment/printings-at (d/db conn) "rqs" "55"))))
            (d/transact conn {:tx-data [(assoc (experiment/card->tx (nth cards 5))
                                              :card/id "other-island")]})
            (is (= 2 (count (experiment/printings-at (d/db conn) "rqs" "55")))))
          (testing "captured database values keep their earlier view"
            (is (empty? (experiment/printings-at db-before "rqs" "55")))
            (is (= 1 (count (experiment/printings-at db-after "rqs" "55")))))))
      (finally (d/delete-database client {:db-name "cards"})))))
