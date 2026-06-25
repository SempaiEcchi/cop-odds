module Main (main) where

import Cop.Odds
import Cop.Market
import Data.List (intercalate, sortOn, partition, isSuffixOf)
import Text.Printf (printf)
import System.Environment (getArgs)

-- | Demo:  cop-odds-demo [BOOK_FILE] [RULES_FILE] [--no-ladder] [--error]
--
-- Prices a book of fair odds with the real seeded ladders/pairs, then shows
-- the margin error: per market (signed achieved-target), a book-level summary,
-- and — with --error — a per-outcome attribution of where each market's error
-- comes from (which rounded price moved the margin).
main :: IO ()
main = do
  args <- getArgs
  let bookFp  = arg 0 "data/odds.json"  args
      rulesFp = arg 1 "data/rules.txt" args
      ladOv   = if "--no-ladder" `elem` args then Just "" else Nothing
      showErr = "--error" `elem` args
      auditMode = "--audit" `elem` args
      rulesView = "--rules" `elem` args
      analyzeView = "--analyze" `elem` args
      refFp   = flagVal "--ref" args
      isJson  = ".json" `isSuffixOf` bookFp
  (book, refJson) <- if isJson then readFixture bookFp
                               else (\b -> (b, [])) <$> readBook bookFp
  rules0 <- readRules ladOv rulesFp
  let rules = maybe rules0 (\a -> rules0 { rulesAlpha = read a }) (flagVal "--flb" args)
  ref   <- if null refJson then maybe (pure []) readRefOdds refFp else pure refJson
  let reports = priceBook rules book
  if analyzeView
    then analyze rules ref bookFp reports
  else if rulesView
    then printRules rules book
  else if auditMode
    then audit ref rules book reports
    else do
      putStrLn $ "book : " ++ bookFp
      putStrLn $ "rules: " ++ rulesFp ++ if ladOv == Just "" then "  (margin only, no ladder)" else ""
      putStrLn ""
      mapM_ (report showErr) reports
      putStrLn ""
      summary reports
      putStrLn ""
      warnUncovered book
  where
    arg i d xs = case drop i (filter notFlag xs) of (x:_) -> x; _ -> d
    notFlag s = take 2 s /= "--"
    flagVal f xs = case dropWhile (/= f) xs of (_:v:_) -> Just v; _ -> Nothing

-- | Per-match, per-market analysis: for every market, show the fair odds in,
-- each rule applied (with the overround it produces), the per-outcome prices
-- and the vig taken, and the verdict. This is the full rule trace.
analyze :: Rules -> [(String, [Odds])] -> FilePath -> [MarketReport] -> IO ()
analyze rules ref fp reports = do
  printf "═══ MATCH: %s  (%d markets, FLB alpha=%.2f) ═══\n" fp (length reports) (rulesAlpha rules)
  bookHeader reports
  putStrLn ""
  mapM_ block reports
  where
    block (MarketReport name ins _ sol ok cs) = do
      let (tgt, pid) = ruleFor rules name
      printf "▸ %-22s [%s]  target %.0f%%  %s\n"
        name (pricingMode sol) tgt (if ok then "OK" else "INFEASIBLE")
      -- rule steps with the overround each produces
      mapM_ (putStrLn . ("    " ++)) (ruleSteps rules pid sol)
      -- per-outcome: fair -> priced, and the vig taken on each
      putStrLn "    outcomes (fair -> priced, vig):"
      mapM_ (\(i, o) ->
               printf "      %-8.2f -> %-8.2f  %+5.1f%% vig\n" i o (vig i o))
            (zip ins (oddsOut sol))
      printf "    achieved %.1f%%  (target %.0f, %+.2fpp)   max drift %.0f%%\n"
        (achievedPct sol) tgt (marginError sol) (maxDrift sol)
      -- any over-reference flags for this market
      let over = [ printf "%.2f>%.2f" o r | (_, o, r) <- overReference 0.01 ins (oddsOut sol) ]
                 ++ [ printf "%.2f>b365 %.2f" o r
                    | rs <- maybe [] (:[]) (lookup name ref)
                    , (_, o, r) <- overReference 0.0 rs (oddsOut sol) ]
      if null over then pure ()
        else printf "    ! offers above reference: %s\n" (intercalate ", " over)
      putStrLn ""
    vig i o = 100 * (i / o - 1)  -- % markup in implied-prob terms

