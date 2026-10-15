{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Control.Monad (unless)
import Data.Aeson (eitherDecode, encode)
import qualified Data.ByteString.Lazy.Char8 as LazyByteString
import Data.Text (Text)
import qualified Data.Text as Text
import Data.Time (UTCTime, fromGregorian)
import DeckTest (runDeckTests)
import SheetTest (runSheetTests)
import WorkflowTest (runWorkflowTests)
import Scryfall (Set (..), parseSets)
import Scryfall.BulkData (BulkData (..))
import System.Exit (die)

main :: IO ()
main = do
  let expectedBulkData =
        BulkData
          { bulkName = "Default Cards"
          , updatedAt = read "2026-07-15 21:10:00.13 UTC" :: UTCTime
          , jsonlDownloadUri = "https://data.scryfall.io/default-cards.jsonl.gz"
          }

  assertEqual
    "parses fields from their cells and normalises the code"
    (Right [Set "Alpha & Friends" "tst" (fromGregorian 2025 1 31)])
    (parseSets sampleHtml)
  assertEqual
    "rejects a row with an unexpected number of cells"
    (Left "Could not parse set row 1: expected 4 cells, found 3")
    (parseSets rowWithMissingCell)
  assertEqual
    "keeps multiple valid sets in document order"
    (Right [Set "Alpha & Friends" "tst" (fromGregorian 2025 1 31), Set "Beta" "bet" (fromGregorian 2025 1 31)])
    (parseSets (sampleHtml <> Text.replace "Alpha &amp; Friends" "Beta" (Text.replace "TST" "BET" sampleHtml)))
  assertEqual
    "ignores headers and unrelated rows"
    (Right [Set "Alpha & Friends" "tst" (fromGregorian 2025 1 31)])
    (parseSets (unrelatedRows <> sampleHtml <> unrelatedRows))
  assertEqual
    "counts headers and unrelated rows in error locations"
    (Left "Could not parse set row 3: expected 4 cells, found 3")
    (parseSets (unrelatedRows <> rowWithMissingCell))
  mapM_ assertMalformedRow
    [ ("missing cell", rowWithMissingCell, "expected 4 cells, found 3")
    , ("extra cell", Text.replace "</tr>" "<td>extra</td></tr>" sampleHtml, "expected 4 cells, found 5")
    , ("missing name", Text.replace "set-name-text" "changed-class" sampleHtml, "missing or empty set name")
    , ("empty name", Text.replace "Alpha &amp; Friends" "   " sampleHtml, "missing or empty set name")
    , ("missing code", Text.replace "<small>TST</small>" "" sampleHtml, "missing or empty set code")
    , ("empty code", Text.replace "<small>TST</small>" "<small> </small>" sampleHtml, "missing or empty set code")
    , ("invalid date", Text.replace "2025-01-31" "not-a-date" sampleHtml, "invalid release date \"not-a-date\"; expected YYYY-MM-DD")
    , ("impossible date", Text.replace "2025-01-31" "2025-02-30" sampleHtml, "invalid release date \"2025-02-30\"; expected YYYY-MM-DD")
    , ("empty date", Text.replace "2025-01-31" "" sampleHtml, "invalid release date \"\"; expected YYYY-MM-DD")
    ]
  assertEqual
    "reports unexpected markup"
    (Left "No sets found; Scryfall's HTML structure may have changed")
    (parseSets "<html><body>nothing here</body></html>")
  assertEqual
    "parses bulk data metadata"
    (Right expectedBulkData)
    (eitherDecode bulkDataJson)
  assertEqual
    "round-trips bulk data metadata"
    (Right expectedBulkData)
    (eitherDecode (encode expectedBulkData))
  runDeckTests
  runSheetTests
  runWorkflowTests
  putStrLn "All tests passed"

assertMalformedRow :: (String, Text, String) -> IO ()
assertMalformedRow (label, malformedHtml, reason) = do
  assertEqual
    ("rejects partial results for " <> label)
    (Left ("Could not parse set row 2: " <> reason))
    (parseSets (sampleHtml <> malformedHtml))
  assertEqual
    ("rejects a leading malformed row for " <> label)
    (Left ("Could not parse set row 1: " <> reason))
    (parseSets (malformedHtml <> sampleHtml))

assertEqual :: (Eq a, Show a) => String -> a -> a -> IO ()
assertEqual label expected actual =
  unless (expected == actual) . die $
    label <> "\nexpected: " <> show expected <> "\n but got: " <> show actual

sampleHtml :: Text
sampleHtml =
  Text.unlines
    [ "<table class=\"checklist\">"
    , "  <tbody>"
    , "    <tr>"
    , "      <td><a href=\"/sets/tst\"><svg><text>ignored</text></svg>"
    , "        <span class=\"set-name-text\">Alpha &amp; Friends</span> <small>TST</small>"
    , "      </a></td>"
    , "      <td><a href=\"/sets/tst\">42 <small>WRONG</small> 1999-12-31</a></td>"
    , "      <td><a href=\"/sets/tst\">2025-01-31</a></td>"
    , "      <td><span>en</span></td>"
    , "    </tr>"
    , "  </tbody>"
    , "</table>"
    ]

rowWithMissingCell :: Text
rowWithMissingCell =
  Text.unlines
    [ "<table class=\"checklist\">"
    , "  <tr>"
    , "    <td><span class=\"set-name-text\">Alpha</span> <small>TST</small></td>"
    , "    <td>42</td>"
    , "    <td>2025-01-31</td>"
    , "  </tr>"
    , "</table>"
    ]

unrelatedRows :: Text
unrelatedRows =
  "<table><tr><th>Name</th><th>Cards</th><th>Date</th><th>Languages</th></tr>"
    <> "<tr><td>Unrelated</td><td>42</td><td>2025-01-31</td><td>en</td></tr></table>"

bulkDataJson :: LazyByteString.ByteString
bulkDataJson =
  LazyByteString.unlines
    [ "{"
    , "  \"name\": \"Default Cards\","
    , "  \"updated_at\": \"2026-07-15T21:10:00.130+00:00\","
    , "  \"jsonl_download_uri\": \"https://data.scryfall.io/default-cards.jsonl.gz\""
    , "}"
    ]
