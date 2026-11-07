(defproject decker "0.1.0-SNAPSHOT"
  :description "Convert Magic decklists into Tabletop Simulator objects."
  :dependencies [[org.clojure/clojure "1.12.6"]]
  :source-paths ["src/clj"]
  :test-paths ["test"]
  :profiles {:dev {:source-paths ["dev"]}})
