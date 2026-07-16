{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Control.Monad (unless)
import Data.Aeson (eitherDecode, encode)
import qualified Data.ByteString.Lazy.Char8 as LazyByteString
import Data.Text (Text)
import qualified Data.Text as Text
import Data.Time (UTCTime, fromGregorian)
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
    (Left "No sets found; Scryfall's HTML structure may have changed")
    (parseSets rowWithMissingCell)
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
  putStrLn "All tests passed"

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

bulkDataJson :: LazyByteString.ByteString
bulkDataJson =
  LazyByteString.unlines
    [ "{"
    , "  \"name\": \"Default Cards\","
    , "  \"updated_at\": \"2026-07-15T21:10:00.130+00:00\","
    , "  \"jsonl_download_uri\": \"https://data.scryfall.io/default-cards.jsonl.gz\""
    , "}"
    ]
