-- | The bets-pass odds-personalization pricing step, written as a
-- Constraint-Optimization Problem (COP). Every formula below is a named,
-- documented function; the numbering matches the README formula table.
--
-- THE PROBLEM
--   decision variables : the output odds  o'ᵢ   (one per outcome)
--   domain (CSP)        : o'ᵢ on a ladder L, or a 2-outcome pair from table P
--   hard constraints    : o'ᵢ ≥ 1.0 ; on-ladder ; |margin − target| ≤ ε
--   objective (COP)     : minimise |achieved margin − target margin|
--
-- Input odds arrive ALREADY FAIR from the feed (fair_odds, ~100%), so we do
-- not strip margin — we apply the target directly.
module Cop.Odds
  ( -- * Types
    Odds, Prob, Percent
  , Ladder(..), Pairs(..)
    -- * Formulas (numbered per README)
  , impliedProb        -- (1)  pᵢ = 1/oᵢ
  , bookSum            -- (2)  S  = Σ pᵢ
  , overround          -- (2)  100·S
  , applyMargin        -- (3)  flat margin, o'ᵢ = oᵢ / (t/100)
  , applyMarginAlpha   -- (3)  favorite–longshot margin (α weighting)
  , achievedMargin     -- (4)  100·Σ(1/o') / Σ(1/o)
  , marginDeviation    -- (5)  |achieved − target|   (objective)
  , snapToLadder       -- (6)  argmin_{r∈L} |r − o'|   (per-outcome)
  , snapBook           -- (6') argmin over rung combos of |Σ(1/o') − target|
  , snapToPair         -- (7)  argmin_{(h,a)∈P} |Δh−Δa|, tie-break |Δh|+|Δa|
  , attributeError     -- (9)  per-outcome error contribution, Σ = total
  , overReference      -- (11) outcomes offered above a reference (fair / b365)
    -- * Seed lookups
  , ladderById, pairsById
    -- * The COP
  , Cop(..), cop, Solution(..), solve
  , Constraint(..), checkConstraints, feasible
    -- * Helpers
  , mean, approx
  ) where

import Data.List (minimumBy, sortOn)
import Data.Ord  (comparing)
import qualified Cop.Seed as Seed

type Odds    = Double   -- ^ decimal odds, >= 1.0
type Prob    = Double   -- ^ implied probability in [0,1]
type Percent = Double   -- ^ margin/overround as a percent; 110 = 10% margin

-- | An odds ladder: the discrete prices the book may quote (domain of o').
newtype Ladder = Ladder { steps :: [Odds] }

-- | A permissible-pairs table for 2-outcome markets: legal (home, away) prices.
newtype Pairs = Pairs { legalPairs :: [(Odds, Odds)] }

-- ===========================================================================
-- FORMULAS
-- ===========================================================================

-- | (1) Implied probability of a price.  @pᵢ = 1/oᵢ@
impliedProb :: Odds -> Prob
impliedProb o = 1 / o

-- | (2) Book sum — total implied probability.  @S = Σ pᵢ@
-- For a fair, mutually-exclusive market S ≈ 1.
bookSum :: [Odds] -> Prob
bookSum = sum . map impliedProb

-- | (2) Overround as a percent.  @100·S@
overround :: [Odds] -> Percent
overround = (100 *) . bookSum

-- | (3) Apply the target margin to already-fair odds with a favorite–longshot
-- bias. Bookmakers take proportionally MORE vig from longshots than favorites;
-- we weight each implied prob by @pᵢ^α@ (α∈(0,1]) and renormalise so the book
-- still hits the target overround:
--   @qᵢ = c·pᵢ^α@,  @c = targetSum / Σ pⱼ^α@,  @targetSum = (t/100)·Σ pⱼ@.
-- α=1 is a flat margin; α<1 shifts vig onto low-probability (longshot)
-- outcomes — favourites are shortened less, longshots more.
applyMarginAlpha :: Double -> Percent -> [Odds] -> [Odds]
applyMarginAlpha alpha t os =
  let ps        = map impliedProb os
      targetSum = (t / 100) * sum ps
      ws        = map (** alpha) ps
      c         = targetSum / sum ws
  in map (\w -> 1 / (c * w)) ws

-- | Flat-margin special case (α = 1): @o'ᵢ = oᵢ / (t/100)@.
applyMargin :: Percent -> [Odds] -> [Odds]
applyMargin = applyMarginAlpha 1.0

-- | (4) Achieved margin of @outs@ relative to fair @ins@.
-- @100 · Σ(1/out) / Σ(1/in)@. Correct even for overlapping markets (double
-- chance) whose fair book does not sum to 100.
achievedMargin :: [Odds] -> [Odds] -> Percent
achievedMargin ins outs = 100 * bookSum outs / bookSum ins

-- | (5) The objective value: distance from target.  @|achieved − target|@
marginDeviation :: Percent -> Percent -> Percent
marginDeviation target achieved = abs (achieved - target)

-- | (6) Snap a single price to the nearest ladder rung. @argmin_{r∈L} |r − o'|@
snapToLadder :: Ladder -> Odds -> Odds
snapToLadder (Ladder ss) o = minimumBy (comparing (\s -> abs (s - o))) ss

-- | (6') Ladder OPTIMIZER. Rather than snapping each outcome independently
-- (which minimises per-outcome distance, not margin), choose the COMBINATION of
-- rungs that best hits the target book-sum @Σ(1/o')@. Greedy balanced rounding:
-- start at the nearest rungs, then repeatedly apply the single ±1-rung move
-- that most reduces @|Σ(1/o') − target|@ until none helps — a local optimum of
-- the margin objective (the actual COP solve for the ladder path).
snapBook :: Ladder -> Prob -> [Odds] -> [Odds]
snapBook (Ladder rungs) target ideals
  | null rungs = ideals
  | otherwise  = map (rungs !!) (go (map nearestIdx ideals))
  where
    n = length rungs
    nearestIdx o = snd (minimum [ (abs (r - o), i) | (i, r) <- zip [0 ..] rungs ])
    probAt i = 1 / (rungs !! i)
    go idxs =
      let cur = sum (map probAt idxs)
          dev = abs (cur - target)
          moves = [ (abs (cur - probAt k + probAt j - target), pos, j)
                  | (pos, k) <- zip [0 ..] idxs, j <- [k - 1, k + 1]
                  , j >= 0, j < n ]
          better = [ m | m@(d, _, _) <- moves, d < dev - 1e-12 ]
      in if null better then idxs
         else let (_, pos, j) = minimum better in go (setAt pos j idxs)
    setAt i x xs = [ if p == i then x else v | (p, v) <- zip [0 ..] xs ]

-- | (7) Snap a 2-outcome (home, away) fair price to a legal permissible pair.
-- Book-favorable: among pairs that reduce BOTH legs (h≤home, a≤away), pick the
-- one closest in implied-probability space — minimise @|Δh − Δa|@ where
-- @Δ = 1/snapped − 1/original@; tie-break on smallest total @|Δh|+|Δa|@.
-- (Mirrors betpipeline PermissiblePairs / bets-pass permissible-pairs path.)
snapToPair :: Pairs -> (Odds, Odds) -> (Odds, Odds)
snapToPair (Pairs table) (home, away) =
  let valid   = filter (\(h, a) -> h > 1.0 && a > 1.0) table
      reduced = filter (\(h, a) -> h <= home && a <= away) valid
      pool    = if null reduced then valid else reduced
      dist (h, a) = let dh = 1/h - 1/home
                        da = 1/a - 1/away
                    in (abs (dh - da), abs dh + abs da)
  in if null pool then (home, away) else minimumBy (comparing dist) pool

-- | (9) Per-outcome attribution of the margin error. Each outcome contributes
-- @100·(1/snapped − 1/ideal)/S@ to the achieved margin; these sum to the
-- signed total error. Returns (ideal, snapped, contributionPct), worst first.
attributeError :: [Odds] -> Solution -> [(Odds, Odds, Percent)]
attributeError ins sol =
  let s = bookSum ins
      rows = zipWith (\i o -> (i, o, 100 * (impliedProb o - impliedProb i) / s))
                     (idealOut sol) (oddsOut sol)
  in reverse (sortOn (\(_,_,c) -> abs c) rows)

-- | (11) Outcomes we price ABOVE a reference (the fair price, or a competitor
-- like bet365). Offering odds longer than fair is -EV for the book; offering
-- longer than bet365 is arbitrageable. Returns (index, ourOdds, refOdds) for
-- each outcome where @ourOdds > refOdds·(1+tol)@. @tol@ is a small slack (e.g.
-- 0.0 strict, 0.01 to ignore rounding noise).
overReference :: Double -> [Odds] -> [Odds] -> [(Int, Odds, Odds)]
overReference tol refs outs =
  [ (i, o, r)
  | (i, o, r) <- zip3 [0 ..] outs refs
  , r > 1.0, o > r * (1 + tol) ]

-- | Seed lookups (manager system ladders / pairs from V5 migration).
ladderById :: String -> Maybe Ladder
ladderById tid = Ladder <$> lookup tid Seed.ladders

pairsById :: String -> Maybe Pairs
pairsById tid = Pairs <$> lookup tid Seed.pairs

-- ===========================================================================
-- THE COP
-- ===========================================================================

-- | A problem instance: fair odds in, target margin, and the rules that
-- constrain the output (ladder id; pairs id for 2-outcome markets; the
-- favorite–longshot α for the margin rule).
data Cop = Cop
  { oddsIn    :: [Odds]
  , targetPct :: Percent
  , ladderId  :: Maybe String
  , pairsId   :: Maybe String
  , flbAlpha  :: Double          -- ^ margin shape: 1 = flat, <1 = favorite–longshot
  }

-- | Build a Cop with a flat margin (α = 1). Use record update to set 'flbAlpha'.
cop :: [Odds] -> Percent -> Maybe String -> Maybe String -> Cop
cop ins t lad pairs = Cop ins t lad pairs 1.0

data Solution = Solution
  { oddsOut       :: [Odds]
  , idealOut      :: [Odds]      -- ^ exact pre-snap prices that hit target
  , achievedPct   :: Percent     -- ^ (4) achieved margin
  , targetMargin  :: Percent     -- ^ requested target
  , overroundDiff :: Percent     -- ^ (5) |achieved − target|
  , marginError   :: Percent     -- ^ signed (achieved − target): + = overcharge
  , outcomeDrift  :: [Double]    -- ^ per-outcome % change, in -> out
  , maxDrift      :: Double
  , meanDrift     :: Double
  , pricingMode   :: String      -- ^ "margin", "margin+ladder", or "pairs"
  , stages        :: [(String, Percent)]  -- ^ overround after each rule step
  } deriving (Show)

-- | THE RULE CHAIN. Tag per rule: @[P]@ prices odds · @[F]@ filters markets.
--
--   1. [F] enabled        market on/off            (book already = enabled markets)
--   2. [F] line filter     linePatterns + maxLines  (out of scope: needs specifiers)
--   3. [P] pricing branch  permissible pairs (7)  OR  margin (3)
--   4. [P] ladder snap     snapToLadder (6)
--
-- This module implements the PRICING rules (3, 4) — the ones that move odds,
-- hence the COP objective.
solve :: Cop -> Solution
solve c@(Cop ins tgt _ _ alpha) =
  let (outs, mode) = applyPath (selectPath c) c       -- rules 3 & 4 (one path)
      ideal    = applyMarginAlpha alpha tgt ins
      achieved = achievedMargin ins outs
      drifts   = zipWith (\i o -> 100 * abs (o - i) / i) ins outs
      -- overround after each rule step (the analyzer prints this):
      stps = case mode of
        "pairs" -> [("fair", 100), ("pairs", achieved)]
        "margin" -> [("fair", 100), ("margin", achieved)]
        _ -> [ ("fair", 100)
             , ("margin", achievedMargin ins ideal)     -- rule 3 output
             , ("ladder", achieved) ]                   -- rule 4 output
  in Solution
       { oddsOut       = outs
       , idealOut      = ideal
       , achievedPct   = achieved
       , targetMargin  = tgt
       , overroundDiff = marginDeviation tgt achieved
       , marginError   = achieved - tgt
       , outcomeDrift  = drifts
       , maxDrift      = if null drifts then 0 else maximum drifts
       , meanDrift     = mean drifts
       , pricingMode   = mode
       , stages        = stps
       }

-- | A market is priced by EXACTLY ONE path — pairs OR margin(+ladder), never
-- both. Encoding the choice as a sum type makes the exclusivity explicit:
-- pairs output is already a legal pair, so no ladder snap is applied to it.
data PricingPath
  = ViaPairs Pairs            -- ^ RULE 3: 2-outcome market, snap to pairs table (7)
  | ViaLadder Ladder          -- ^ RULE 3+4: margin (3) then snap to ladder (6)
  | ViaMargin                 -- ^ RULE 3: margin (3) only, no ladder configured

-- | Pick the single pricing path for this market.
selectPath :: Cop -> PricingPath
selectPath (Cop ins _ mlad mpairs _) =
  case (mpairs >>= pairsById, ins) of
    (Just tbl, [_, _]) -> ViaPairs tbl                       -- pairs wins for 2-outcome
    _ -> maybe ViaMargin ViaLadder (mlad >>= ladderById)     -- else margin (+ladder)

-- | Apply the chosen path. Returns (prices, mode-label).
applyPath :: PricingPath -> Cop -> ([Odds], String)
applyPath (ViaPairs tbl) (Cop ins _ _ _ _) =
  case ins of
    [h, a] -> let (h', a') = snapToPair tbl (h, a) in ([h', a'], "pairs")
    _      -> (ins, "pairs")  -- unreachable: ViaPairs only chosen for 2 outcomes
applyPath (ViaLadder l) (Cop ins tgt _ _ alpha) =
  let ideal = applyMarginAlpha alpha tgt ins
  in (snapBook l (bookSum ideal) ideal, "margin+ladder")  -- rule 4 = the optimizer
applyPath ViaMargin (Cop ins tgt _ _ alpha) =
  (applyMarginAlpha alpha tgt ins, "margin")

-- ===========================================================================
-- CONSTRAINTS  (hard constraints + the objective tolerance)
-- ===========================================================================

data Constraint = Constraint { cName :: String, cSatisfied :: Bool }
  deriving (Show)

-- | The CSP constraints, plus the objective check. Pairs pricing encodes its
-- own margin, so the margin-tolerance check is skipped in "pairs" mode.
checkConstraints :: Percent -> Solution -> [Constraint]
checkConstraints eps sol =
  [ Constraint "odds >= 1.0"     (all (>= 1.0) os)           -- price is real
  , Constraint "odds finite"     (all finite os)             -- no NaN/Inf
  ] ++
  [ Constraint "margin <= eps"   (overroundDiff sol <= eps)  -- objective met
  | pricingMode sol /= "pairs" ]
  where
    os = oddsOut sol
    finite x = not (isNaN x || isInfinite x)

feasible :: Percent -> Solution -> Bool
feasible eps = all cSatisfied . checkConstraints eps

mean :: [Double] -> Double
mean [] = 0
mean xs = sum xs / fromIntegral (length xs)

-- | Approximate equality within an absolute tolerance.
approx :: Double -> Double -> Double -> Bool
approx eps a b = abs (a - b) <= eps
