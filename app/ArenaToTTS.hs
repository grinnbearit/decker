{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Command (atomicWrite, parseArguments, printSetSummary, protectInputs, runCommand)
import Control.Monad (foldM)
import Data.Aeson (encode)
import Data.List (nub)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import qualified Data.Text as Text
import qualified Data.Text.IO as TextIO
import Decker.Catalogue (relevantCard, resolveArena)
import Decker.Decklist (DeckEntry (..), parseArena)
import Decker.Printing (Printing (..))
import Decker.Sheets.Index (readIndexes, sheetIndexPath)
import Decker.TTS (buildTTS, defaultBackUrl)
import Scryfall.CardFile (readCards)
import System.Exit (die)
import System.FilePath (dropExtension, stripExtension, takeFileName)

data Options = Options
  { cardsPath :: FilePath
  , outputPath :: FilePath
  , deckName :: Maybe Text
  , backUrl :: Text
  , sheetIndexes :: [FilePath]
  , sheetsDirectory :: FilePath
  }

main :: IO ()
main = runCommand usage $ \args -> do
  (input, flags) <- either die pure (parseArguments args)
  let filename = takeFileName input
      baseName = fromMaybe (dropExtension filename) (stripExtension "arena.txt" filename)
  options <- either die pure (foldM applyOption (defaults baseName) flags)
  entries <- TextIO.readFile input >>= either die pure . parseArena
  let requiredSets = nub [printingSet printing | entry <- entries, Just printing <- [requestedPrinting entry]]
      indexPaths = if null (sheetIndexes options)
        then [sheetIndexPath (sheetsDirectory options) set | set <- requiredSets]
        else sheetIndexes options
  protectInputs ([input, cardsPath options] <> indexPaths) (outputPath options)
  indexes <- readIndexes indexPaths
  putStrLn "Scanning card data..."
  cards <- readCards (relevantCard entries) (cardsPath options)
  resolved <- either die pure (resolveArena cards entries)
  let title = fromMaybe (Text.pack baseName) (deckName options)
  tts <- either die pure (buildTTS indexes title (backUrl options) resolved)
  atomicWrite (outputPath options) (encode tts)
  putStrLn ("Wrote " <> show (length resolved) <> " cards to " <> outputPath options)
  printSetSummary resolved
  where
    defaults baseName = Options "data/cards.jsonl.gz" (baseName <> ".json") Nothing defaultBackUrl [] "sheets"

applyOption :: Options -> (String, String) -> Either String Options
applyOption options (flag, value) = case flag of
  "--cards" -> Right options {cardsPath = value}
  "--output" -> Right options {outputPath = value}
  "--name" -> Right options {deckName = Just (Text.pack value)}
  "--back-url" -> Right options {backUrl = Text.pack value}
  "--sheets" -> Right options {sheetIndexes = sheetIndexes options <> [value]}
  "--sheets-dir" -> Right options {sheetsDirectory = value}
  _ -> Left ("Unknown option: " <> flag)

usage :: String
usage = unlines
  [ "Usage: cabal run arena-to-tts -- ARENA_DECKLIST [OPTIONS]"
  , ""
  , "  --name NAME     TTS deck name (default: input name without .arena.txt or extension)"
  , "  --output FILE   TTS Saved Object (default: NAME.json in the current directory)"
  , "  --cards FILE    JSONL or .jsonl.gz (default: data/cards.jsonl.gz)"
  , "  --back-url URL  Custom card-back image"
  , "  --sheets-dir DIR  Find SET.sheets.json here (default: sheets)"
  , "  --sheets FILE     Explicit index; replaces discovery (repeat for multiple sets)"
  , ""
  , "Every row must specify an exact (SET) collector-number. No set metadata is"
  , "needed. For name-only lists, run deck-to-arena first."
  , "The deck's set codes select lowercase index filenames, e.g. fem.sheets.json."
  ]
