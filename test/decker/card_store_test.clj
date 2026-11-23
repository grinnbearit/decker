(ns decker.card-store-test
  (:require [clojure.test :refer [deftest is]]
            [decker.card-file :as card-file]
            [decker.card-store :as store]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]
            [decker.test-support :as support]))

(deftest imported-cards-round-trip
  (let [cards (card-file/read-cards "test/fixtures/cards.jsonl")]
    (support/with-cards cards
      (fn [db]
        (doseq [card cards]
          (is (= [card] (store/printings-at db
                                          (get-in card [:printing :set])
                                          (get-in card [:printing :collector-number])))))))))

(deftest faces-are-ordered-and-not-deduplicated
  (let [card {:id "three-faces" :name "Zed // Alpha // Zed" :lang "en"
              :printing {:set "new" :collector-number "012a"}
              :faces [{:name "Zed"} {:name "Alpha"} {:name "Zed"}]}]
    (support/with-cards [card]
      (fn [db]
        (is (= card (catalogue/lookup-printing
                     (first (decklist/parse-arena "2 Zed (NEW) 012a")) db)))))))

(deftest catalogues-are-independent
  (let [cards (card-file/read-cards "test/fixtures/cards.jsonl")]
    (support/with-cards cards
      (fn [db]
        (support/with-cards []
          (fn [empty-db]
            (is (empty? (store/printings-at empty-db "rqs" "55")))))
        ;; Closing the other catalogue does not invalidate this one.
        (is (= ["island-55"] (mapv :id (store/printings-at db "rqs" "55"))))))))

(deftest name-only-entries-still-require-selection
  (support/with-cards []
    (fn [db]
      (let [error (try (catalogue/lookup-printing
                       (first (decklist/parse-mtgo "1 Island")) db)
                       nil
                       (catch clojure.lang.ExceptionInfo e e))]
        (is (= :printing-required (:reason (ex-data error))))))))
