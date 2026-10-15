{-# LANGUAGE OverloadedStrings #-}

module Decker.Sheets.Build (SheetBuildOptions (..), SheetBuild (..), generateSheets) where

import Codec.Picture (encodePng)
import Control.Monad (when)
import Data.Char (isAsciiLower, isDigit)
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Files (atomicWrite, protectInputs)
import Decker.ImageCache (cachedImage)
import Decker.Printing (Printing (..))
import Decker.Sheets.Image (renderSheet)
import Decker.Sheets.Index (encodeIndex, sheetIndexPath)
import Decker.Sheets.Plan (planSheets)
import Scryfall.Card (Card (..))
import Scryfall.CardFile (readCards)
import System.Directory (createDirectoryIfMissing, doesFileExist)
import System.FilePath ((</>))

data SheetBuildOptions = SheetBuildOptions
  { cardsPath :: FilePath, outputDirectory :: FilePath, cacheDirectory :: FilePath }

data SheetBuild = SheetBuild
  { buildIndexPath :: FilePath, buildSheetCount :: Int, buildCards :: [Card] }

-- | Complete the images before publishing their index. The progress callback
-- lets the CLI report long-running work without coupling this workflow to stdout.
generateSheets :: (String -> IO ()) -> SheetBuildOptions -> Text -> IO SheetBuild
generateSheets report options requestedSet = do
  let setCode = Text.toLower requestedSet
      indexPath = sheetIndexPath (outputDirectory options) setCode
  when (Text.null setCode || not (Text.all (\c -> isAsciiLower c || isDigit c) setCode))
    (ioError (userError "Expected an alphanumeric set code"))
  protectInputs [cardsPath options] indexPath
  exists <- doesFileExist indexPath
  when exists (ioError (userError (indexPath <> " already exists. Keep published indexes; use --output DIR for a new edition.")))
  report "Scanning card data..."
  cards <- readCards (\c -> printingSet (cardPrinting c) == setCode && cardLanguage c == "en" && "paper" `elem` cardGames c) (cardsPath options)
  (index, pages) <- either (ioError . userError) pure (planSheets setCode cards)
  createDirectoryIfMissing True (outputDirectory options)
  mapM_ writeSheet pages
  atomicWrite indexPath (encodeIndex index)
  pure (SheetBuild indexPath (length pages) cards)
  where
    writeSheet (file, urls) = do
      report ("Building " <> Text.unpack file <> " (" <> show (length urls) <> " images)...")
      images <- traverse (cachedImage (cacheDirectory options) [cardsPath options]) urls
      sheet <- either (ioError . userError) pure (renderSheet images)
      let path = outputDirectory options </> Text.unpack file
      protectInputs [cardsPath options] path
      atomicWrite path (encodePng sheet)
      report ("Wrote " <> path)
