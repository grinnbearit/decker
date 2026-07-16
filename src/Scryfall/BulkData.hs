{-# LANGUAGE OverloadedStrings #-}

module Scryfall.BulkData
  ( BulkData (..)
  ) where

import Data.Aeson (FromJSON (parseJSON), withObject, (.:))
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
  parseJSON = withObject "BulkData" $ \object ->
    BulkData
      <$> object .: "name"
      <*> object .: "updated_at"
      <*> object .: "jsonl_download_uri"