-- | Book-level totals shown at the top of the analysis.
bookHeader :: [MarketReport] -> IO ()
bookHeader reports = do
  let sols   = map mrSolution reports
      mAvg f = if null sols then 0 else sum (map f sols) / fromIntegral (length sols)
      margins = [ mrSolution r | r <- reports, pricingMode (mrSolution r) /= "pairs" ]
      mErr   = [ marginError s | s <- margins ]
      bias   = if null mErr then 0 else sum mErr / fromIntegral (length mErr)
      bad    = length (filter (not . mrFeasible) reports)
      hiDrift = length (filter ((> 25) . maxDrift) sols)
  printf "    avg overround %.1f%%   margin bias %+.2fpp   avg drift %.0f%%   maxDrift>25%%: %d   issues: %d\n"
    (mAvg achievedPct) bias (mAvg maxDrift) hiDrift bad

-- | The rule steps applied, each with the overround it yields (from stages).
ruleSteps :: Rules -> Maybe String -> Solution -> [String]
ruleSteps rules pid sol =
  let lad = maybe "?" id (globalLadder rules)
      label s = case s of
        "fair"   -> "fair odds in"
        "margin" -> printf "rule 3  margin (FLB a=%.2f)" (rulesAlpha rules)
        "pairs"  -> printf "rule 3  pairs snap (%s)" (maybe "?" id pid)
        "ladder" -> printf "rule 4  ladder snap (%s)" lad
        other    -> other
  in [ printf "%-28s overround %.1f%%" (label s :: String) v | (s, v) <- stages sol ]

-- | Show the resolved rule per market: which pricing rule fires, the target
-- margin, the permissible-pairs table (if any), and the ladder.
printRules :: Rules -> Book -> IO ()
printRules rules book = do
  putStrLn "== resolved rules per market =="
  printf "  %-22s %-7s %-9s %-9s %s\n" "market" "target" "pairs" "ladder" "pricing rule"
  mapM_ row book
  where
    row (Market name odds) =
      let (tgt, pid) = ruleFor rules name
          mode = pricingMode (mrSolution (priceMarket rules (Market name odds)))
          -- pairs markets ignore the ladder (output is already a legal pair).
          ladShown = if mode == "pairs" then "n/a" else maybe "-" id (globalLadder rules)
          rule = case mode of
            "pairs"         -> "RULE 3 pairs (7) -> snap to table (no ladder)"
            "margin+ladder" -> "RULE 3 margin (3) -> RULE 4 ladder (6)"
            _               -> "RULE 3 margin (3)"
      in printf "  %-22s %-7.0f %-9s %-9s %s\n" name tgt
           (maybe "-" id pid) ladShown rule

-- | Auditor: turn the priced book into a prioritized list of actionable
-- findings a manager can fix. ERROR = mispricing customers will see;
-- WARN = off target / above reference; INFO = context.
audit :: [(String, [Odds])] -> Rules -> Book -> [MarketReport] -> IO ()
audit ref rules book reports = do
  putStrLn "== template audit =="
  let ladMax = maximum . (1.0 :) . maybe [] steps . ladderById
      lmax   = maybe Nothing (Just . ladMax) (globalLadder rules)
      findings = concatMap (marketFindings lmax ref) reports
                 ++ coverageFindings book
      sorted = sortOn (sev . fst3) findings
  if null findings
    then putStrLn "OK — no issues found."
    else mapM_ (\(s, m, d) -> printf "  [%-5s] %-22s %s\n" s m d) sorted
  printf "\n%d markets priced, %d finding(s).\n" (length reports) (length findings)
  where
    fst3 (a,_,_) = a
    sev "ERROR" = 0 :: Int; sev "WARN" = 1; sev _ = 2

-- | Findings for one market.
marketFindings :: Maybe Odds -> [(String, [Odds])] -> MarketReport -> [(String, String, String)]
marketFindings lmax ref (MarketReport name ins _ sol ok _) =
  let mode    = pricingMode sol
      outs    = oddsOut sol
      maxIn   = maximum (1.0 : ins)
      err     = marginError sol
      ladderCap = case lmax of
        Just lm | maxIn > lm + 0.5 ->
          let d  = maxDrift sol
              sv = if d > 25 then "ERROR" else "WARN"
          in [(sv, name, printf "odds reach %.0f > ladder cap %.0f: tail outcomes clamp, %.0f%% odds distortion to hold margin %+.1fpp. Use fbmax300/500." maxIn lm d err)]
        _ -> []
      offTarget
        | null ladderCap && overroundDiff sol > tol =
            [("WARN", name, printf "margin %.1f vs target %.1f (%+.1fpp off)%s." (achievedPct sol) (targetMargin sol) err note)]
        | otherwise = []
        where tol  = if mode == "pairs" then 1.5 else 3.0
              note = if mode == "pairs"
                       then " — pairs table; pick a pairs template closer to target or adjust target"
                       else ""
      infeasible
        | not ok && null ladderCap && mode /= "pairs" =
            [("ERROR", name, "infeasible: a priced outcome falls below 1.0 (favourite too short to margin).")]
        | otherwise = []
      -- (11) offering above fair (always) or above bet365 (if ref present).
      overFair = overRefFinding "fair"    0.01 ins outs
      overB365 = case lookup name ref of
        Just rs -> overRefFinding "bet365" 0.0 rs outs
        Nothing -> []
      overRefFinding label tol rs os = case overReference tol rs os of
        [] -> []
        bad -> let (i, o, r) = head bad
               in [("WARN", name, printf "offers above %s: outcome %d at %.2f > %s %.2f (%d outcome(s)) — -EV." label (i + 1) o label r (length bad))]
  in ladderCap ++ offTarget ++ infeasible ++ overFair ++ overB365

