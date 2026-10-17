{-# LANGUAGE OverloadedStrings #-}

module Decker.Sheets.Plan (planSheets) where

import Control.Monad (unless)
import Data.List (nub, sortOn)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Printing (Printing (..), printingOrder)
import Decker.Sheets.Index
import Scryfall.Card

-- Keep printings distinct, including identical illustrations with different
-- borders/text. Only identical source image URLs may share a slot.
planSheets :: Text -> [Card] -> Either String (SheetIndex, [(Text, [Text])])
planSheets setCode cards = do
  unless (not (null selected)) (Left ("No English paper cards found for set " <> Text.unpack setCode))
  definitions <- traverse (\card -> (,) card <$> cardImages card) selected
  let urls = nub (concatMap snd definitions)
      pages = zipWith (\n images -> (setCode <> "-" <> Text.justifyRight 3 '0' (Text.pack (show n)) <> ".png", images))
        [1 :: Int ..] (chunksOf 69 urls)
      slots = Map.fromList [(url, Slot file slot) | (file, images) <- pages, (slot, url) <- zip [0..] images]
      index = SheetIndex [Sheet file Nothing Nothing 10 7 | (file, _) <- pages]
        [SheetCard (cardId c) (cardPrinting c) (cardName c) (map (slots Map.!) images) | (c, images) <- definitions]
  validateIndex index
  pure (index, pages)
  where
    selected = sortOn (\c -> (printingOrder (cardPrinting c), cardId c))
      [c | c <- cards, printingSet (cardPrinting c) == setCode, cardLanguage c == "en", "paper" `elem` cardGames c]
    chunksOf _ [] = []
    chunksOf n xs = take n xs : chunksOf n (drop n xs)
