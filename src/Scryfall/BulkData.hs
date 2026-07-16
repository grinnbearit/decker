{-# LANGUAGE OverloadedStrings #-}

module Scryfall.BulkData
  ( BulkData (..)
  ) where

import Data.Aeson
  ( FromJSON (parseJSON)
  , ToJSON (toJSON)
  , object
  , withObject
  , (.:)
  , (.=)
  )
import Data.Text (Text)
import Data.Time (UTCTime)

-- | The part of Scryfall's bulk-data metadata needed by the downloader.
data BulkData = BulkData
  { bulkName :: Text
  , updatedAt :: UTCTime
  , jsonlDownloadUri :: String
  }
  deriving (Eq, Show)

instance FromJSON BulkData where
  parseJSON = withObject "BulkData" $ \jsonObject ->
    BulkData
      <$> jsonObject .: "name"
      <*> jsonObject .: "updated_at"
      <*> jsonObject .: "jsonl_download_uri"

instance ToJSON BulkData where
  toJSON bulkData =
    object
      [ "name" .= bulkName bulkData
      , "updated_at" .= updatedAt bulkData
      , "jsonl_download_uri" .= jsonlDownloadUri bulkData
      ]
