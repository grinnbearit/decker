module Decker.Printing (Printing (..), printingOrder) where

import Data.Char (isDigit)
import Data.Text (Text)
import qualified Data.Text as Text
import Text.Read (readMaybe)

data Printing = Printing
  { printingSet :: Text
  , collectorNumber :: Text
  }
  deriving (Eq, Ord, Show)

-- | Natural collector-number order within a set, retaining suffixes such as 12a.
printingOrder :: Printing -> (Maybe Integer, Text)
printingOrder printing =
  let number = collectorNumber printing
   in (readMaybe (Text.unpack (Text.takeWhile isDigit number)), number)
