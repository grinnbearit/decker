{-# LANGUAGE OverloadedStrings #-}

module Decker.ImageCache (cachedImage, cachedImageWith, imageCachePath) where

import Codec.Picture (Image, PixelRGB8 (..), PixelRGBA8 (..), convertRGBA8, decodeImage, pixelMap)
import Control.Concurrent (threadDelay)
import Control.Exception (catch)
import Control.Monad (unless)
import Crypto.Hash (Digest, SHA256, hashlazy)
import qualified Data.ByteString.Lazy as Bytes
import Data.Text (Text)
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Text
import Decker.Files (atomicWrite, protectInputs)
import Network.HTTP.Simple
  ( HttpException, getResponseBody, httpLBS, parseRequest, setRequestHeader )
import System.Directory (createDirectoryIfMissing, doesFileExist)
import System.FilePath ((</>))

imageCachePath :: FilePath -> Text -> FilePath
imageCachePath directory url = directory </> show digest <> ".image"
  where digest = hashlazy (Bytes.fromStrict (Text.encodeUtf8 url)) :: Digest SHA256

cachedImage :: FilePath -> [FilePath] -> Text -> IO (Image PixelRGB8)
cachedImage = cachedImageWith download

-- | Inject the downloader for offline tests. Only successfully decoded images
-- enter the cache. Protected paths prevent a cache write replacing an input.
cachedImageWith :: (Text -> IO Bytes.ByteString) -> FilePath -> [FilePath] -> Text -> IO (Image PixelRGB8)
cachedImageWith fetch directory inputs url = do
  let path = imageCachePath directory url
  protectInputs inputs path
  createDirectoryIfMissing True directory
  exists <- doesFileExist path
  bytes <- if exists then Bytes.readFile path else fetch url
  decoded <- either (ioError . userError . (("Invalid image " <> path <> " from " <> Text.unpack url <> ": ") <>)) pure
    (decodeImage (Bytes.toStrict bytes))
  unless exists (atomicWrite path bytes)
  pure (pixelMap onBlack (convertRGBA8 decoded))
  where
    onBlack (PixelRGBA8 r g b a) = PixelRGB8 (blend r a) (blend g a) (blend b a)
    blend component alpha = fromIntegral ((fromIntegral component * fromIntegral alpha + 127) `div` (255 :: Int))

download :: Text -> IO Bytes.ByteString
download url = requestImage `catch` report
  where
    requestImage = do
      threadDelay 100000
      request <- parseRequest (Text.unpack url)
      response <- httpLBS
        (setRequestHeader "User-Agent" ["decker/0.1 (set sheet generator)"]
        (setRequestHeader "Accept" ["image/*"] request))
      pure (getResponseBody response)
    report :: HttpException -> IO a
    report err = ioError (userError ("Image download failed for " <> Text.unpack url <> ": " <> show err))
