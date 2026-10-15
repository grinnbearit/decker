{-# LANGUAGE OverloadedStrings #-}

module Decker.Decklist
  ( DeckEntry (..)
  , parseDecklist
  , parseArena
  , normalizeName
  ) where

import Data.Char (isAlphaNum, isDigit)
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Printing (Printing (..))
import Text.Read (readMaybe)

data DeckEntry = DeckEntry
  { sourceLine :: Int
  , quantity :: Int
  , requestedName :: Text
  , requestedPrinting :: Maybe Printing
  }
  deriving (Eq, Show)

normalizeName :: Text -> Text
normalizeName = Text.toCaseFold . Text.unwords . Text.words

-- | Require resolved printings before any card data is loaded by arena-to-tts.
parseArena :: Text -> Either String [DeckEntry]
parseArena input = parseDecklist input >>= traverse requirePrinting
  where
    requirePrinting entry = case requestedPrinting entry of
      Just _ -> Right entry
      Nothing -> Left ("Decklist line " <> show (sourceLine entry) <> ": expected an exact (SET) collector-number; run deck-to-arena first")

-- | Accept a single deck, with optional "Deck" header and full-line comments.
-- Unknown lines (including sideboard/commander sections) are errors, not cards
-- silently dropped or folded into the main deck.
parseDecklist :: Text -> Either String [DeckEntry]
parseDecklist input = do
  entries <- traverse parseLine usefulLines
  if null entries then Left "The decklist contains no cards" else Right entries
  where
    usefulLines =
      [ (number, line)
      | (number, raw) <- zip [1 ..] (Text.lines (Text.dropWhile (== '\xfeff') input))
      , let line = Text.strip raw
      , not (Text.null line || "#" `Text.isPrefixOf` line || "//" `Text.isPrefixOf` line || normalizeName line == "deck")
      ]
    parseLine (number, line) =
      let failure reason = Left ("Decklist line " <> show number <> ": " <> reason)
       in case Text.words line of
            countText : nameWords
              | not (null nameWords)
              , Text.all isDigit countText
              , Just count <- readMaybe (Text.unpack countText)
              , count > 0 ->
                  case parseName nameWords of
                    Left reason -> failure reason
                    Right (name, printing) -> Right (DeckEntry number count name printing)
            _ -> failure "expected a positive quantity and card name, optionally followed by (SET) collector-number"

parseName :: [Text] -> Either String (Text, Maybe Printing)
parseName words' =
  case reverse words' of
    number : setToken : rest
      | Just setCode <- Text.stripPrefix "(" setToken >>= Text.stripSuffix ")"
      , not (Text.null setCode)
      , Text.all isAlphaNum setCode
      , not (null rest) ->
          Right (Text.unwords (reverse rest), Just (Printing (Text.toLower setCode) number))
    _
      | any (Text.isPrefixOf "(") words' -> Left "malformed printing; expected Card Name (SET) collector-number"
      | otherwise -> Right (Text.unwords words', Nothing)
