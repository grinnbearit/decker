{-# LANGUAGE OverloadedStrings #-}

module Decker.Catalogue (relevantCard, lookupPrinting, resolveArena, matchesName, entryError, setCounts, imageQualityCounts) where

import Data.List (sortOn)
import qualified Data.Map.Strict as Map
import Data.Ord (Down (..))
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Decklist
import Decker.Printing
import Scryfall.Card

-- Keep exact coordinates even when the requested name is wrong, so lookup
-- can distinguish a typo from a missing printing.
relevantCard :: [DeckEntry] -> Card -> Bool
relevantCard entries = wanted
  where
    names = Set.fromList [normalizeName (requestedName entry) | entry <- entries, requestedPrinting entry == Nothing]
    printings = Set.fromList [printing | entry <- entries, Just printing <- [requestedPrinting entry]]
    wanted card = cardPrinting card `Set.member` printings || any ((`Set.member` names) . normalizeName) (cardNames card)

lookupPrinting :: [Card] -> DeckEntry -> Either String Card
lookupPrinting cards entry = case requestedPrinting entry of
  Nothing -> entryError entry "expected an exact (SET) collector-number; run deck-to-arena first"
  Just printing -> case filter (\card -> cardLanguage card == "en" && cardPrinting card == printing) cards of
    [] -> entryError entry "printing not found in the English card data"
    [card]
      | matchesName entry card -> Right card
      | otherwise -> entryError entry ("printing belongs to " <> Text.unpack (cardName card))
    _ -> entryError entry "printing is ambiguous in the card data"

-- | Exact lookup only: no set selection or artwork cycling belongs in this step.
resolveArena :: [Card] -> [DeckEntry] -> Either String [Card]
resolveArena cards entries = concat <$> traverse copies entries
  where
    copies entry = replicate (quantity entry) <$> lookupPrinting cards entry

matchesName :: DeckEntry -> Card -> Bool
matchesName entry = any ((== normalizeName (requestedName entry)) . normalizeName) . cardNames

entryError :: DeckEntry -> String -> Either String a
entryError entry message =
  Left ("Decklist line " <> show (sourceLine entry) <> " (" <> Text.unpack (requestedName entry) <> "): " <> message)

-- | Count physical copies, including repeated names and artwork variants.
-- Show the largest contributions first, breaking ties by set code.
setCounts :: [Card] -> [(Text, Int)]
setCounts = countsBy (printingSet . cardPrinting)

-- Count cards, not faces: a double-faced card still contributes one copy.
imageQualityCounts :: [Card] -> [(Text, Int)]
imageQualityCounts = countsBy cardImageStatus

countsBy :: (Card -> Text) -> [Card] -> [(Text, Int)]
countsBy key = sortOn (\(label, count) -> (Down count, label))
  . Map.toList
  . Map.fromListWith (+)
  . map (\card -> (key card, 1))
