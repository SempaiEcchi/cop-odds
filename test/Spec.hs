module Main (main) where

import Cop.Odds
import Test.Hspec
import Test.QuickCheck

-- Valid decimal odds (2..8 outcomes, each >= 1.01).
newtype OddsSet = OddsSet [Odds] deriving (Show)

instance Arbitrary OddsSet where
  arbitrary = do
    n  <- choose (2, 8)
    os <- vectorOf n (choose (1.01, 50.0))
    pure (OddsSet os)

newtype Target = Target Percent deriving (Show)

instance Arbitrary Target where
  arbitrary = Target <$> choose (100.0, 150.0)

-- margin-only cop (no ladder, no pairs)
plain :: [Odds] -> Percent -> Cop
plain os t = cop os t Nothing Nothing

main :: IO ()
main = hspec $ do
  describe "margin applied to fair odds (no strip) — unconstrained optimum" $ do
    it "achieved margin equals target, even for non-100% books" $
      property $ \(OddsSet os) (Target t) ->
        approx 1e-6 t (achievedPct (solve (plain os t)))

    it "every outcome drifts by the same factor (uniform margin)" $
      property $ \(OddsSet os) (Target t) ->
        let ds = outcomeDrift (solve (plain os t))
        in all (approx 1e-6 (head ds)) ds

    it "is monotone: higher target => higher achieved margin" $
      property $ \(OddsSet os) ->
        achievedPct (solve (plain os 125)) > achievedPct (solve (plain os 105))

  describe "real seeded ladder (fbmax50) — the constrained problem" $ do
    it "every output price is an fbmax50 rung" $ property $ \(OddsSet os) (Target t) ->
      let rungs = maybe [] steps (ladderById "fbmax50")
          s = solve (cop os t (Just "fbmax50") Nothing)
      in all (`elem` rungs) (oddsOut s)

    -- Tolerance is guaranteed only for a liquid book (meaningful total
    -- probability). A book of all-long odds has a tiny total implied prob, so
    -- any ladder snap is large in relative terms — the same coarse-ladder
    -- effect that legitimately flags deep correct-score markets infeasible.
    it "stays within a 3% margin tolerance for a feasible, liquid book" $
      property $ \(OddsSet os) (Target t) ->
        let exact = solve (plain os t)
            liquid = overround (oddsOut exact) >= 80   -- Σ(1/odds) >= 0.8
        in (all (>= 1.0) (oddsOut exact) && liquid) ==>
             overroundDiff (solve (cop os t (Just "fbmax50") Nothing)) <= 3.0

  describe "permissible pairs (fbmax20) for 2-outcome markets" $ do
    it "output is a legal pair from the table" $ property $ \(OddsSet os) (Target t) ->
      case os of
        [h, a] ->
          let tbl = maybe [] legalPairs (pairsById "fbmax20")
              s = solve (cop [h, a] t Nothing (Just "fbmax20"))
          in (oddsOut s !! 0, oddsOut s !! 1) `elem` tbl
        _ -> True

  describe "favorite-longshot margin (formula 3, alpha<1)" $ do
    it "charges longshots proportionally more vig than favourites" $ do
      let ins  = [1.25, 20.0]                 -- favourite p=.8, longshot p=.05
          outs = applyMarginAlpha 0.8 110 ins
          markup o i = impliedProb o / impliedProb i
      markup (outs !! 1) (ins !! 1) `shouldSatisfy` (> markup (outs !! 0) (ins !! 0))
    it "alpha=1 reduces to the flat margin" $ property $ \(OddsSet os) (Target t) ->
      and (zipWith (approx 1e-9) (applyMarginAlpha 1 t os) (applyMargin t os))

  describe "ladder optimizer (formula 6')" $ do
    it "is never worse than per-outcome nearest snap on margin" $
      property $ \(OddsSet os) (Target t) ->
        case ladderById "fbmax50" of
          Nothing -> True
          Just l ->
            let ideal = applyMargin t os
                dev o = abs (achievedMargin os o - t)
            in dev (snapBook l (bookSum ideal) ideal)
                 <= dev (map (snapToLadder l) ideal) + 1e-9

  describe "over-reference warning (formula 11)" $ do
    it "flags an outcome priced above the reference" $
      overReference 0.0 [2.0, 2.0] [2.1, 1.9] `shouldBe` [(0, 2.1, 2.0)]
    it "respects the tolerance slack" $
      overReference 0.1 [2.0, 2.0] [2.1, 1.9] `shouldBe` []
    it "ignores a missing reference (ref <= 1.0)" $
      overReference 0.0 [0.0, 2.0] [5.0, 1.9] `shouldBe` []

  describe "deviation metrics" $ do
    it "reports drift + margin diff together (margin+ladder mode)" $ do
      let s = solve (cop [2.0, 3.5, 4.0] 112 (Just "fbmax50") Nothing)
      pricingMode s `shouldBe` "margin+ladder"
      overroundDiff s `shouldSatisfy` (< 3.0)
      length (outcomeDrift s) `shouldBe` 3

    it "per-outcome error attribution sums to the total margin error" $
      property $ \(OddsSet os) (Target t) ->
        let s = solve (cop os t (Just "fbmax50") Nothing)
            total = sum [c | (_, _, c) <- attributeError os s]
        in approx 1e-6 (marginError s) total
