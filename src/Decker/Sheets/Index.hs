{-# LANGUAGE OverloadedStrings #-}

module Decker.Sheets.Index
  ( SheetIndex (..), Sheet (..), SheetCard (..), Slot (..), ImageRef (..)
  , validateIndex, sheetImages, encodeIndex, readIndexes, sheetIndexPath
  ) where

import Control.Monad (filterM, unless)
import Data.Aeson
import qualified Data.ByteString.Lazy as Bytes
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Printing (Printing (..))
import Scryfall.Card
import System.Directory (doesFileExist)
import System.FilePath ((</>))

data SheetIndex = SheetIndex { indexSheets :: [Sheet], indexCards :: [SheetCard] }
  deriving (Eq, Show)
data Sheet = Sheet
  { sheetFile :: Text, sheetUrl :: Maybe Text, sheetBackUrl :: Maybe Text
  , sheetColumns :: Int, sheetRows :: Int }
  deriving (Eq, Show)
data SheetCard = SheetCard
  { indexedId :: Text, indexedPrinting :: Printing, indexedName :: Text, indexedFaces :: [Slot] }
  deriving (Eq, Show)
data Slot = Slot { slotSheet :: Text, slotNumber :: Int }
  deriving (Eq, Show)
data ImageRef = ImageRef
  { imageUrl :: Text, imageBackUrl :: Text, imageColumns :: Int, imageRows :: Int, imageSlot :: Int }
  deriving (Eq, Ord, Show)

instance ToJSON SheetIndex where
  toJSON index = object ["version" .= (1 :: Int), "sheets" .= indexSheets index, "cards" .= indexCards index]
instance FromJSON SheetIndex where
  parseJSON = withObject "sheet index" $ \o -> do
    version <- o .: "version"
    unless (version == (1 :: Int)) (fail "Unsupported sheet index version")
    index <- SheetIndex <$> o .: "sheets" <*> o .: "cards"
    either fail (const (pure index)) (validateIndex index)
instance ToJSON Sheet where
  toJSON s = object
    [ "file" .= sheetFile s, "url" .= sheetUrl s, "back_url" .= sheetBackUrl s
    , "columns" .= sheetColumns s, "rows" .= sheetRows s ]
instance FromJSON Sheet where
  parseJSON = withObject "sheet" $ \o -> Sheet <$> o .: "file" <*> o .:? "url"
    <*> o .:? "back_url" <*> o .: "columns" <*> o .: "rows"
instance ToJSON SheetCard where
  toJSON c = object
    [ "id" .= indexedId c, "set" .= printingSet (indexedPrinting c)
    , "collector_number" .= collectorNumber (indexedPrinting c)
    , "name" .= indexedName c, "faces" .= indexedFaces c ]
instance FromJSON SheetCard where
  parseJSON = withObject "indexed card" $ \o -> SheetCard <$> o .: "id"
    <*> (Printing <$> (Text.toLower <$> o .: "set") <*> o .: "collector_number")
    <*> o .: "name" <*> o .: "faces"
instance ToJSON Slot where
  toJSON s = object ["sheet" .= slotSheet s, "slot" .= slotNumber s]
instance FromJSON Slot where
  parseJSON = withObject "sheet slot" $ \o -> Slot <$> o .: "sheet" <*> o .: "slot"

validateIndex :: SheetIndex -> Either String ()
validateIndex index = do
  unless (not (null (indexCards index))) (Left "Sheet index contains no cards")
  unique "sheet filenames" (map sheetFile (indexSheets index))
  unique "card IDs" (map indexedId (indexCards index))
  unique "printings" (map indexedPrinting (indexCards index))
  mapM_ checkSheet (indexSheets index)
  mapM_ checkCard (indexCards index)
  where
    sheets = Map.fromList [(sheetFile s, s) | s <- indexSheets index]
    checkSheet s = do
      unless (not (Text.null (sheetFile s))) (Left "Empty sheet filename")
      unless (sheetColumns s >= 1 && sheetColumns s <= 10 && sheetRows s >= 1 && sheetRows s <= 7
        && sheetColumns s * sheetRows s > 1) (Left "Sheet dimensions must fit a 10x7 grid with a reserved final cell")
    checkCard c = do
      unless (not (Text.null (indexedId c))) (Left "Empty indexed card ID")
      unless (length (indexedFaces c) `elem` [1, 2]) (Left "Indexed cards must have one or two image faces")
      mapM_ checkSlot (indexedFaces c)
    checkSlot slot = case Map.lookup (slotSheet slot) sheets of
      Nothing -> Left ("Unknown sheet: " <> Text.unpack (slotSheet slot))
      Just s -> unless (slotNumber slot >= 0 && slotNumber slot < sheetColumns s * sheetRows s - 1)
        (Left ("Invalid or reserved slot on " <> Text.unpack (sheetFile s)))

unique :: Ord a => String -> [a] -> Either String ()
unique label xs = unless (Map.size (Map.fromList [(x, ()) | x <- xs]) == length xs) (Left ("Duplicate " <> label <> " in sheet indexes"))

-- Resolve once before generating TTS. Missing uploads are errors only for
-- requested sheets; an index may include other sheets not yet uploaded.
sheetImages :: [SheetIndex] -> [Card] -> Either String (Map.Map Text [ImageRef])
sheetImages indexes cards = do
  mapM_ validateIndex indexes
  unique "card IDs" (map indexedId entries)
  unique "printings" (map indexedPrinting entries)
  Map.fromList <$> traverse resolve cards
  where
    entries = concatMap indexCards indexes
    catalogue = Map.fromList [(indexedId c, (c, indexSheets index)) | index <- indexes, c <- indexCards index]
    resolve card = do
      (entry, sheets) <- maybe (Left ("No sheet entry for " <> Text.unpack (cardName card) <> " ("
        <> Text.unpack (printingSet (cardPrinting card)) <> ") " <> Text.unpack (collectorNumber (cardPrinting card)))) Right
        (Map.lookup (cardId card) catalogue)
      unless (indexedPrinting entry == cardPrinting card) (Left "Sheet index printing does not match the card snapshot")
      let faceCount = if cardImage card == Nothing && length (cardFaces card) == 2 then 2 else 1
      unless (length (indexedFaces entry) == faceCount) (Left ("Sheet face count does not match " <> Text.unpack (cardName card)))
      refs <- traverse (resolveSlot sheets) (indexedFaces entry)
      pure (cardId card, refs)
    resolveSlot sheets slot = case filter ((== slotSheet slot) . sheetFile) sheets of
      [s] -> do
        url <- publicUrl s "url" (sheetUrl s)
        backUrl <- publicUrl s "back_url" (sheetBackUrl s)
        pure (ImageRef url backUrl (sheetColumns s) (sheetRows s) (slotNumber slot))
      _ -> Left "Invalid sheet reference"
    publicUrl s field value = case Text.strip <$> value of
      Just u | any (`Text.isPrefixOf` u) ["https://", "http://"] && not (Text.any (`elem` [' ', '\n', '\r', '\t']) u) -> Right u
      _ -> Left ("Add a public image URL to " <> field <> " in the sheet index for " <> Text.unpack (sheetFile s))

-- One sheet per line makes the handful of upload URLs easy to edit, even for
-- a large set. Card coordinates are generated and should be left untouched.
encodeIndex :: SheetIndex -> Bytes.ByteString
encodeIndex index = "{\n  \"version\": 1,\n  \"sheets\": [\n    "
  <> Bytes.intercalate ",\n    " (map encode (indexSheets index))
  <> "\n  ],\n  \"cards\": [\n    "
  <> Bytes.intercalate ",\n    " (map encode (indexCards index)) <> "\n  ]\n}\n"

-- | Shared by generation and discovery; paths are relative to the caller's cwd.
sheetIndexPath :: FilePath -> Text -> FilePath
sheetIndexPath directory code = directory </> Text.unpack (Text.toLower code) <> ".sheets.json"

readIndexes :: [FilePath] -> IO [SheetIndex]
readIndexes paths = do
  missing <- filterM (fmap not . doesFileExist) paths
  unless (null missing) (ioError (userError (unlines
    (["Missing sheet indexes:"] <> map ("  " <>) missing
      <> ["Generate them with set-to-sheets and add their hosted image URLs, or use --sheets-dir DIR to select another directory."]))))
  traverse readIndex paths
  where
    readIndex path = eitherDecodeFileStrict' path
      >>= either (ioError . userError . ((path <> ": ") <>)) pure
