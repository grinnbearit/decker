{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Command (atomicWrite, parseArguments, printSetSummary, protectInputs, runCommand)
import Control.Monad (foldM)
import Data.Aeson (eitherDecodeFileStrict')
import qualified Data.ByteString.Lazy as LazyByteString
import Data.Maybe (isJust)
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Text
import qualified Data.Text.IO as TextIO
import Decker.Catalogue (relevantCard)
import Decker.Decklist (DeckEntry (..), parseDecklist)
import Decker.Resolve (Selection (..), renderArena, resolveDeck, selectSets)
import Scryfall.CardFile (readCards)
import System.Exit (die)
import System.FilePath (replaceExtension, takeFileName)

data Options = Options
  { cardsPath :: FilePath
  , setsPath :: FilePath
  , outputPath :: FilePath
  , selection :: Selection
  }

main :: IO ()
main = runCommand usage $ \args -> do
  (input, flags) <- either die pure (parseArguments args)
  options <- either die pure (foldM applyOption (defaults input) flags)
  entries <- TextIO.readFile input >>= either die pure . parseDecklist
  let s = selection options
      needsSets = any ((== Nothing) . requestedPrinting) entries
        || isJust (oldestSet s) || isJust (newestSet s) || not (null (skippedSets s))
  protectInputs ([input, cardsPath options] <> [setsPath options | needsSets]) (outputPath options)
  sets <- if needsSets
    then eitherDecodeFileStrict' (setsPath options) >>= either (die . ("Cannot read sets: " <>)) pure
    else pure []
  eligible <- either die pure (selectSets s sets)
  putStrLn "Scanning card data..."
  cards <- readCards (relevantCard entries) (cardsPath options)
  resolved <- either die pure (resolveDeck eligible cards entries)
  atomicWrite (outputPath options) (LazyByteString.fromStrict (Text.encodeUtf8 (renderArena resolved)))
  putStrLn ("Wrote " <> show (length resolved) <> " cards to " <> outputPath options)
  printSetSummary resolved
  where
    defaults input = Options "data/cards.jsonl.gz" "sets.json" (replaceExtension (takeFileName input) "arena.txt") (Selection Nothing Nothing [])

applyOption :: Options -> (String, String) -> Either String Options
applyOption options (flag, value) =
  let setCode = Text.toLower (Text.pack value)
      s = selection options
   in case flag of
        "--cards" -> Right options {cardsPath = value}
        "--sets" -> Right options {setsPath = value}
        "--output" -> Right options {outputPath = value}
        "--oldest" -> Right options {selection = s {oldestSet = Just setCode}}
        "--newest" -> Right options {selection = s {newestSet = Just setCode}}
        "--skip" -> Right options {selection = s {skippedSets = skippedSets s <> [setCode]}}
        _ -> Left ("Unknown option: " <> flag)

usage :: String
usage = unlines
  [ "Usage: cabal run deck-to-arena -- DECKLIST [OPTIONS]"
  , ""
  , "  --oldest SET   Earliest eligible set (inclusive release date)"
  , "  --newest SET   Latest eligible set (inclusive release date)"
  , "  --skip SET     Exclude a set; repeat for multiple sets"
  , "  --output FILE  Arena decklist (default: NAME.arena.txt in the current directory)"
  , "  --cards FILE   JSONL or .jsonl.gz (default: data/cards.jsonl.gz)"
  , "  --sets FILE    Set metadata (default: sets.json; needed for name-only cards/filters)"
  , ""
  , "Uses each card's newest eligible English paper set and cycles distinct artwork."
  , "Existing exact printings are preserved. This command does not generate TTS objects."
  ]