-- | Markets the template should cover but the live book lacked.
coverageFindings :: Book -> [(String, String, String)]
coverageFindings book =
  let present = map marketName book
      missing = filter (`notElem` present) esoccerMarkets
  in [ ("INFO", m, "not present in the live book (disabled or not offered).") | m <- missing ]

report :: Bool -> MarketReport -> IO ()
report showErr (MarketReport name ins _ sol ok _) = do
  printf "%-20s target=%-6.1f achieved=%-7.2f err=%+5.2f maxDrift=%-5.1f%% [%s] %s\n"
    name (targetMargin sol) (achievedPct sol) (marginError sol) (maxDrift sol)
    (pricingMode sol) (if ok then "OK" else "INFEASIBLE")
  printf "    in : %s\n" (oddsRow ins)
  printf "    out: %s\n" (oddsRow (oddsOut sol))
  printf "    overround by step: %s\n" (stepRow (stages sol))
  if showErr then errorTable ins sol else pure ()

-- | Render the overround after each rule step, e.g. "fair 100.0 -> margin 110.0 -> ladder 110.3".
stepRow :: [(String, Double)] -> String
stepRow = intercalate " -> " . map (\(s, v) -> printf "%s %.1f" s v)

-- | Per-outcome attribution: ideal (exact) price vs snapped price, and how much
-- that outcome's rounding contributed to the market's margin error (pp).
errorTable :: [Odds] -> Solution -> IO ()
errorTable ins sol = do
  putStrLn "    margin-error attribution (worst first):"
  printf "      %-10s %-10s %-10s\n" "ideal" "snapped" "err(pp)"
  mapM_ (\(i, o, c) -> printf "      %-10.3f %-10.3f %+0.3f\n" i o c)
        (take 6 (attributeError ins sol))

oddsRow :: [Odds] -> String
oddsRow = intercalate "  " . map (printf "%.2f")

-- | Book-level view. Bucketed by pricing mode: margin-scaled markets are
-- measured against their target (the real pricing-quality signal); pairs
-- markets get their margin from the pairs table (target is a passthrough
-- flag), so they're reported informationally, not as error.
summary :: [MarketReport] -> IO ()
summary reports = do
  let isPairs r = pricingMode (mrSolution r) == "pairs"
      (pairsR, marginR) = partition isPairs reports
      errs   = map (marginError . mrSolution) marginR
      n      = length errs
      meanA  = if n == 0 then 0 else sum (map abs errs) / fromIntegral n
      bias   = if n == 0 then 0 else sum errs / fromIntegral n
      worst  = take 3 (reverse (sortOn (abs . marginError . mrSolution) marginR))
      overTol = filter (not . mrFeasible) reports
  putStrLn "== book margin error (margin-scaled markets) =="
  printf "  markets        : %d\n" n
  printf "  mean |error|   : %.2f pp\n" meanA
  printf "  bias (signed)  : %+.2f pp  (%s)\n" bias
         (if bias >= 0 then "overcharging" else "undercharging" :: String)
  printf "  worst          : %s\n"
         (intercalate ", " (map (\r -> printf "%s %+.2f" (mrName r) (marginError (mrSolution r))) worst))
  if null overTol
    then putStrLn "  infeasible     : none"
    else printf "  infeasible     : %s\n" (intercalate ", " (map mrName overTol))
  printf "  pairs markets  : %d (margin set by pairs table; achieved %s)\n"
         (length pairsR)
         (if null pairsR then "-"
          else printf "%.1f..%.1f" (minimum (achs pairsR)) (maximum (achs pairsR)))
  where achs = map (achievedPct . mrSolution)

warnUncovered :: Book -> IO ()
warnUncovered book =
  let present = map marketName book
      missing = filter (`notElem` present) esoccerMarkets
  in if null missing
       then putStrLn "all esoccer markets covered."
       else putStrLn $ "WARNING uncovered markets: " ++ intercalate ", " missing
