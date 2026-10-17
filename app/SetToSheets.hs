{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Command (parseArguments, printSetSummary, runCommand)
import Control.Monad (foldM)
import qualified Data.Text as Text
import Decker.Sheets.Build
import System.Exit (die)
import System.IO (BufferMode (LineBuffering), hSetBuffering, stdout)

main :: IO ()
main = runCommand usage $ \args -> do
  hSetBuffering stdout LineBuffering
  (input, flags) <- either die pure (parseArguments args)
  options <- either die pure (foldM applyOption (SheetBuildOptions "data/cards.jsonl.gz" "sheets" "data/images") flags)
  result <- generateSheets putStrLn options (Text.pack input)
  putStrLn ("Wrote " <> show (buildSheetCount result) <> " sheets for " <> show (length (buildCards result)) <> " printings to " <> outputDirectory options)
  putStrLn ("Upload the PNGs and a card back, then fill in each sheet's url and back_url in " <> buildIndexPath result)
  printSetSummary (buildCards result)

applyOption :: SheetBuildOptions -> (String, String) -> Either String SheetBuildOptions
applyOption options (flag, value) = case flag of
  "--cards" -> Right options {cardsPath = value}
  "--output" -> Right options {outputDirectory = value}
  "--cache" -> Right options {cacheDirectory = value}
  _ -> Left ("Unknown option: " <> flag)

usage :: String
usage = unlines
  [ "Usage: cabal run set-to-sheets -- SET [OPTIONS]"
  , ""
  , "  --cards FILE  JSONL or .jsonl.gz (default: data/cards.jsonl.gz)"
  , "  --output DIR  PNGs and SET.sheets.json (default: sheets)"
  , "  --cache DIR   Downloaded source images (default: data/images)"
  , ""
  , "Creates 10x7 RGB sheets with 69 usable slots, 400x560 pixels per card."
  , "English paper printings only. Both faces of double-faced cards get slots."
  , "Upload the PNGs and a card back; fill in each sheet's url and back_url."
  , "Reuse one back URL across sheets, or choose a different back for each."
  , "arena-to-tts finds indexes in ./sheets, or via --sheets-dir DIR."
  , "Existing indexes are kept."
  ]
