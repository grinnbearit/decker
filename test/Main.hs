{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Control.Monad (unless)
import Data.Text (Text)
import qualified Data.Text as Text
import Data.Time (fromGregorian)
import Scryfall (Set (..), parseSets)
import System.Exit (die)

main :: IO ()
main = do
  assertEqual
    "parses the fields and normalises the code"
    (Right [Set "Alpha & Friends" "tst" (fromGregorian 2025 1 31)])
    (parseSets sampleHtml)
  assertEqual
    "reports unexpected markup"
    (Left "No sets found; Scryfall's HTML structure may have changed")
    (parseSets "<html><body>nothing here</body></html>")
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
    , "      <td><a href=\"/sets/tst\">42</a></td>"
    , "      <td><a href=\"/sets/tst\">2025-01-31</a></td>"
    , "    </tr>"
    , "  </tbody>"
    , "</table>"
    ]
