{-# LANGUAGE OverloadedStrings #-}

module WorkflowTest (runWorkflowTests) where

import Codec.Compression.GZip (compress)
import Codec.Picture (PixelRGBA8 (..), PixelRGB8 (..), encodePng, generateImage, pixelAt)
import Control.Exception (IOException, bracket, try)
import Control.Monad (forM_, unless)
import Data.Aeson (Value (..), eitherDecode, toJSON)
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KeyMap
import qualified Data.ByteString as Strict
import qualified Data.ByteString.Lazy as Bytes
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, nub, sortOn)
import qualified Data.Text as Text
import Decker.ImageCache (cachedImageWith, imageCachePath)
import Decker.Printing (Printing (..), printingOrder)
import Decker.Sheets.Index
import Scryfall.Card (cardImages)
import Scryfall.CardFile (readCards)
import System.Directory
  ( copyFile, createDirectory, createDirectoryIfMissing, doesFileExist
  , getTemporaryDirectory, makeAbsolute, removeDirectoryRecursive, removeFile
  , renameDirectory, withCurrentDirectory )
import System.Exit (ExitCode (..), die)
import System.FilePath ((</>))
import System.IO (hClose, openBinaryTempFile)
import System.Process (proc, readCreateProcessWithExitCode)

runWorkflowTests :: IO ()
runWorkflowTests = do
  equal "natural ordering preserves collector suffixes" ["1", "2", "10", "12a", "12b"]
    (map collectorNumber (sortOn printingOrder [Printing "tst" n | n <- ["12b", "2", "12a", "10", "1"]]))
  withTemporaryDirectory $ \directory -> testCache directory
  fixtures <- makeAbsolute "test/fixtures/cards.jsonl"
  sets <- makeAbsolute "test/fixtures/sets.json"
  withTemporaryDirectory $ \directory -> withCurrentDirectory directory $ testCommands fixtures sets
  putStrLn "Cache and CLI workflow tests passed"

sampleImage :: Bytes.ByteString
sampleImage = encodePng (generateImage (\_ _ -> PixelRGBA8 200 100 50 128) 1 1)

testCache :: FilePath -> IO ()
testCache directory = do
  requests <- newIORef (0 :: Int)
  let fetch _ = modifyIORef' requests (+ 1) >> pure sampleImage
      url = "https://example.test/source.png"
      cached = cachedImageWith fetch directory [] url
      path = imageCachePath directory url
  first <- cached
  second <- cached
  equal "transparent images are composited onto black" (PixelRGB8 100 50 25) (pixelAt first 0 0)
  equal "cached image matches downloaded image" (pixelAt first 0 0) (pixelAt second 0 0)
  readIORef requests >>= equal "cache hits do not download again" 1
  readBytes path >>= equal "cache preserves original downloaded bytes" sampleImage
  _ <- fails "invalid download" (cachedImageWith (const (pure "not an image")) directory [] "https://example.test/bad.png")
  doesFileExist (imageCachePath directory "https://example.test/bad.png") >>= equal "invalid downloads never enter cache" False
  _ <- fails "failed download" (cachedImageWith (const (ioError (userError "network failure"))) directory [] "https://example.test/fail.png")
  doesFileExist (imageCachePath directory "https://example.test/fail.png") >>= equal "failed downloads never enter cache" False
  _ <- fails "cache cannot replace an input" (cachedImageWith fetch directory [path] url)
  readBytes path >>= equal "protected cache input is unchanged" sampleImage
  Bytes.writeFile path "corrupt cache"
  _ <- fails "corrupt cache is reported" cached
  readIORef requests >>= equal "corrupt cache is not silently redownloaded" 1

