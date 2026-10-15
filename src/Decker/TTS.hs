{-# LANGUAGE OverloadedStrings #-}

module Decker.TTS (buildTTS, defaultBackUrl) where

import Data.Aeson (Value, object, (.=))
import qualified Data.Aeson.Key as Key
import Data.List (mapAccumL, nubBy)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Sheets.Index (ImageRef (..), SheetIndex, sheetImages)
import Scryfall.Card

-- Same card back as the Clojure generator; callers can supply their own URL.
defaultBackUrl :: Text
defaultBackUrl = "http://cloud-3.steamusercontent.com/ugc/998016607072060763/7AFEF2CE9E7A7DB735C93CF33CC4C378CBF4B20D/"

-- | CardID = sheet ID * 100 + zero-based slot. IDs are allocated across all
-- referenced sheets, so mixing sets cannot collide. Copies reuse their slot.
buildTTS :: [SheetIndex] -> Text -> Text -> [Card] -> Either String Value
buildTTS indexes title backUrl cards
  | null cards = Left "Cannot generate an empty TTS deck"
  | null indexes = Left "At least one sheet index is required"
  | otherwise = do
      images <- sheetImages indexes uniqueCards
      let definitions = [(card, images Map.! cardId card) | card <- uniqueCards]
          (_, indexed) = mapAccumL allocate Map.empty definitions
          objectsById = Map.fromList [(cardId card, cardObject card refs) | (card, refs) <- indexed]
          idsById = Map.fromList [(cardId card, ttsId first) | (card, first : _) <- indexed]
          contained = map (objectsById Map.! ) (map cardId cards)
          deckIds = map ((idsById Map.! ) . cardId) cards
          customDeck = object [sheetField ref | ref <- nubBy (\a b -> fst a == fst b) (concatMap snd indexed)]
          deck = object
            [ "Name" .= ("DeckCustom" :: Text)
            , "Nickname" .= title
            , "Description" .= ("" :: Text)
            , "Transform" .= transform
            , "DeckIDs" .= deckIds
            , "CustomDeck" .= customDeck
            , "ContainedObjects" .= contained
            ]
      pure (object ["ObjectStates" .= case contained of [single] -> [single]; _ -> [deck]])
  where
    uniqueCards = nubBy (\a b -> cardId a == cardId b) cards
    allocate sheets (card, images) =
      let (next, refs) = mapAccumL allocateImage sheets images in (next, (card, refs))
    allocateImage sheets ref =
      let key = (imageUrl ref, imageColumns ref, imageRows ref)
          index = Map.findWithDefault (Map.size sheets + 1) key sheets
       in (Map.insert key index sheets, (index, ref))
    ttsId (index, ref) = index * 100 + imageSlot ref
    sheet ref = object
      [ "FaceURL" .= imageUrl ref, "BackURL" .= backUrl
      , "NumWidth" .= imageColumns ref, "NumHeight" .= imageRows ref
      , "BackIsHidden" .= True, "UniqueBack" .= False, "Type" .= (0 :: Int)
      ]
    sheetField (index, ref) = Key.fromString (show index) .= sheet ref
    cardObject card refs =
      let faceObject (ref, nickname, description) extraFields = object $
            [ "Name" .= ("CardCustom" :: Text), "Nickname" .= nickname
            , "Description" .= description, "Transform" .= transform
            , "CardID" .= ttsId ref
            , "CustomDeck" .= object [sheetField ref]
            ] <> extraFields
          faces = case (refs, cardFaces card) of
            ([_], _) -> [(cardName card, descriptionFor card)]
            (_, faceData) -> [(faceName face, describe (faceType face) (faceOracle face)) | face <- faceData]
          states = zipWith (\ref (nickname, description) -> (ref, nickname, description)) refs faces
       in case states of
            front : back : _ -> faceObject front ["States" .= object ["2" .= faceObject back []]]
            [front] -> faceObject front []
            _ -> object [] -- sheetImages has already validated the face counts.

descriptionFor :: Card -> Text
descriptionFor card = case cardFaces card of
  [] -> describe (cardType card) (cardOracle card)
  faces -> Text.intercalate "\n\n--------------------------\n\n" [describe (faceType face) (faceOracle face) | face <- faces]

describe :: Text -> Text -> Text
describe typeLine oracle = "[b]" <> typeLine <> "[/b]\n\n" <> oracle

transform :: Value
transform = object
  [ "posX" .= (0 :: Int), "posY" .= (1 :: Int), "posZ" .= (0 :: Int)
  , "rotX" .= (0 :: Int), "rotY" .= (180 :: Int), "rotZ" .= (180 :: Int)
  , "scaleX" .= (1 :: Int), "scaleY" .= (1 :: Int), "scaleZ" .= (1 :: Int)
  ]
