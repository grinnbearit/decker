{-# LANGUAGE OverloadedStrings #-}

module Scryfall.Card
  ( Card (..)
  , Face (..)
  , cardNames
  , cardImages
  , artworkKey
  ) where

import Control.Applicative ((<|>))
import Data.Aeson (FromJSON (parseJSON), Object, withObject, (.:), (.:?), (.!=))
import Data.Aeson.Types (Parser)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Printing (Printing (..))

data Face = Face
  { faceName :: Text
  , faceImage :: Maybe Text
  , faceIllustration :: Maybe Text
  , faceType :: Text
  , faceOracle :: Text
  }
  deriving (Eq, Show)

data Card = Card
  { cardId :: Text
  , cardName :: Text
  , cardPrinting :: Printing
  , cardLanguage :: Text
  , cardGames :: [Text]
  , cardLayout :: Text
  , cardImage :: Maybe Text
  , cardImageStatus :: Text
  , cardIllustration :: Maybe Text
  , cardType :: Text
  , cardOracle :: Text
  , cardFaces :: [Face]
  }
  deriving (Eq, Show)

instance FromJSON Face where
  parseJSON = withObject "card face" $ \o ->
    Face <$> o .: "name" <*> imageUri o <*> o .:? "illustration_id"
      <*> o .:? "type_line" .!= "" <*> o .:? "oracle_text" .!= ""

instance FromJSON Card where
  parseJSON = withObject "Scryfall card" $ \o ->
    Card <$> o .: "id" <*> o .: "name"
      <*> (Printing <$> (Text.toLower <$> o .: "set") <*> o .: "collector_number")
      <*> o .: "lang" <*> o .: "games" <*> o .: "layout"
      <*> imageUri o <*> o .:? "image_status" .!= "unknown" <*> o .:? "illustration_id"
      <*> o .:? "type_line" .!= "" <*> o .:? "oracle_text" .!= ""
      <*> o .:? "card_faces" .!= []

imageUri :: Object -> Parser (Maybe Text)
imageUri o = do
  images <- o .:? "image_uris"
  case images of
    Nothing -> pure Nothing
    Just uris -> do
      png <- uris .:? "png"
      normal <- uris .:? "normal"
      pure (nonEmpty png <|> nonEmpty normal)
  where
    nonEmpty = (>>= \url -> if Text.null (Text.strip url) then Nothing else Just url)

-- Arena sometimes uses just the front face of a multi-face card.
cardNames :: Card -> [Text]
cardNames card = cardName card : take 1 (map faceName (cardFaces card))

-- A shared image covers split/adventure cards. Separate images become TTS
-- states, preserving a common hidden back for double-faced cards.
cardImages :: Card -> Either String [Text]
cardImages card =
  case cardImage card of
    Just url -> Right [url]
    Nothing -> case cardFaces card of
      [front, back] -> traverse requireImage [front, back]
      _ -> Left ("No usable card image for " <> Text.unpack (cardName card))
  where
    requireImage face = maybe (Left ("Missing image for " <> Text.unpack (faceName face))) Right (faceImage face)

artworkKey :: Card -> [Text]
artworkKey card =
  case cardIllustration card of
    Just illustration -> [illustration]
    Nothing -> case cardFaces card of
      [] -> [fromMaybe (cardId card) (cardImage card)]
      faces -> map (\face -> fromMaybe (fromMaybe fallback (faceImage face)) (faceIllustration face)) faces
  where
    fallback = fromMaybe (cardId card) (cardImage card)
