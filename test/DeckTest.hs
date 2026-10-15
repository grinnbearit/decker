{-# LANGUAGE OverloadedStrings #-}

module DeckTest (runDeckTests) where

import Codec.Compression.GZip (compress)
import Control.Exception (IOException, bracket, try)
import Control.Monad (unless)
import Data.Aeson (Value (..), eitherDecode, eitherDecodeFileStrict', encode)
import qualified Data.Aeson.KeyMap as KeyMap
import qualified Data.ByteString.Lazy as LazyByteString
import Data.List (isInfixOf)
import Decker.Decklist
import Decker.Printing
import Decker.Catalogue (relevantCard, resolveArena, setCounts, imageQualityCounts)
import Decker.Resolve
import Scryfall (Set (..))
import Scryfall.Card
import Scryfall.CardFile (readCards)
import System.Directory (getTemporaryDirectory, removeFile)
import System.Exit (die)
import System.IO (hClose, openBinaryTempFile)

runDeckTests :: IO ()
runDeckTests = do
  cards <- readCards (const True) "test/fixtures/cards.jsonl"
  sets <- eitherDecodeFileStrict' "test/fixtures/sets.json" >>= right
  entries <- right (parseArena "\xfeff\r\nDeck\r\n# comment\r\n2 Island (RQS) 55\r\n2 Island (rqs) 56\r\n")
  equal "Arena parsing and line numbers"
    [DeckEntry 4 2 "Island" (Just (Printing "rqs" "55")), DeckEntry 5 2 "Island" (Just (Printing "rqs" "56"))] entries
  mapM_ (\input -> left "reject invalid decklist" (parseDecklist input))
    ["", "Deck\n# only comment", "0 Plains", "-1 Plains", "2", "Plains", "2 Plains (NEW)", "2 Plains (NEW) 2 extra", "2 Plains\nSideboard\n1 Island"]
  equal "Arena input requires exact printing on every row"
    (Left "Decklist line 2: expected an exact (SET) collector-number; run deck-to-arena first")
    (parseArena "2 Island (RQS) 55\n1 Plains")
  exact <- right (resolveArena cards entries)
  equal "explicit quantities/art remain exact without set metadata" ["55", "55", "56", "56"] (map (collectorNumber . cardPrinting) exact)
  equal "Arena rendering" "2 Island (RQS) 55\n2 Island (RQS) 56\n" (renderArena exact)
  eligible <- right (selectSets (Selection (Just "OLD") (Just "SKP") ["SKP"]) sets)
  equal "inclusive dates and skipped endpoint" ["new", "rqs", "old"] eligible
  equal "same-set bounds" (Right ["new"]) (selectSets (Selection (Just "new") (Just "new") []) sets)
  left "unknown bound" (selectSets (Selection (Just "typo") Nothing []) sets)
  left "unknown exclusion" (selectSets (Selection Nothing Nothing ["typo"]) sets)
  left "reversed bounds" (selectSets (Selection (Just "new") (Just "old") []) sets)
  let sameDay = Set "Tie" "tie" (releasedAt (sets !! 1))
  equal "newest code wins release-date ties" (Right ["tie", "new"])
    (selectSets (Selection (Just "new") (Just "tie") []) (sameDay : sets))
  plainEntries <- right (parseDecklist "3 plains\n2 Plains\n3 Icatian Infantry")
  resolved <- right (resolveDeck eligible cards plainEntries)
  equal "unique-art cycling continues across lines; falls back to older set"
    ["plains-new-2", "plains-new-10", "plains-new-2", "plains-new-10", "plains-new-2", "infantry", "infantry", "infantry"] (map cardId resolved)
  equal "set summary counts copies across repeated rows and artwork variants"
    [("new", 5), ("old", 3)] (setCounts resolved)
  equal "set summary includes exact printings and orders tied counts by code"
    [("new", 4), ("rqs", 4)] (setCounts (take 4 resolved <> exact))
  equal "image quality counts include every copy across artwork variants"
    [("highres_scan", 3), ("unknown", 3), ("lowres", 2)] (imageQualityCounts resolved)
  equal "older snapshots retain unknown image quality" "unknown" (cardImageStatus (last resolved))
  rawCards <- LazyByteString.readFile "test/fixtures/cards.jsonl"
  rawCard <- right (eitherDecode (head (LazyByteString.split 10 rawCards)))
  let withStatus status = case rawCard of
        Object fields -> encode (Object (KeyMap.insert "image_status" status fields))
        _ -> error "Expected an object fixture"
  mapM_ (\status -> do
    decoded <- right (eitherDecode (withStatus (String status)))
    equal "decodes image status without discarding new values" status (cardImageStatus decoded))
    ["highres_scan", "lowres", "placeholder", "missing", "future_status"]
  nullStatus <- right (eitherDecode (withStatus Null))
  equal "null image status is unknown" "unknown" (cardImageStatus nullStatus)
  let qualityCards = concat [replicate count ((head cards) {cardImageStatus = status})
        | (status, count) <- [("highres_scan", 4), ("lowres", 3), ("placeholder", 2), ("missing", 1), ("unknown", 1)]]
  equal "all image-quality buckets count copies"
    [("highres_scan", 4), ("lowres", 3), ("placeholder", 2), ("missing", 1), ("unknown", 1)]
    (imageQualityCounts qualityCards)
  reordered <- right (resolveDeck eligible (reverse cards) plainEntries)
  equal "bulk order does not affect selection" resolved reordered
  roundTrip <- right (parseArena (renderArena resolved) >>= resolveArena cards)
  equal "resolved Arena round-trip preserves quantities and printings" (renderArena resolved) (renderArena roundTrip)
  let extra = (head cards) {cardId = "digital", cardPrinting = Printing "skp" "2", cardGames = ["arena"]}
      foreignCard = extra {cardId = "foreign", cardLanguage = "fr", cardGames = ["paper"]}
  paper <- right (resolveDeck ["skp", "old"] (extra : foreignCard : filter ((/= "skp") . printingSet . cardPrinting) cards) =<< parseDecklist "1 Plains")
  equal "name resolution requires English paper prints" ["plains-old"] (map cardId paper)
  mapM_ (\input -> left "resolution error" (parseDecklist input >>= resolveDeck eligible cards))
    ["1 Missing Card", "1 Island (RQS) 999", "1 Plains (RQS) 55"]
  left "no eligible printing" (parseDecklist "1 Plains" >>= resolveDeck [] cards)
  left "exact lookup cannot choose a printing" (resolveArena cards plainEntries)
  mapM_ (\input -> left "Arena lookup error" (parseArena input >>= resolveArena cards))
    ["1 Island (RQS) 999", "1 Plains (RQS) 55"]
  subset <- readCards (relevantCard entries) "test/fixtures/cards.jsonl"
  equal "stream retains only requested coordinates" ["island-55", "island-56"] (map cardId subset)
  let noImage = (head cards) {cardImage = Nothing}
  arenaWithoutImage <- right (parseDecklist "1 Plains" >>= resolveDeck ["old"] [noImage])
  equal "Arena generation does not require a TTS image" "1 Plains (OLD) 1\n" (renderArena arenaWithoutImage)
  left "reject missing source image for sheet generation" (cardImages noImage)
  let double = head (filter ((== "double") . cardId) cards)
  equal "double-faced quality counts cards rather than faces" [("unknown", 2)] (imageQualityCounts [double, double])
  frontOnly <- right (parseArena "1 Day (NEW) 20" >>= resolveArena cards)
  equal "front-face alias resolves full card" [double] frontOnly
  -- Exercise decompression and malformed JSON through the real streaming reader.
  raw <- LazyByteString.readFile "test/fixtures/cards.jsonl"
  withTemporaryGzip (compress raw) $ \path -> do
    streamed <- readCards (const True) path
    equal "gzip stream matches plain JSONL" cards streamed
  withTemporaryGzip (compress raw <> compress raw) $ \path -> do
    streamed <- readCards (const True) path
    equal "reads concatenated gzip members" (cards <> cards) streamed
  let compressed = compress raw
  mapM_ (\bytes -> withTemporaryGzip bytes $ \path -> do
    result <- try (readCards (const True) path) :: IO (Either IOException [Card])
    case result of
      Left _ -> pure ()
      Right _ -> die "Damaged gzip snapshot unexpectedly succeeded")
    [ LazyByteString.take (LazyByteString.length compressed - 8) compressed
    , compressed <> "junk"
    , LazyByteString.take (LazyByteString.length compressed - 8) compressed <> "12345678"
    ]
  withTemporaryGzip (compress "{}\n") $ \path -> do
    result <- try (readCards (const True) path) :: IO (Either IOException [Card])
    case result of
      Left err -> equal "bad snapshot includes line number" True (":1:" `isInfixOf` show err)
      Right _ -> die "Malformed snapshot unexpectedly succeeded"
  putStrLn "Deck conversion tests passed"

withTemporaryGzip :: LazyByteString.ByteString -> (FilePath -> IO a) -> IO a
withTemporaryGzip bytes action = do
  directory <- getTemporaryDirectory
  bracket (openBinaryTempFile directory "decker-test.jsonl.gz")
    (\(path, handle) -> hClose handle >> removeFile path)
    (\(path, handle) -> LazyByteString.hPut handle bytes >> hClose handle >> action path)

right :: Either String a -> IO a
right = either die pure

left :: String -> Either String a -> IO ()
left _ (Left _) = pure ()
left label (Right _) = die (label <> ": unexpectedly succeeded")

equal :: (Eq a, Show a) => String -> a -> a -> IO ()
equal label expected actual = unless (expected == actual) (die (label <> "\nexpected: " <> show expected <> "\nactual: " <> show actual))
