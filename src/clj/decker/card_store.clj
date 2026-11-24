(ns decker.card-store
  "An in-memory Datomic catalogue of normalized card maps."
  (:require [datomic.client.api :as d]))

(def schema
  [{:db/ident :card/id :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one :db/unique :db.unique/identity}
   {:db/ident :card/name :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/lang :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/set :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/collector-number :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :card/faces :db/valueType :db.type/ref
    :db/cardinality :db.cardinality/many :db/isComponent true}
   {:db/ident :face/name :db/valueType :db.type/string
    :db/cardinality :db.cardinality/one}
   {:db/ident :face/position :db/valueType :db.type/long
    :db/cardinality :db.cardinality/one}])

(defn- card->entity [{:keys [id name lang printing faces]}]
  {:card/id id
   :card/name name
   :card/lang lang
   :card/set (:set printing)
   :card/collector-number (:collector-number printing)
   :card/faces (mapv (fn [position face]
                      {:face/position position :face/name (:name face)})
                    (range) faces)})

(defn close!
  "Delete this temporary catalogue. Its database values must no longer be used."
  [{:keys [client]}]
  (d/delete-database client {:db-name "cards"}))

(defn open-memory
  "Import a small collection of normalized cards into a fresh catalogue.
  Returns a handle with :db, an immutable database value. Call close! when done.
  This is an initial import, not an update or snapshot-refresh operation."
  [cards]
  (let [client (d/client {:server-type :datomic-local
                          :system (str "decker-" (random-uuid))
                          :storage-dir :mem})
        store {:client client}]
    (d/create-database client {:db-name "cards"})
    (try
      (let [conn (d/connect client {:db-name "cards"})]
        (d/transact conn {:tx-data schema})
        (assoc store :db (:db-after (d/transact conn {:tx-data (mapv card->entity cards)}))))
      (catch Exception e
        (close! store)
        (throw e)))))

(defn- entity->card [entity]
  {:id (:card/id entity)
   :name (:card/name entity)
   :lang (:card/lang entity)
   :printing {:set (:card/set entity)
              :collector-number (:card/collector-number entity)}
   :faces (mapv (fn [face] {:name (:face/name face)})
                (sort-by :face/position (:card/faces entity)))})

(defn printings-at
  "Return English candidates as card maps, preserving face order.
  Coordinates need not be unique. Result order is unspecified."
  [db set-code collector-number]
  (mapv (comp entity->card first)
        (d/q {:query '[:find (pull ?card [:card/id :card/name :card/lang :card/set
                                         :card/collector-number
                                         {:card/faces [:face/name :face/position]}])
                      :in $ ?set ?number
                      :where
                      [?card :card/set ?set]
                      [?card :card/collector-number ?number]
                      [?card :card/lang "en"]]
              :args [db set-code collector-number]
              :limit -1})))
