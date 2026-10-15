{-# LANGUAGE OverloadedStrings #-}

module Decker.Resolve
  ( Selection (..)
  , selectSets
  , resolveDeck
  , renderArena
  ) where

import Control.Monad (foldM, unless)
import Data.List (find, nubBy, sortOn)
import qualified Data.Map.Strict as Map
import Data.Ord (Down (..))
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Decklist
import Decker.Printing
import Decker.Catalogue (entryError, lookupPrinting, matchesName)
import Scryfall (Set (..))
import Scryfall.Card

data Selection = Selection
  { oldestSet :: Maybe Text
  , newestSet :: Maybe Text
  , skippedSets :: [Text]
  }
  deriving (Eq, Show)

-- | Inclusive set release-date bounds. Same-day ties prefer the requested
-- newest set, then set code, so bulk-file ordering never changes a deck.
selectSets :: Selection -> [Set] -> Either String [Text]
selectSets selection sets = do
  oldest <- traverse lookupSet (oldestSet selection)
  newest <- traverse lookupSet (newestSet selection)
  _ <- traverse lookupSet (skippedSets selection)
  case (oldest, newest) of
    (Just first, Just last') -> unless (releasedAt first <= releasedAt last') (Left "Oldest set is newer than newest set")
    _ -> pure ()
  pure
    [ code set
    | set <- sortOn (\s -> (Down (releasedAt s), Just (code s) /= (Text.toLower <$> newestSet selection), code s)) sets
    , maybe True ((<= releasedAt set) . releasedAt) oldest
    , maybe True ((>= releasedAt set) . releasedAt) newest
    , code set `notElem` map Text.toLower (skippedSets selection)
    ]
  where
    lookupSet wanted = maybe (Left ("Unknown set code: " <> Text.unpack wanted)) Right (find ((== Text.toLower wanted) . code) sets)

-- | Resolve to one card per copy. An explicit printing bypasses range filters.
-- Name-only rows cycle through unique artwork in the newest eligible set.
resolveDeck :: [Text] -> [Card] -> [DeckEntry] -> Either String [Card]
resolveDeck eligibleSets cards entries = do
  (_, chunks) <- foldM resolveEntry (Map.empty, []) entries
  pure (concat (reverse chunks))
  where
    english = filter ((== "en") . cardLanguage) cards
    resolveEntry (offsets, chunks) entry = do
      chosen <- case requestedPrinting entry of
        Just _ -> (: []) <$> lookupPrinting cards entry
        Nothing ->
          let candidates = filter (\card -> matchesName entry card && "paper" `elem` cardGames card) english
              fromSet setCode = filter ((== setCode) . printingSet . cardPrinting) candidates
           in case find (not . null) (map fromSet eligibleSets) of
                Nothing -> entryError entry "no English paper printing in the eligible sets"
                Just latest -> Right (nubBy (\a b -> artworkKey a == artworkKey b) (sortOn (\c -> (printingOrder (cardPrinting c), cardId c)) latest))
      case chosen of
        [] -> entryError entry "no artwork available"
        first : _ ->
          let key = normalizeName (cardName first)
              offset = if requestedPrinting entry == Nothing then Map.findWithDefault 0 key offsets else 0
              copies = take (quantity entry) (drop offset (cycle chosen))
              nextOffset = (offset + quantity entry `mod` length chosen) `mod` length chosen
              nextOffsets = if requestedPrinting entry == Nothing then Map.insert key nextOffset offsets else offsets
           in Right (nextOffsets, copies : chunks)

-- | Aggregate copies while preserving first appearance. This is the resolved
-- list to keep and edit when exact printings should stay stable across updates.
renderArena :: [Card] -> Text
renderArena cards = Text.unlines
  [ Text.pack (show (Map.findWithDefault 0 (cardPrinting card) counts)) <> " " <> cardName card
      <> " (" <> Text.toUpper (printingSet (cardPrinting card)) <> ") " <> collectorNumber (cardPrinting card)
  | card <- nubBy (\a b -> cardPrinting a == cardPrinting b) cards
  ]
  where
    counts = Map.fromListWith (+) [(cardPrinting card, 1 :: Int) | card <- cards]
