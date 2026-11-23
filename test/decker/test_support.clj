(ns decker.test-support
  (:require [decker.card-store :as store]))

(defn with-cards [cards f]
  (let [catalogue (store/open-memory cards)]
    (try (f (:db catalogue))
         (finally (store/close! catalogue)))))
