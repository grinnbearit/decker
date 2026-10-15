{-# LANGUAGE OverloadedStrings #-}

module Scryfall
  ( Set (..)
  , parseSets
  ) where

import Data.Aeson (FromJSON (parseJSON), ToJSON (toJSON), object, withObject, (.:), (.=))
import Data.List (tails)
import Data.Maybe (listToMaybe)
import Data.Text (Text)
import qualified Data.Text as Text
import Data.Time (Day, defaultTimeLocale, parseTimeM)
import Text.HTML.TagSoup (Attribute, Tag (..), innerText, parseTags, partitions)

-- | The small slice of Scryfall's set data that we want to keep.
data Set = Set
  { name :: Text
  , code :: Text
  , releasedAt :: Day
  }
  deriving (Eq, Show)

instance FromJSON Set where
  parseJSON = withObject "Set" $ \o ->
    Set <$> o .: "name" <*> (Text.toLower <$> o .: "code") <*> o .: "released_at"

instance ToJSON Set where
  toJSON set =
    object
      [ "name" .= name set
      , "code" .= code set
      , "released_at" .= releasedAt set
      ]

-- | Turn the HTML from https://scryfall.com/sets into domain values.
--
-- Keeping this function pure makes it possible to test the interesting part of
-- the scraper without making a network request.
-- Rows with a set-name marker or a /sets/ link must parse successfully; headers
-- and unrelated rows are ignored. Row numbers refer to all HTML table rows.
parseSets :: Text -> Either String [Set]
parseSets html = do
  sets <- traverse parseSetRow setRows
  case sets of
    [] -> Left "No sets found; Scryfall's HTML structure may have changed"
    _ -> Right sets
  where
    rows = map (takeWhile (not . isClosingTag "tr")) (partitions isTableRow (parseTags html))
    setRows = filter (any isSetMarker . snd) (zip [1 :: Int ..] rows)
    parseSetRow (rowNumber, row) =
      case parseRow row of
        Left message -> Left ("Could not parse set row " <> show rowNumber <> ": " <> message)
        Right set -> Right set

isSetMarker :: Tag Text -> Bool
isSetMarker (TagOpen tag attributes) =
  hasClass "set-name-text" attributes
    || (tag == "a" && maybe False (Text.isPrefixOf "/sets/") (lookup "href" attributes))
isSetMarker _ = False

parseRow :: [Tag Text] -> Either String Set
parseRow row =
  case partitions isTableCell row of
    [nameCell, _cardsCell, dateCell, _languagesCell] -> do
      (setName, setCode) <- parseNameCell nameCell
      releaseDate <-
        maybe
          (Left ("invalid release date " <> show (Text.strip (innerText dateCell)) <> "; expected YYYY-MM-DD"))
          Right
          (parseDateCell dateCell)
      pure Set {name = setName, code = Text.toLower setCode, releasedAt = releaseDate}
    cells -> Left ("expected 4 cells, found " <> show (length cells))

parseNameCell :: [Tag Text] -> Either String (Text, Text)
parseNameCell cell = do
  setName <- requiredText "set name" (elementText "span" (hasClass "set-name-text") cell)
  setCode <- requiredText "set code" (elementText "small" (const True) cell)
  pure (setName, setCode)

requiredText :: String -> Maybe Text -> Either String Text
requiredText label value =
  case value of
    Just text | not (Text.null text) -> Right text
    _ -> Left ("missing or empty " <> label)

parseDateCell :: [Tag Text] -> Maybe Day
parseDateCell =
  parseTimeM True defaultTimeLocale "%F"
    . Text.unpack
    . Text.strip
    . innerText

elementText :: Text -> ([Attribute Text] -> Bool) -> [Tag Text] -> Maybe Text
elementText tagName attributesMatch tags =
  listToMaybe
    [ Text.strip (innerText (takeWhile (not . isClosingTag tagName) rest))
    | TagOpen name' attributes : rest <- tails tags
    , name' == tagName
    , attributesMatch attributes
    ]

hasClass :: Text -> [Attribute Text] -> Bool
hasClass wanted attributes =
  maybe False (wanted `elem`) (Text.words <$> lookup "class" attributes)

isTableRow :: Tag Text -> Bool
isTableRow (TagOpen "tr" _) = True
isTableRow _ = False

isTableCell :: Tag Text -> Bool
isTableCell (TagOpen "td" _) = True
isTableCell _ = False

isClosingTag :: Text -> Tag Text -> Bool
isClosingTag wanted (TagClose actual) = wanted == actual
isClosingTag _ _ = False
