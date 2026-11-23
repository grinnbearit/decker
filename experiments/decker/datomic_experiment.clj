(ns decker.datomic-experiment
  "A ten-card learning experiment, enabled with Leiningen's :datomic profile."
  (:require [clojure.string :as str]
            [datomic.client.api :as d]
            [decker.card-file :as card-file])
  (:import [java.util Locale]))

;; Schema describes attributes rather than tables.
(def schema
  [{:db/ident :card/id :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one :db/unique :db.unique/identity}
   {:db/ident :card/name :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/name-key :db/valueType :db.type/string
    :db/cardinality :db.cardinality/many}
   {:db/ident :card/lang :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/set :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/collector-number :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}])

(defn- name-key [name]
  (.toLowerCase (str/join " " (re-seq #"(?U)\S+" name)) Locale/ROOT))

(defn card->tx
  "Project an already imported card into Datomic assertions.
  Name aliases are a set, not an ordered collection of faces."
  [{:keys [id name lang printing faces]}]
  {:card/id id
   :card/name name
   :card/lang lang
   :card/set (:set printing)
   :card/collector-number (:collector-number printing)
   :card/name-key (into #{(name-key name)}
                        (map (comp name-key :name))
                        (take 1 faces))})

(def printing-query
  '[:find ?id ?name ?set ?number
    :in $ ?set ?number
    :where
    [?card :card/set ?set]
    [?card :card/collector-number ?number]
    [?card :card/lang "en"]
    [?card :card/id ?id]
    [?card :card/name ?name]])

(def name-query
  '[:find ?id ?name ?set ?number
    :in $ ?key
    :where
    [?card :card/name-key ?key]
    [?card :card/lang "en"]
    [?card :card/id ?id]
    [?card :card/name ?name]
    [?card :card/set ?set]
    [?card :card/collector-number ?number]])

(defn printings-at [db set-code collector-number]
  (d/q {:query printing-query :args [db set-code collector-number]}))

(defn printings-named [db name]
  (d/q {:query name-query :args [db (name-key name)]}))

(defn memory-client []
  (d/client {:server-type :datomic-local
             :system (str "decker-experiment-" (random-uuid))
             :storage-dir :mem}))

(defn -main [& _]
  (let [client (memory-client)]
    (d/create-database client {:db-name "cards"})
    (try
      (let [conn (d/connect client {:db-name "cards"})
            cards (card-file/read-cards "test/fixtures/cards.jsonl")]
        (d/transact conn {:tx-data schema})
        (let [{:keys [db-before db-after]} (d/transact conn {:tx-data (mapv card->tx cards)})]
          (println "Before import:" (count (printings-at db-before "rqs" "55")))
          (println "Island:" (sort (printings-at db-after "rqs" "55")))
          (println "Plains:" (sort (printings-named db-after "Plains")))))
      (finally
        (d/delete-database client {:db-name "cards"})
        (shutdown-agents)))))

;; Evaluate these forms individually after lein with-profile +datomic repl.
(comment
  (def client (memory-client))
  (d/create-database client {:db-name "cards"})
  (def conn (d/connect client {:db-name "cards"}))
  (d/transact conn {:tx-data schema})
  (def cards (card-file/read-cards "test/fixtures/cards.jsonl"))
  (def imported (d/transact conn {:tx-data (mapv card->tx cards)}))
  (def db (:db-after imported))

  (printings-at db "rqs" "55")
  (printings-named db "plains")
  (printings-named db "Day")
  (printings-at (:db-before imported) "rqs" "55")

  ;; A unique ID also supports pull without a query.
  (d/pull db [:card/id :card/name :card/name-key] [:card/id "double"])
  (d/delete-database client {:db-name "cards"}))
