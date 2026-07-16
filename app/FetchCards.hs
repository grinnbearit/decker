{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Data.Aeson (eitherDecodeFileStrict', encodeFile)
import Data.Conduit.Binary (sinkHandle)
import qualified Data.Text as Text
import Data.Time (UTCTime, defaultTimeLocale, formatTime)
import Network.HTTP.Simple
  ( Request
  , getResponseBody
  , httpJSON
  , httpSink
  , parseRequest
  , setRequestHeader
  )
import Scryfall.BulkData (BulkData (..))
import System.Directory (createDirectoryIfMissing, doesFileExist, renameFile)
import System.IO (IOMode (WriteMode), withBinaryFile)

metadataUrl :: String
metadataUrl = "https://api.scryfall.com/bulk-data/default-cards"

outputPath :: FilePath
outputPath = "data/cards.jsonl.gz"

temporaryPath :: FilePath
temporaryPath = outputPath <> ".part"

manifestPath :: FilePath
manifestPath = "data/cards-metadata.json"

manifestTemporaryPath :: FilePath
manifestTemporaryPath = manifestPath <> ".part"

main :: IO ()
main = do
  metadataRequest <- politeRequest metadataUrl
  metadataResponse <- httpJSON metadataRequest
  let bulkData = getResponseBody metadataResponse :: BulkData

  current <- cardsAreCurrent bulkData
  if current
    then
      putStrLn
        ( "Card data is already current ("
            <> formatTimestamp (updatedAt bulkData)
            <> ")"
        )
    else downloadCards bulkData

cardsAreCurrent :: BulkData -> IO Bool
cardsAreCurrent current = do
  cardsExist <- doesFileExist outputPath
  savedMetadata <- readManifest
  pure (cardsExist && savedMetadata == Just current)

readManifest :: IO (Maybe BulkData)
readManifest = do
  manifestExists <- doesFileExist manifestPath
  if not manifestExists
    then pure Nothing
    else do
      result <- eitherDecodeFileStrict' manifestPath
      case result of
        Left message -> do
          putStrLn ("Ignoring invalid card metadata: " <> message)
          pure Nothing
        Right metadata -> pure (Just metadata)

downloadCards :: BulkData -> IO ()
downloadCards bulkData = do
  putStrLn
    ( "Downloading "
        <> Text.unpack (bulkName bulkData)
        <> " (updated "
        <> formatTimestamp (updatedAt bulkData)
        <> ")"
    )

  createDirectoryIfMissing True "data"
  downloadRequest <- politeRequest (jsonlDownloadUri bulkData)
  withBinaryFile temporaryPath WriteMode $ \handle ->
    httpSink downloadRequest $ \_response -> sinkHandle handle
  renameFile temporaryPath outputPath
  encodeFile manifestTemporaryPath bulkData
  renameFile manifestTemporaryPath manifestPath
  putStrLn ("Wrote cards to " <> outputPath)

formatTimestamp :: UTCTime -> String
formatTimestamp = formatTime defaultTimeLocale "%F %T %Z"

politeRequest :: String -> IO Request
politeRequest url = do
  request <- parseRequest url
  pure
    ( setRequestHeader "Accept" ["application/json;q=0.9,*/*;q=0.8"]
        . setRequestHeader "User-Agent" ["decker-learning-project/0.1 (educational scraper)"]
        $ request
    )