-- Cabal places the three build-tool-depends executables on PATH. Everything
-- runs in a temporary cwd with synthetic cached images: no network is needed.
testCommands :: FilePath -> FilePath -> IO ()
testCommands fixtures sets = do
  createDirectoryIfMissing True "data"
  createDirectory "decks"
  raw <- readBytes fixtures
  Bytes.writeFile "data/cards.jsonl.gz" (compress raw)
  copyFile sets "sets.json"
  cards <- readCards (const True) fixtures
  urls <- either die pure (nub . concat <$> traverse cardImages cards)
  forM_ urls $ \url -> do
    _ <- cachedImageWith (const (pure sampleImage)) "data/images" [] url
    pure ()
  writeFile "decks/Test deck.txt" "3 Island\n2 Icatian Infantry\n"
  _ <- command True "deck-to-arena" ["decks/Test deck.txt", "--oldest", "OLD", "--newest", "RQS"]
  readFile "Test deck.arena.txt" >>= equal "Arena filename and printings"
    "2 Island (RQS) 55\n1 Island (RQS) 56\n2 Icatian Infantry (OLD) 12a\n"
  doesFileExist "decks/Test deck.arena.txt" >>= equal "Arena output stays in cwd" False
  forM_ ["RQS", "OLD"] $ \code -> do
    _ <- command True "set-to-sheets" [code]
    let lower = Text.toLower (Text.pack code)
        path = sheetIndexPath "sheets" lower
        filename = lower <> "-001.png"
    indexes <- readIndexes [path]
    let index = head indexes
    equal "simple sheet filenames" [filename] (map sheetFile (indexSheets index))
    equal "new sheets leave back URLs to fill in" [Nothing] (map sheetBackUrl (indexSheets index))
    doesFileExist ("sheets" </> Text.unpack filename) >>= equal "PNG is beside index" True
    -- Encoding keeps URLs readable and round-trips the generated index.
    equal "readable index round trip" (Right index) (eitherDecode (encodeIndex index))
    Bytes.writeFile path (encodeIndex index
      {indexSheets = [s
        {sheetUrl = Just ("https://example.test/hosted/" <> sheetFile s)
        , sheetBackUrl = Just ("https://example.test/backs/" <> lower <> ".png")}
        | s <- indexSheets index]})
  savedIndex <- readBytes "sheets/rqs.sheets.json"
  savedImage <- readBytes "sheets/rqs-001.png"
  (_, alreadyExists) <- command False "set-to-sheets" ["RQS"]
  equal "existing index gives clear error" True ("already exists" `isInfixOf` alreadyExists)
  readBytes "sheets/rqs.sheets.json" >>= equal "generation preserves published URLs" savedIndex
  readBytes "sheets/rqs-001.png" >>= equal "generation preserves existing PNG" savedImage
  writeFile "sheets/unrelated.sheets.json" "invalid unrelated index"
  writeFile "rqs.sheets.json" "wrong directory"
  copyFile "Test deck.arena.txt" "decks/Test deck.arena.txt"
  let deckInput = "decks/Test deck.arena.txt"
  (summary, _) <- command True "arena-to-tts" [deckInput]
  equal "summary counts copies by set" True ("RQS: 3" `isInfixOf` summary && "OLD: 2" `isInfixOf` summary)
  doesFileExist "decks/Test deck.json" >>= equal "TTS output stays in cwd" False
  original <- readBytes "Test deck.json"
  value <- either die pure (eitherDecode original)
  let deck = head (array (field "ObjectStates" value))
  equal "deck title keeps basename" (String "Test deck") (field "Nickname" deck)
  equal "CLI copies reuse slots across sets" (toJSON ([100,100,101,201,201] :: [Int])) (field "DeckIDs" deck)
  equal "CLI uses per-set backs" (map String ["https://example.test/backs/rqs.png", "https://example.test/backs/old.png"])
    [field "BackURL" (field key (field "CustomDeck" deck)) | key <- ["1", "2"]]
  equal "CLI contained cards carry the correct back"
    (map String (replicate 3 "https://example.test/backs/rqs.png" <> replicate 2 "https://example.test/backs/old.png"))
    [field "BackURL" (field key (field "CustomDeck" obj))
    | (key, obj) <- zip ["1", "1", "1", "2", "2"] (array (field "ContainedObjects" deck))]
  equal "card names survive the entire pipeline"
    (map String ["Island", "Island", "Island", "Icatian Infantry", "Icatian Infantry"])
    (map (field "Nickname") (array (field "ContainedObjects" deck)))
  _ <- command True "arena-to-tts" [deckInput, "--sheets", "sheets/rqs.sheets.json", "--sheets", "sheets/old.sheets.json", "--sheets-dir", "absent"]
  readBytes "Test deck.json" >>= equal "explicit indexes override directory discovery" original
  renameDirectory "sheets" "hosted sheets"
  (out, missing) <- command False "arena-to-tts" [deckInput, "--cards", "absent.jsonl"]
  equal "all missing indexes reported before card scan" True
    (all (`isInfixOf` missing) ["rqs.sheets.json", "old.sheets.json"] && not ("Scanning" `isInfixOf` out))
  readBytes "Test deck.json" >>= equal "missing indexes preserve output" original
  let args = [deckInput, "--sheets-dir", "hosted sheets"]
  _ <- command True "arena-to-tts" args
  readBytes "Test deck.json" >>= equal "directory override produces identical deck" original
  _ <- command False "arena-to-tts" (args <> ["--output", "hosted sheets/rqs.sheets.json"])
  readBytes "hosted sheets/rqs.sheets.json" >>= equal "discovered index cannot be used as output" savedIndex
  writeFile "hosted sheets/rqs.sheets.json" "broken JSON"
  (_, invalid) <- command False "arena-to-tts" args
  equal "invalid index identifies its path" True ("rqs.sheets.json" `isInfixOf` invalid)
  readBytes "Test deck.json" >>= equal "invalid indexes preserve output" original
  unpublished <- either die pure (eitherDecode savedIndex)
  Bytes.writeFile "hosted sheets/rqs.sheets.json" (encodeIndex unpublished
    {indexSheets = [s {sheetUrl = Nothing} | s <- indexSheets unpublished]})
  (_, noUrl) <- command False "arena-to-tts" args
  equal "missing upload URLs are reported" True ("public image URL" `isInfixOf` noUrl)
  readBytes "Test deck.json" >>= equal "missing upload URLs preserve output" original
  Bytes.writeFile "hosted sheets/rqs.sheets.json" (encodeIndex unpublished
    {indexSheets = [s {sheetBackUrl = Nothing} | s <- indexSheets unpublished]})
  (_, noBack) <- command False "arena-to-tts" args
  equal "missing backs identify field and sheet" True
    (all (`isInfixOf` noBack) ["back_url", "rqs-001.png"])
  readBytes "Test deck.json" >>= equal "missing backs preserve output" original
  Bytes.writeFile (imageCachePath "data/images" "https://example.test/plains-a.png") "bad cached image"
  _ <- command False "set-to-sheets" ["NEW"]
  doesFileExist "sheets/new.sheets.json" >>= equal "failed image generation does not publish an index" False

