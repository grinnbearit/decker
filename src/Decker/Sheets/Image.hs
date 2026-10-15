module Decker.Sheets.Image (renderSheet) where

import Codec.Picture
import qualified Data.IntMap.Strict as IntMap

-- 400x560 cells keep a 10x7 texture below 4096 pixels on both axes.
-- The last cell and unused cells are opaque black; TTS uses the common back
-- for hidden cards. Bilinear sampling avoids jagged nearest-neighbour text.
renderSheet :: [Image PixelRGB8] -> Either String (Image PixelRGB8)
renderSheet images
  | null images || length images > 69 = Left "A sheet needs between 1 and 69 images"
  | any (\img -> imageWidth img < 1 || imageHeight img < 1) images = Left "Empty source image"
  | otherwise = Right (generateImage sample 4000 3920)
  where
    cells = IntMap.fromList (zip [0..] images)
    sample x y = case IntMap.lookup ((y `div` 560) * 10 + x `div` 400) cells of
      Nothing -> PixelRGB8 0 0 0
      Just img -> resizePixel img (x `mod` 400) (y `mod` 560)

resizePixel :: Image PixelRGB8 -> Int -> Int -> PixelRGB8
resizePixel img x y = PixelRGB8 (channel red) (channel green) (channel blue)
  where
    sx = max 0 (min (fromIntegral (imageWidth img - 1)) ((fromIntegral x + 0.5) * fromIntegral (imageWidth img) / 400 - 0.5)) :: Double
    sy = max 0 (min (fromIntegral (imageHeight img - 1)) ((fromIntegral y + 0.5) * fromIntegral (imageHeight img) / 560 - 0.5)) :: Double
    x0 = floor sx
    y0 = floor sy
    x1 = min (imageWidth img - 1) (x0 + 1)
    y1 = min (imageHeight img - 1) (y0 + 1)
    dx = sx - fromIntegral x0
    dy = sy - fromIntegral y0
    channel component = round $
      (1-dy) * ((1-dx) * at component x0 y0 + dx * at component x1 y0)
      + dy * ((1-dx) * at component x0 y1 + dx * at component x1 y1)
    at component px py = fromIntegral (component (pixelAt img px py))
    red (PixelRGB8 r _ _) = r
    green (PixelRGB8 _ g _) = g
    blue (PixelRGB8 _ _ b) = b
