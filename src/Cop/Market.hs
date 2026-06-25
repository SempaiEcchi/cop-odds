{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Named-market layer over "Cop.Odds".
--
-- A bets-pass event is a /book/: many markets, each with named outcomes and a
-- pricing rule. Rules pick the target margin per market, a global odds ladder,
-- and (for 2-outcome markets) a permissible-pairs table — exactly the levers
-- the personalization templates expose (@oddsLadderTemplate@,
-- @permissiblePairsTemplate@).
--
-- Book and rules are read from plain files via Haskell 'read' (zero deps):
--
--   book  :: [(String, [Double])]
--   rules :: ([(String, (Double, Maybe String))], Double, Maybe String)
--            -- [ (market, (targetPct, pairsId?)) ], defaultPct, globalLadderId?
module Cop.Market
  ( Market(..), Book, Rules(..), MarketReport(..)
  , ruleFor, priceMarket, priceBook
  , readBook, readRules, readRefOdds
  , readFixture
  , esoccerMarkets
  ) where

import Cop.Odds
import Data.Aeson (FromJSON, eitherDecode)
import GHC.Generics (Generic)
import qualified Data.ByteString.Lazy as BL

data Market = Market
  { marketName :: String
  , marketOdds :: [Odds]
  } deriving (Show)

type Book = [Market]

-- | Per-market (target margin %, optional pairs id), a default target, and one
-- global ladder id applied to every margin-priced market.
data Rules = Rules
  { perMarket    :: [(String, (Percent, Maybe String))]
  , defaultPct   :: Percent
  , globalLadder :: Maybe String
  , rulesAlpha   :: Double      -- ^ favorite–longshot α (1 = flat, <1 = FLB)
  }

-- | Resolve (target, pairsId) for a market name.
ruleFor :: Rules -> String -> (Percent, Maybe String)
ruleFor r name = maybe (defaultPct r, Nothing) id (lookup name (perMarket r))

data MarketReport = MarketReport
  { mrName        :: String
  , mrIn          :: [Odds]
  , mrTarget      :: Percent
  , mrSolution    :: Solution
  , mrFeasible    :: Bool
  , mrConstraints :: [Constraint]
  } deriving (Show)

-- | Resolve this market's rules from the template, then run the COP.
-- The template supplies, per market:
--   * target margin %     -> Cop.targetPct   (the overround rule)
--   * permissiblePairsId  -> Cop.pairsId      (2-outcome pricing rule)
--   * global ladder id    -> Cop.ladderId     (ladder snap rule)
priceMarket :: Rules -> Market -> MarketReport
priceMarket rules (Market name odds) =
  let (tgt, pid) = ruleFor rules name              -- look up the market's rule
      lad        = globalLadder rules
      sol = solve (Cop odds tgt lad pid (rulesAlpha rules))  -- apply the rule chain
      -- exact when un-laddered margin; looser once snapping to a ladder/pairs.
      eps = if pricingMode sol == "margin" then 1e-6 else 5.0
      cs  = checkConstraints eps sol
  in MarketReport name odds tgt sol (all cSatisfied cs) cs

priceBook :: Rules -> Book -> [MarketReport]
priceBook rules = map (priceMarket rules)

stripComments :: String -> String
stripComments = unlines . filter (not . isComment) . lines
  where isComment l = let t = dropWhile (== ' ') l in null t || take 2 t == "--"

readBook :: FilePath -> IO Book
readBook fp = do
  raw <- readFile fp
  let pairs = read (stripComments raw) :: [(String, [Double])]
  pure (map (uncurry Market) pairs)

-- | Generic sanitized odds fixture (the only input shape the inner system
-- knows — nothing here is feed-specific). Produced by the collector adapter.
data OutcomeJ = OutcomeJ { fair :: Double, ref :: Maybe Double }
  deriving (Generic)
instance FromJSON OutcomeJ
data MarketJ = MarketJ { key :: String, outcomes :: [OutcomeJ] }
  deriving (Generic)
instance FromJSON MarketJ
data FixtureJ = FixtureJ { source :: String, markets :: [MarketJ] }
  deriving (Generic)
instance FromJSON FixtureJ

-- | Read a sanitized odds JSON fixture: returns the fair-odds book and the
-- reference (competitor) odds by market (0.0 where no reference is present).
readFixture :: FilePath -> IO (Book, [(String, [Odds])])
readFixture fp = do
  bytes <- BL.readFile fp
  case eitherDecode bytes :: Either String FixtureJ of
    Left err -> error ("bad odds fixture " ++ fp ++ ": " ++ err)
    Right fx ->
      let bk = [ Market (key m) (map fair (outcomes m)) | m <- markets fx ]
          rf = [ (key m, map (maybe 0 id . ref) (outcomes m)) | m <- markets fx ]
      in pure (bk, rf)

-- | Read a reference-odds file (same @[(name,[Double])]@ shape as a book,
-- e.g. a bet365 sidecar) into a name -> odds lookup.
readRefOdds :: FilePath -> IO [(String, [Odds])]
readRefOdds fp = do
  raw <- readFile fp
  pure (read (stripComments raw) :: [(String, [Double])])

readRules :: Maybe String -> FilePath -> IO Rules
readRules ladderOverride fp = do
  raw <- readFile fp
  let (pm, def, gl) =
        read (stripComments raw) :: ([(String, (Double, Maybe String))], Double, Maybe String)
  -- ladderOverride = Just "" from the CLI means "no ladder"; otherwise file's.
  -- Default to a favorite–longshot margin (α = 0.9); override with --flb.
  pure (Rules pm def (maybe gl pick ladderOverride) 0.9)
  where pick s = if null s then Nothing else Just s

-- | esoccer market keys the analyzer expects (feed market names uppercased,
-- e.g. match-winner-ft -> MATCH_WINNER_FT).
esoccerMarkets :: [String]
esoccerMarkets =
  [ "MATCH_WINNER_FT", "MATCH_WINNER_1H", "DOUBLE_CHANCE_FT", "DRAW_NO_BET_FT"
  , "HANDICAP", "HANDICAP_3WAY_FT", "HANDICAP_3WAY_1H", "1H_HANDICAP"
  , "TOTAL_GOALS_FT", "TOTAL_GOALS_HOME_FT", "TOTAL_GOALS_AWAY_FT", "TOTAL_GOALS_1H"
  , "BOTH_TEAMS_TO_SCORE_FT", "BOTH_TEAMS_TO_SCORE_1H", "CORRECT_SCORE", "1H_CORRECT_SCORE"
  , "NEXT_GOAL_FT", "ODD_EVEN_FT", "1X2_BTS_FT"
  ]
