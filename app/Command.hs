{-# LANGUAGE OverloadedStrings #-}

module Command (runCommand, parseArguments, protectInputs, atomicWrite, printSetSummary) where

import Control.Exception (IOException, catch)
import Data.List (isPrefixOf)
import qualified Data.Text as Text
import qualified Data.Text.IO as TextIO
import Decker.Catalogue (imageQualityCounts, setCounts)
import Decker.Files (atomicWrite, protectInputs)
import Decker.Printing (Printing (..))
import Scryfall.Card (Card (..))
import System.Environment (getArgs)
import System.Exit (die)

runCommand :: String -> ([String] -> IO ()) -> IO ()
runCommand usage action = run `catch` reportIOError
  where
    run = do
      args <- getArgs
      if args == ["--help"] || null args then putStrLn usage else action args
    reportIOError :: IOException -> IO ()
    reportIOError = die . show

parseArguments :: [String] -> Either String (FilePath, [(String, String)])
parseArguments (input : args)
  | not ("--" `isPrefixOf` input) = (,) input <$> pairs args
  where
    pairs [] = Right []
    pairs (flag : value : rest)
      | "--" `isPrefixOf` flag, not (null value || "--" `isPrefixOf` value) =
          ((flag, value) :) <$> pairs rest
    pairs (flag : _) = Left ("Missing value or invalid option: " <> flag)
parseArguments _ = Left "Expected an input filename followed by options; see --help"

printSetSummary :: [Card] -> IO ()
printSetSummary cards = do
  putStrLn "Sets used (card copies):"
  mapM_ printSet (setCounts cards)
  putStrLn "Image quality (card copies):"
  mapM_ (TextIO.putStrLn . ("  " <>) . formatCount) (imageQualityCounts cards)
  where
    printSet (setCode, count) = do
      let qualities = imageQualityCounts (filter ((== setCode) . printingSet . cardPrinting) cards)
      TextIO.putStrLn ("  " <> formatCount (Text.toUpper setCode, count)
        <> " (" <> Text.intercalate ", " (map formatCount qualities) <> ")")
    formatCount (label, count) = label <> ": " <> Text.pack (show count)
