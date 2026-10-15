{-# LANGUAGE OverloadedStrings #-}

module SheetTest (runSheetTests) where

import Codec.Picture (PixelRGB8 (..), generateImage, imageHeight, imageWidth, pixelAt)
import Control.Monad (unless)
import Data.Aeson (Value (..), eitherDecode, encode, toJSON)
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KeyMap
import Data.Foldable (toList)
import Data.List (isInfixOf)
import Data.Text (Text)
import qualified Data.Text as Text
import Decker.Printing (Printing (..))
import Decker.Sheets.Image (renderSheet)
import Decker.Sheets.Index
import Decker.Sheets.Plan
import Decker.TTS (buildTTS, defaultBackUrl)
import Scryfall.Card
import Scryfall.CardFile (readCards)
import System.Exit (die)

runSheetTests :: IO ()
runSheetTests = do
  fixtures <- readCards (const True) "test/fixtures/cards.jsonl"
  let card n = (head fixtures)
        { cardId = "card-" <> number n, cardPrinting = Printing "tst" (number n)
        , cardImage = Just ("https://example.test/" <> number n <> ".png") }
      number = Text.pack . show :: Int -> Text
      cards = map card [1..187]
  (index, pages) <- right (planSheets "tst" cards)
  equal "187 images fit three sheets, reserving each last cell" [69, 69, 49] (map (length . snd) pages)
  equal "sheet filenames use set code and sequence" ["tst-001.png", "tst-002.png", "tst-003.png"] (map sheetFile (indexSheets index))
  equal "stable natural collector ordering" (map number [1..187]) (map (collectorNumber . indexedPrinting) (indexCards index))
  reordered <- right (planSheets "tst" (reverse cards))
  equal "snapshot order does not change sheet slots" (index, pages) reordered
  equal "first page last usable slot" [Slot "tst-001.png" 68] (indexedFaces (indexCards index !! 68))
  equal "second page starts at zero" [Slot "tst-002.png" 0] (indexedFaces (indexCards index !! 69))
  equal "index JSON round trip" (Right index) (eitherDecode (encode index))
  left "reject unknown index version" (eitherDecode "{\"version\":2,\"sheets\":[],\"cards\":[]}" :: Either String SheetIndex)
  left "unknown set fails" (planSheets "missing" cards)
  left "duplicate printing fails" (planSheets "tst" (head cards : cards))
  (filtered, _) <- right (planSheets "tst"
    [card 1, (card 2) {cardLanguage = "fr"}, (card 3) {cardGames = ["arena"]}])
  equal "only English paper printings" 1 (length (indexCards filtered))
  (shared, sharedPages) <- right (planSheets "tst" [card 1, (card 2) {cardImage = cardImage (card 1)}, card 3])
  equal "only identical source URLs deduplicate; shared illustration does not" [2] (map (length . snd) sharedPages)
  equal "identical URLs share a slot" (indexedFaces (head (indexCards shared))) (indexedFaces (indexCards shared !! 1))
  let published = publish index
      build indexes = buildTTS indexes "Sheet deck" defaultBackUrl
      deckCards = [card 1, card 1, card 69, card 70, card 187]
  equal "sheet indexes are required" (Left "At least one sheet index is required") (build [] [card 1])
  equal "empty deck fails" (Left "Cannot generate an empty TTS deck") (build [published] [])
  tts <- right (build [published] deckCards)
  let deck = top tts
      objects = array (field "ContainedObjects" deck)
      sheets = field "CustomDeck" deck
  equal "copies and page boundaries use sheet slots" (toJSON ([100,100,168,200,348] :: [Int])) (field "DeckIDs" deck)
  equal "contained IDs agree" (field "DeckIDs" deck) (toJSON (map (field "CardID") objects))
  equal "ten columns" (toJSON (10 :: Int)) (field "NumWidth" (field "1" sheets))
  equal "seven rows" (toJSON (7 :: Int)) (field "NumHeight" (field "1" sheets))
  equal "sheet cards use the common hidden back" (Bool True) (field "BackIsHidden" (field "1" sheets))
  equal "names retained" (String (cardName (card 1))) (field "Nickname" (head objects))
  equal "deck title retained" (String "Sheet deck") (field "Nickname" deck)
  equal "rules retained" True (Text.unpack (cardOracle (card 1)) `isInfixOf` show (field "Description" (head objects)))
  left "unpublished sheet fails with no Scryfall fallback" (build [index] [card 1])
  withoutSource <- right (build [published] [(card 1) {cardImage = Nothing}])
  equal "hosted sheets do not need Scryfall image URLs"
    (String "https://example.test/tst-001.png")
    (field "FaceURL" (field "1" (field "CustomDeck" (top withoutSource))))
  left "missing printing fails" (build [published] [card 188])
  left "overlapping indexes fail" (build [published, published] [card 1])
  let unusedUnpublished = published {indexSheets = head (indexSheets published) : [s {sheetUrl = Nothing} | s <- tail (indexSheets published)]}
  _ <- right (build [unusedUnpublished] [card 1])
  left "used unpublished page fails" (build [unusedUnpublished] [card 70])
  let badSlot slot = index {indexCards = [(head (indexCards index)) {indexedFaces = [slot]}]}
  mapM_ (left "bad or reserved slot fails" . validateIndex . badSlot)
    [Slot "tst-001.png" (-1), Slot "tst-001.png" 69, Slot "missing.png" 0]
  left "invalid dimensions fail" (validateIndex index {indexSheets = [(head (indexSheets index)) {sheetColumns = 11}]})
  left "duplicate filenames fail" (validateIndex index {indexSheets = head (indexSheets index) : indexSheets index})
  left "wrong printing identity fails" (build [published {indexCards = [(head (indexCards published)) {indexedPrinting = Printing "tst" "999"}]}] [card 1])
  let otherCard = (card 1) {cardId = "other", cardPrinting = Printing "other" "1"}
  (other, _) <- right (planSheets "other" [otherCard])
  mixed <- right (build [published, publish other] [card 1, otherCard, card 70])
  equal "multiple sets allocate distinct sheet IDs" (toJSON ([100,200,300] :: [Int])) (field "DeckIDs" (top mixed))
  -- Put a DFC across the page boundary, with both faces still sharing a
  -- hidden card back and retaining their independent metadata.
  let double = (head (filter ((== "double") . cardId) fixtures)) {cardPrinting = Printing "tst" "69"}
      split = (head (filter ((== "split") . cardId) fixtures)) {cardPrinting = Printing "tst" "70"}
  (facesIndex, facesPages) <- right (planSheets "tst" (take 68 cards <> [double, split]))
  equal "DFC takes two slots, split takes one" [69,2] (map (length . snd) facesPages)
  faceTTS <- right (build [publish facesIndex] [double, double, split])
  let front = head (array (field "ContainedObjects" (top faceTTS)))
      back = field "2" (field "States" front)
  equal "DFC front at end of first sheet" (toJSON (168 :: Int)) (field "CardID" front)
  equal "DFC reverse on next sheet" (toJSON (200 :: Int)) (field "CardID" back)
  equal "DFC back name" (String "Night") (field "Nickname" back)
  equal "DFC hidden back" (String defaultBackUrl) (field "BackURL" (field "2" (field "CustomDeck" back)))
  customBack <- right (buildTTS [publish facesIndex] "Double" "https://example.test/custom-back.png" [double])
  equal "custom hidden back applies to alternate states" (String "https://example.test/custom-back.png")
    (field "BackURL" (field "2" (field "CustomDeck" (field "2" (field "States" (top customBack))))))
  equal "split follows DFC back" (toJSON ([168,168,201] :: [Int])) (field "DeckIDs" (top faceTTS))
  single <- right (build [publish facesIndex] [split])
  equal "one card is a CardCustom" (String "CardCustom") (field "Name" (top single))
  equal "split keeps both rules texts" True ("Ice rules" `isInfixOf` show (field "Description" (top single)))
  equal "split has no alternate state" Null (field "States" (top single))
  let wrongFaces = facesIndex {indexCards = [c {indexedFaces = take 1 (indexedFaces c)} | c <- indexCards facesIndex]}
  left "DFC face mismatch fails" (build [publish wrongFaces] [double])
  -- Verify rendered pixels as well as coordinates in the JSON: rows are
  -- left-to-right, top-to-bottom, with no duplicated filler cards.
  let red = PixelRGB8 255 0 0
      blue = PixelRGB8 0 0 255
      black = PixelRGB8 0 0 0
      solid color = generateImage (\_ _ -> color) 2 3
      gradient = generateImage (\x _ -> if x == 0 then black else PixelRGB8 255 255 255) 2 1
  image <- right (renderSheet (replicate 10 (solid red) <> [solid blue, gradient]))
  equal "sheet pixel size" (4000,3920) (imageWidth image, imageHeight image)
  equal "first cell" red (pixelAt image 200 280)
  equal "end of first row" red (pixelAt image 3999 559)
  equal "next row starts with next card" blue (pixelAt image 0 560)
  equal "bilinear sampling blends image pixels" (PixelRGB8 127 127 127) (pixelAt image 599 560)
  equal "sampling clamps image edges" (PixelRGB8 255 255 255) (pixelAt image 799 560)
  equal "unused slots are blank" black (pixelAt image 800 560)
  equal "hidden slot is blank" black (pixelAt image 3999 3919)
  left "empty sheet fails" (renderSheet [])
  left "overfull sheet fails" (renderSheet (replicate 70 (solid red)))
  putStrLn "Sheet generation tests passed"

publish :: SheetIndex -> SheetIndex
publish index = index {indexSheets = [s {sheetUrl = Just ("https://example.test/" <> sheetFile s)} | s <- indexSheets index]}

right :: Either String a -> IO a
right = either die pure
left :: String -> Either String a -> IO ()
left _ (Left _) = pure ()
left label (Right _) = die (label <> ": unexpectedly succeeded")
equal :: (Eq a, Show a) => String -> a -> a -> IO ()
equal label expected actual = unless (expected == actual) (die (label <> "\nexpected: " <> show expected <> "\nactual: " <> show actual))
field :: Text -> Value -> Value
field key (Object o) = maybe Null id (KeyMap.lookup (Key.fromText key) o)
field _ _ = Null
array :: Value -> [Value]
array (Array values) = toList values
array _ = []
top :: Value -> Value
top = head . array . field "ObjectStates"
