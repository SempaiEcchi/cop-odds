-- | User-story (policy) testovi: poslovne invarijante provjerene kroz COP nad
-- stvarnim templateima (data/rules-*.txt) i uzorkom kvota (data/odds.json).
-- Za razliku od Spec.hs (matematički zakoni), ovdje svaka tvrdnja je poslovni
-- zahtjev koji mora proći/pasti.
module Main (main) where

import Cop.Odds
import Cop.Market
import Test.Hspec
import Control.Monad (forM_, when)
import Data.List (isInfixOf)

ruleFiles :: [FilePath]
ruleFiles =
  [ "data/rules-inplay-standard.txt"
  , "data/rules-prematch-standard.txt"
  , "data/rules-test-new.txt"
  ]

main :: IO ()
main = hspec $ do

  -- Priča 1: kao trgovac, nikad ne ciljam poštenu knjigu — minimum je 110 %.
  describe "Story: nijedno tržište ne cilja maržu < 110 %" $
    forM_ ruleFiles $ \rf ->
      it ("svi targeti >= 110 u " ++ rf) $ do
        rules <- readRules Nothing rf
        let targets = defaultPct rules : map (fst . snd) (perMarket rules)
        forM_ targets (`shouldSatisfy` (>= 110))

  -- Priča 2: kao trgovac, na običnim (margin+ladder) tržištima želim pogoditi
  -- ciljani hold; dopuštam ±1 pp odstupanja. Correct-score je iznimka (preuska
  -- ljestvica — pokriva Priča 3).
  describe "Story: kladionica pogađa ciljani hold (±1 pp) na margin tržištima" $ do
    (book, _) <- runIO (readFixture "data/odds.json")
    rules     <- runIO (readRules Nothing "data/rules-inplay-standard.txt")
    let marg = [ r | r <- priceBook rules book
                   , pricingMode (mrSolution r) == "margin+ladder"
                   , not ("CORRECT_SCORE" `isInfixOf` mrName r) ]
    forM_ marg $ \r ->
      it ("unutar 1 pp cilja: " ++ mrName r) $
        overroundDiff (mrSolution r) `shouldSatisfy` (<= 1.0)

  -- Priča 3: kao trgovac, želim biti upozoren kad ljestvica ne drži raspon
  -- kvota (tržište točnog rezultata na fbmax50 → velika distorzija).
  describe "Story: preuska ljestvica mora biti vidljiva" $ do
    (book, _) <- runIO (readFixture "data/odds.json")
    rules     <- runIO (readRules Nothing "data/rules-inplay-standard.txt")
    let cs = [ r | r <- priceBook rules book, mrName r == "CORRECT_SCORE" ]
    it "CORRECT_SCORE na fbmax50 pokazuje distorziju > 25 %" $
      case cs of
        (r:_) -> maxDrift (mrSolution r) `shouldSatisfy` (> 25)
        []    -> pendingWith "CORRECT_SCORE nije u uzorku"

  -- Priča 4: kao trgovac, svaka ponuđena kvota mora biti stvarna (>= 1.0).
  describe "Story: nijedna ponuđena kvota nije < 1.0" $ do
    (book, _) <- runIO (readFixture "data/odds.json")
    forM_ ruleFiles $ \rf -> do
      rules <- runIO (readRules Nothing rf)
      let bad = [ mrName r | r <- priceBook rules book
                           , any (< 1.0) (oddsOut (mrSolution r)) ]
      it ("sve kvote >= 1.0 u " ++ rf) $
        bad `shouldBe` []
