{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Data.Conduit.Binary (sinkHandle)
import qualified Data.Text as Text
import Data.Time (defaultTimeLocale, formatTime)
import Network.HTTP.Simple
  ( Request
  , getResponseBody
  , httpJSON
  , httpSink
  , parseRequest
  , setRequestHeader
  )
import Scryfall.BulkData (BulkData (..))
import System.Directory (createDirectoryIfMissing, renameFile)
import System.IO (IOMode (WriteMode), withBinaryFile)

metadataUrl :: String
metadataUrl = "https://api.scryfall.com/bulk-data/default-cards"

outputPath :: FilePath
outputPath = "data/cards.jsonl.gz"

temporaryPath :: FilePath
temporaryPath = outputPath <> ".part"

main :: IO ()
main = do
  metadataRequest <- politeRequest metadataUrl
  metadataResponse <- httpJSON metadataRequest
  let bulkData = getResponseBody metadataResponse :: BulkData

  putStrLn
    ( "Downloading "
        <> Text.unpack (bulkName bulkData)
        <> " (updated "
        <> formatTime defaultTimeLocale "%F %T %Z" (updatedAt bulkData)
        <> ")"
    )

  createDirectoryIfMissing True "data"
  downloadRequest <- politeRequest (jsonlDownloadUri bulkData)
  withBinaryFile temporaryPath WriteMode $ \handle ->
    httpSink downloadRequest $ \_response -> sinkHandle handle
  renameFile temporaryPath outputPath
  putStrLn ("Wrote cards to " <> outputPath)

politeRequest :: String -> IO Request
politeRequest url = do
  request <- parseRequest url
  pure
    ( setRequestHeader "Accept" ["application/json;q=0.9,*/*;q=0.8"]
        . setRequestHeader "User-Agent" ["decker-learning-project/0.1 (educational scraper)"]
        $ request
    )
