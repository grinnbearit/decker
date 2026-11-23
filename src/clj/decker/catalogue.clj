(ns decker.catalogue
  (:require [clojure.string :as str]
            [decker.card-store :as store])
  (:import [java.util Locale]))

(defn- name-key [name]
  (.toLowerCase (str/join " " (re-seq #"(?U)\S+" name)) Locale/ROOT))

(defn- lookup-error! [{:keys [line name printing]} problem message]
  (throw (ex-info (str "Decklist line " line " (" name "): " message)
                  (merge {:type ::lookup-error :line line :name name :printing printing}
                         problem))))

(defn lookup-printing
  "Return the English card for one parsed Arena entry from a catalogue database.
  Quantity stays on the entry. Card maps have :id, :name, :lang, :printing and
  :faces, matching the card reader's output. The first :faces name, when
  present, is also accepted. Lookup failures carry the source line in ex-data."
  [{:keys [name printing] :as entry} db]
  (when-not printing
    (lookup-error! entry {:reason :printing-required} "expected an exact printing"))
  (let [[card another] (store/printings-at db (:set printing) (:collector-number printing))]
    (cond
      (nil? card)
      (lookup-error! entry {:reason :missing-printing} "printing not found in English card data")

      another
      (lookup-error! entry {:reason :ambiguous-printing} "multiple English cards have this printing")

      (some #{(name-key name)} [(name-key (:name card))
                                (some-> card :faces first :name name-key)])
      card

      :else
      (lookup-error! entry {:reason :name-mismatch :actual-name (:name card)}
                     (str "printing belongs to " (:name card))))))
