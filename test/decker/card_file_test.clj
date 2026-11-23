(ns decker.card-file-test
  (:require [clojure.test :refer [deftest is testing]]
            [decker.card-file :as card-file]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]
            [decker.test-support :as support])
  (:import [java.io File]))

(deftest fixture-to-lookup
  (let [cards (card-file/read-cards "test/fixtures/cards.jsonl")
        lookup #(support/with-cards cards
                  (fn [db] (catalogue/lookup-printing (first (decklist/parse-arena %)) db)))]
    (is (vector? cards))
    (is (= 10 (count cards)))
    (is (= ["plains-old" "split"] (mapv :id [(first cards) (peek cards)])))
    (is (= "island-55" (:id (lookup "2 Island (RQS) 55"))))
    (is (= "infantry" (:id (lookup "1 Icatian Infantry (OLD) 12a"))))
    (is (= [{:name "Day"} {:name "Night"}] (:faces (lookup "1 Day (NEW) 20"))))))

(def sample-row
  "{\"id\":\"sample\",\"name\":\"Île\",\"lang\":\"fr\",\"set\":\"RQS\",\"collector_number\":\"055a\"}")

(deftest normalize-only-the-set-code
  (is (= {:id "sample" :name "Île" :lang "fr" :faces []
          :printing {:set "rqs" :collector-number "055a"}}
         (card-file/parse-card-line sample-row))))

(deftest bad-row-location
  (let [file (File/createTempFile "decker-cards-" ".jsonl")]
    (try
      (doseq [[row expected] [["{" {:type ::card-file/invalid-json}]
                              [(str sample-row " {}") {:type ::card-file/invalid-json}]
                              ["[]" {:type ::card-file/invalid-card}]
                              ["{}" {:type ::card-file/invalid-card :field "id"}]]]
        (testing row
          (spit file (str sample-row "\r\n \t\r\n" row) :encoding "UTF-8")
          (let [error (try (card-file/read-cards file) nil
                           (catch clojure.lang.ExceptionInfo e e))]
            (is (= (assoc expected :path (str file) :line 3) (ex-data error)))
            (is (some-> error ex-message (.contains (str file ":3:"))))
            (when (= row (str sample-row " {}"))
              (is (thrown-with-msg? Exception #"(?i)extra data" (card-file/parse-card-line row)))
              (is (re-find #"(?i)extra data" (ex-message error)))))))
      (spit file (str "\n" sample-row "\n \t\n") :encoding "UTF-8")
      (is (= ["Île"] (mapv :name (card-file/read-cards file))))
      (finally (.delete file)))))
