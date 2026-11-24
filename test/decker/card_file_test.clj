(ns decker.card-file-test
  (:require [clojure.java.io :as io]
            [clojure.test :refer [deftest is testing]]
            [decker.card-file :as card-file]
            [decker.catalogue :as catalogue]
            [decker.decklist :as decklist]
            [decker.test-support :as support])
  (:import [java.io File FilterInputStream IOException RandomAccessFile]
           [java.util.zip GZIPOutputStream]))

(defn- with-card-file [suffix contents f]
  (let [file (File/createTempFile "decker-cards-" suffix)]
    (try
      (with-open [output (io/output-stream file)
                  writer (io/writer (if (= suffix ".jsonl.gz")
                                      (GZIPOutputStream. output)
                                      output)
                                    :encoding "UTF-8")]
        (.write writer ^String contents))
      (f file)
      (finally (.delete file)))))

(defn- with-tracked-input [f]
  (let [open-stream io/input-stream
        closed? (atom false)]
    (with-redefs [io/input-stream
                  (fn [path]
                    (proxy [FilterInputStream] [(open-stream path)]
                      (close []
                        (proxy-super close)
                        (reset! closed? true))))]
      (f closed?))))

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
  (doseq [suffix [".jsonl" ".jsonl.gz"]
          row ["{" "" " \t"]]
    (testing (str suffix " " row)
      (with-card-file suffix (str sample-row "\r\n" row "\r\n")
        (fn [file]
          (let [error (try (card-file/read-cards file) nil
                           (catch clojure.lang.ExceptionInfo e e))]
            (is (= {:path (str file) :line 2} (ex-data error)))
            (is (instance? Exception (ex-cause error)))
            (is (= (str file ":2: " (ex-message (ex-cause error)))
                   (ex-message error)))))))))

(deftest reduce-plain-and-gzip
  (let [fixture "test/fixtures/cards.jsonl"
        cards (into [(card-file/parse-card-line sample-row)] (card-file/read-cards fixture))
        contents (str sample-row "\r\n" (slurp fixture :encoding "UTF-8"))]
    (doseq [suffix [".jsonl" ".jsonl.gz"]]
      (with-card-file suffix contents
        (fn [file]
          (is (= cards (card-file/read-cards file)))
          (is (= (mapv :id cards)
                 (card-file/reduce-cards (fn [ids card] (conj ids (:id card))) [] (str file))))
          (with-tracked-input
            (fn [closed?]
              (is (= (+ 7 (count cards))
                     (card-file/reduce-cards (fn [n _] (inc n)) 7 file)))
              (is @closed?))))))))

(deftest empty-input-keeps-initial-value
  (doseq [suffix [".jsonl" ".jsonl.gz"]]
    (with-card-file suffix ""
      (fn [file]
        (is (= :initial
               (card-file/reduce-cards (fn [_ _] (throw (Exception. "Unexpected card")))
                                      :initial file)))))))

(deftest early-stop-and-failures-close-input
  (doseq [suffix [".jsonl" ".jsonl.gz"]]
    ;; An invalid second row also proves that reduced stops parsing immediately.
    (with-card-file suffix (str sample-row "\n{\n")
      (fn [file]
        (with-tracked-input
          (fn [closed?]
            (is (= "sample"
                   (card-file/reduce-cards (fn [_ card] (reduced (:id card))) nil file)))
            (is @closed?)))
        (with-tracked-input
          (fn [closed?]
            (is (thrown? clojure.lang.ExceptionInfo
                         (card-file/reduce-cards (fn [n _] (inc n)) 0 file)))
            (is @closed?)))
        (with-tracked-input
          (fn [closed?]
            (let [failure (ex-info "Reducer failed" {:source :reducer})
                  caught (try (card-file/reduce-cards (fn [_ _] (throw failure)) nil file)
                              (catch Exception e e))]
              (is (identical? failure caught))
              (is @closed?))))))))

(deftest invalid-gzip-closes-input
  (doseq [damage [:header :truncated :checksum]]
    (testing (name damage)
      (with-card-file ".jsonl.gz" (str sample-row "\n")
        (fn [file]
          (with-open [bytes (RandomAccessFile. file "rw")]
            (case damage
              :header (.writeByte bytes 0)
              :truncated (.setLength bytes (- (.length bytes) 4))
              :checksum (let [position (- (.length bytes) 8)]
                          (.seek bytes position)
                          (let [checksum-byte (.readUnsignedByte bytes)]
                            (.seek bytes position)
                            (.writeByte bytes (bit-xor checksum-byte 1))))))
          (with-tracked-input
            (fn [closed?]
              (is (thrown? IOException
                           (card-file/reduce-cards (fn [n _] (inc n)) 0 file)))
              (is @closed?))))))))
