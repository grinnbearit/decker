{-# LANGUAGE BangPatterns #-}

module Scryfall.CardFile (readCards) where

import qualified Codec.Compression.Zlib.Internal as Zlib
import Control.Monad (unless)
import Control.Monad.IO.Class (MonadIO, liftIO)
import Data.Aeson (eitherDecodeStrict')
import qualified Data.ByteString.Char8 as ByteString
import Data.Conduit (ConduitT, await, awaitForever, runConduitRes, yield, (.|))
import qualified Data.Conduit.Binary as Binary
import Data.List (isSuffixOf)
import Data.Maybe (fromMaybe)
import Scryfall.Card (Card)

-- | Scan JSONL incrementally, retaining only relevant printings. Even unrelated
-- malformed lines fail: a damaged snapshot must not masquerade as missing cards.
readCards :: (Card -> Bool) -> FilePath -> IO [Card]
readCards wanted path =
  runConduitRes $
    Binary.sourceFile path .| decompress .| Binary.lines .| collect (1 :: Int) []
  where
    decompress = if ".gz" `isSuffixOf` path then ungzipChecked path else awaitForever yield
    collect !lineNumber !cards = do
      next <- await
      case next of
        Nothing -> pure (reverse cards)
        Just line
          | ByteString.all (`elem` " \t\r") line -> collect (lineNumber + 1) cards
          | otherwise -> case eitherDecodeStrict' line of
              Left message -> liftIO (ioError (userError (path <> ":" <> show lineNumber <> ": " <> message)))
              Right card -> collect (lineNumber + 1) (if wanted card then card : cards else cards)

-- conduit-extra's ungzip accepts a missing gzip trailer. Use zlib's incremental
-- interface so truncated snapshots and invalid checksums fail, even if the
-- surviving uncompressed bytes happen to form valid JSONL. Also read all members.
ungzipChecked :: MonadIO m => FilePath -> ConduitT ByteString.ByteString ByteString.ByteString m ()
ungzipChecked path = go (Zlib.decompressIO Zlib.gzipFormat Zlib.defaultDecompressParams)
  where
    failure message = liftIO (ioError (userError (path <> ": " <> message)))
    go (Zlib.DecompressInputRequired supply) =
      await >>= liftIO . supply . fromMaybe ByteString.empty >>= go
    go (Zlib.DecompressOutputAvailable chunk next) = yield chunk >> liftIO next >>= go
    go (Zlib.DecompressStreamError err) = failure (show err)
    go (Zlib.DecompressStreamEnd unused) = do
      unless (ByteString.null unused) (failure "Trailing data after gzip stream")
      awaitForever $ \chunk -> unless (ByteString.null chunk) (failure "Trailing data after gzip stream")
