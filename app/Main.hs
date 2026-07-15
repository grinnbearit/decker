{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Data.Aeson (encode)
import qualified Data.ByteString.Lazy as LazyByteString
import qualified Data.Text.Encoding as Text
import Network.HTTP.Simple
  ( getResponseBody
  , httpBS
  , parseRequest
  , setRequestHeader
  )
import Scryfall (parseSets)
import System.Exit (die)

setsUrl :: String
setsUrl = "https://scryfall.com/sets"

outputPath :: FilePath
outputPath = "sets.json"

main :: IO ()
main = do
  request <- parseRequest setsUrl
  let politeRequest =
        setRequestHeader "Accept" ["text/html"]
          . setRequestHeader "User-Agent" ["decker-learning-project/0.1 (educational scraper)"]
          $ request

  response <- httpBS politeRequest
  sets <- either die pure (parseSets (Text.decodeUtf8 (getResponseBody response)))
  LazyByteString.writeFile outputPath (encode sets)
  putStrLn ("Wrote " <> show (length sets) <> " sets to " <> outputPath)