command :: Bool -> String -> [String] -> IO (String, String)
command success name args = do
  (status, out, err) <- readCreateProcessWithExitCode (proc name args) ""
  unless ((status == ExitSuccess) == success) (die (unwords (name : args) <> "\n" <> out <> err))
  pure (out, err)

withTemporaryDirectory :: (FilePath -> IO a) -> IO a
withTemporaryDirectory action = do
  directory <- getTemporaryDirectory
  bracket (do
    (path, handle) <- openBinaryTempFile directory "decker-workflow"
    hClose handle
    removeFile path
    createDirectory path
    pure path) removeDirectoryRecursive action

readBytes :: FilePath -> IO Bytes.ByteString
readBytes = fmap Bytes.fromStrict . Strict.readFile

fails :: String -> IO a -> IO ()
fails label action = do
  result <- try (action >> pure ()) :: IO (Either IOException ())
  case result of
    Left _ -> pure ()
    Right _ -> die (label <> ": unexpectedly succeeded")

equal :: (Eq a, Show a) => String -> a -> a -> IO ()
equal label expected actual = unless (expected == actual) (die (label <> "\nexpected: " <> show expected <> "\nactual: " <> show actual))

field :: Text.Text -> Value -> Value
field name (Object o) = maybe Null id (KeyMap.lookup (Key.fromText name) o)
field _ _ = Null

array :: Value -> [Value]
array (Array values) = toList values
array _ = []
