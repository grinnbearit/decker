{-# LANGUAGE OverloadedStrings #-}

module Scryfall
  ( Set (..)
  , parseSets
  ) where

import Data.Aeson (ToJSON (toJSON), object, (.=))
import Data.List (tails)
import Data.Maybe (listToMaybe, mapMaybe)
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
parseSets :: Text -> Either String [Set]
parseSets html =
  case mapMaybe parseRow rows of
    [] -> Left "No sets found; Scryfall's HTML structure may have changed"
    sets -> Right sets
  where
    rows = partitions isTableRow (parseTags html)

parseRow :: [Tag Text] -> Maybe Set
parseRow row =
  case partitions isTableCell row of
    [nameCell, _cardsCell, dateCell, _languagesCell] -> do
      (setName, setCode) <- parseNameCell nameCell
      releaseDate <- parseDateCell dateCell
      pure Set {name = setName, code = Text.toLower setCode, releasedAt = releaseDate}
    _ -> Nothing

parseNameCell :: [Tag Text] -> Maybe (Text, Text)
parseNameCell cell = do
  setName <- elementText "span" (hasClass "set-name-text") cell
  setCode <- elementText "small" (const True) cell
  pure (setName, setCode)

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
