(defproject decker "0.1.0-SNAPSHOT"
  :description "Convert Magic decklists into Tabletop Simulator objects."
  :dependencies [[org.clojure/clojure "1.12.6"]
                 [org.clojure/data.json "2.5.2"]]
  :source-paths ["src/clj"]
  :test-paths ["test"]
  :profiles {:dev {:source-paths ["dev"]}
             :datomic {:dependencies [[com.datomic/local "1.0.301"]]
                       :source-paths ["experiments"]
                       :test-paths ["test-datomic"]}})
