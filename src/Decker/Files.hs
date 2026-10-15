module Decker.Files (protectInputs, atomicWrite) where

import Control.Exception (bracketOnError)
import Control.Monad (when)
import qualified Data.ByteString.Lazy as LazyByteString
import System.Directory (canonicalizePath, removeFile, renameFile)
import System.FilePath (takeDirectory, takeFileName)
import System.IO (hClose, openBinaryTempFile)

protectInputs :: [FilePath] -> FilePath -> IO ()
protectInputs inputs output = do
  inputFiles <- traverse canonicalizePath inputs
  outputFile <- canonicalizePath output
  when (outputFile `elem` inputFiles) (ioError (userError "Output path must be distinct from input files"))

atomicWrite :: FilePath -> LazyByteString.ByteString -> IO ()
atomicWrite path bytes =
  bracketOnError
    (openBinaryTempFile (takeDirectory path) (takeFileName path <> ".part"))
    (\(temporary, handle) -> hClose handle >> removeFile temporary)
    (\(temporary, handle) -> do
      LazyByteString.hPut handle bytes
      hClose handle
      renameFile temporary path)
