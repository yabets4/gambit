# Chess.com Game Review & Insights: How to Build a Clone

Scope: chess.com move classifications, accuracy, game rating, recent updates; Lichess formulas (exact); open-source classifier algorithms (Chesskit, freechess/WintrChess); account-level insights (chess.com, Lichess, Aimchess, Chessigma). Researched 2026-11-23. Each finding is marked [OFFICIAL] (vendor doc or vendor source code) or [COMMUNITY] (forums, third-party writing, inference).

## Q1. Chess.com move classifications, their criteria, and recent Game Review updates

### Takeaway
Chess.com publishes one numeric rule: thresholds on **expected-points loss**. Expected points is a win probability that depends on both the engine eval and the player's rating. Brilliant, Great and Miss are described only in words, with no numbers, and the bar is lower for low-rated players. Recent changes: a UI redesign with Coach, Key Moments and Retry (July 2024), Miss replacing "Missed Win" plus a more human Blunder rule (Nov 2022), and an undated beta that switched the review engine to "Torch Human". I found no officially dated 2025-2026 change to the classification logic itself.

### Cited Findings
- [OFFICIAL] Expected Points is based on "a player's winning chances based on their rating and the engine evaluation". A move is classified by the expected points it loses — [chess.com help: How are moves classified](https://support.chess.com/en/articles/8572705-how-are-moves-classified-what-is-a-blunder-or-brilliant-and-etc)
- [OFFICIAL] Expected-points-loss bands (lower to upper limit): **Best 0.00–0.00; Excellent 0.00–0.02; Good 0.02–0.05; Inaccuracy 0.05–0.10; Mistake 0.10–0.20; Blunder 0.20–1.00** — [same](https://support.chess.com/en/articles/8572705-how-are-moves-classified-what-is-a-blunder-or-brilliant-and-etc)
- [OFFICIAL] **Great:** a move "critical to the outcome of the game", for example turning a losing position into an equal one, an equal position into a winning one, or finding the only good move. New players get Great more generously. No numbers are published — [same](https://support.chess.com/en/articles/8572705-how-are-moves-classified-what-is-a-blunder-or-brilliant-and-etc)
- [OFFICIAL] **Brilliant:** the best or nearly best move, and a "good piece sacrifice". The position must not be bad after the move, and the player must not already be completely winning without it. New players get a more generous definition of sacrifice — [same](https://support.chess.com/en/articles/8572705-how-are-moves-classified-what-is-a-blunder-or-brilliant-and-etc)
- [OFFICIAL] **Miss:** failing to take advantage of an opponent's mistake, "often resulting in an equal or worse outcome". The eval needed to count a position as winning, equal or losing depends on the player's rating — [same](https://support.chess.com/en/articles/8572705-how-are-moves-classified-what-is-a-blunder-or-brilliant-and-etc)
- [OFFICIAL] Nov 2022 update (posted Dec 7, 2022): Miss is "a replacement for Missed Win" and covers missed tactics or chances to punish a bad move. The blunder classification became "more human": it "must be a bad move that also loses material or allows checkmate" — [Chess.com update Nov 2022](https://www.chess.com/article/view/chesscom-update-november)
- [OFFICIAL] The Game Review launch post says Brilliant moves "must now sacrifice material in some way" and be best or nearly best. The same post introduced the Great Move classification. I only saw this through a search snippet — [New Game Review](https://www.chess.com/news/view/new-game-review) (via search result)
- [OFFICIAL] Redesign of July 25, 2024: the eval graph and performance rating moved to the top of the screen. Coach stays at the top and walks the player through **key moments**. Users can **retry** moves, see the best move and the best continuation. Other additions: a green Suggestion Arrow, Premium move-by-move feedback in Analysis (classification plus an alternative line) without running a full review, and a three-dot menu to show or hide features — [Game Review design update](https://www.chess.com/news/view/game-review-design-update)
- [OFFICIAL, undated beta] "Game Review Now More Human": Game Review runs on a modified version of Chess.com's **Torch** that picks, from among the strongest moves, the one most similar to what a human would play. The aim is less reliance on engine-like tactics. I could not open the page itself (login wall). Details are from a search snippet — [announcement](https://www.chess.com/announcements/view/update-game-review-now-more-human)
- [OFFICIAL, undated beta] Other beta posts: Coach gives more in-depth explanations of lines, and web users can explore variations without leaving the Game Review tab — [Coach line explanation](https://www.chess.com/announcements/view/update-game-reviews-coach-now-with-more-in-depth-line-explanation); [Explore variations](https://www.chess.com/announcements/view/update-explore-variations-in-game-review)
- [OFFICIAL] July 8, 2026 monthly update: "Advanced stats" launched, including a view of all of a player's brilliant moves in one place. It says nothing else about Game Review — [Chess.com update July 2026](https://www.chess.com/article/view/chesscom-update-july-2026)
- [OFFICIAL] ChessKid's mid-2026 update lists Game Review as available on iOS and Android and "coming soon" to ChessKid.com — [ChessKid 2026 mid-year](https://www.chesskid.com/learn/articles/chess-2026-mid-year-updates)
- Other labels in the chess.com UI include **Book** (an opening-theory move) and, in some clones, Forced. I found no official threshold text for Book in this research.

### Inferences
- The expected-points curve almost certainly has the shape of Elo/logistic win probability, with a slope that depends on rating. A clone can use `EP = 1/(1+exp(-k(r)*cp))` with k growing with rating. Then apply the official EP-loss bands above.
- Possible "Miss" rule for a clone: the opponent's previous move was a Mistake or Blunder (which created a winning chance for you), and your move threw that gain back. For example, the best move would have kept you at "winning" or better, but your move left you at about "equal". Use rating-scaled cutoffs for "winning".
- Possible "Blunder" rule matching the 2022 change: EP loss >= 0.20 AND (the move loses material along the PV OR it allows a forced mate). Otherwise downgrade to Mistake.

### Gaps
- No official numeric criteria for Great, Brilliant, Miss or Book, nor for how rating changes the EP curve.
- I could not confirm publication dates for the Torch Human, Coach-lines and Explore-variations beta posts (login wall). No dated 2025-2026 classification-logic change was found.
- I could not verify whether any new label has been added beyond the ten listed.

## Q2. Chess.com Accuracy (CAPS / CAPS2) and Game Rating (performance rating)

### Takeaway
Both are proprietary. Accuracy (CAPS2, from 2021) measures how closely play matched engine best play, on a scale of 0–100. Game Rating compares move quality with what is expected at the player's rating. The community reports that the player's own rating and the opponent's rating both shift the estimate.

### Cited Findings
- [OFFICIAL, via snippet] Accuracy measures "how closely you played to what the computer has determined to be the best possible play". 100 means perfect engine play — [chess.com help: accuracy](https://support.chess.com/en/articles/8708970-how-is-accuracy-in-analysis) (via search snippet; my direct fetch of an older URL returned 404)
- [COMMUNITY] CAPS2 replaced CAPS in 2021 to reduce extreme scores. Rensch said it would "limit the swings of the pendulum", and average scores fell. The exact formula is a trade secret — [SayChess Substack](https://saychess.substack.com/p/what-chess-players-need-to-know-about); [chess.com forum on CAPS2](https://www.chess.com/forum/view/game-analysis/general-questions-regarding-caps2-accuracy-scoring)
- [OFFICIAL, via snippet] A news item on the redesign says a perfect 100 accuracy is now possible — search-result summary of [game-review-design-update](https://chess.com/news/view/game-review-design-update). Conflict: my direct fetch of that article did not find this claim, so treat it as unverified.
- [OFFICIAL] "Performance rating is determined by comparing the quality of your moves to what is expected from a player at your rating level" — [chess.com help: How is Game Rating calculated](https://support.chess.com/en/articles/10773754-how-is-game-rating-calculated-in-game-review)
- [COMMUNITY] For the same moves, the estimate goes up when the opponent is rated higher. If no Elo tags are present, your own rating is used. Users say the estimates run high, for example a deliberately bad game estimated at 2300 — [forum: how is game rating calculated](https://www.chess.com/forum/view/general/how-is-game-rating-calculated-in-game-review); [forum: rating in game review](https://www.chess.com/forum/view/general/how-does-chess-com-calculate-your-rating-in-game-review)
- [COMMUNITY] A user reported 48% accuracy on Lichess and 69.7% on chess.com for the same game, so the scales are not comparable — [Lichess forum](https://lichess.org/forum/lichess-feedback/accuracy-seems-low-compared-to-graph-game-domination) (via search snippet)

### Inferences
- Clone approach for accuracy: use the Lichess per-move formula (Q3). To get something closer to chess.com's higher numbers, feed it rating-aware expected points instead of the fixed Lichess curve, or apply a gentler exponential.
- Clone approach for Game Rating: for each rating bucket R, fit the expected average accuracy or EP loss from a large game corpus (for example the Lichess DB). Invert to find the R whose expected loss matches the player's observed loss, then shrink toward the known ratings of the player and opponent (Bayesian prior). This would reproduce the opponent-rating effect users observe.

### Gaps
- No published CAPS2 formula or Game Rating formula. The official text is one sentence.

## Q3. Lichess approach: exact formulas

### Takeaway
All of this is open source. The win% sigmoid uses k = 0.00368208 with cp clamped to ±1000. Per-move accuracy is a fitted exponential of the drop in win%. Game accuracy is the average of a volatility-weighted mean and a harmonic mean. Judgement thresholds are drops in winning chances (on a [-1,1] scale) of 0.1, 0.2 and 0.3.

### Cited Findings
- [OFFICIAL source] scalachess `eval.scala`: `winningChances(cp) = 2/(1+exp(-0.00368208*cp)) - 1`, clamped to [-1,1]. cp is ceiled to ±1000 (`Cp.CEILING`). `WinPercent = 50 + 50*winningChances`. Mate for the side → +1000cp (100%); getting mated (including mate-in-0) → -1000cp (0%) — [scalachess eval.scala](https://raw.githubusercontent.com/lichess-org/scalachess/master/core/src/main/scala/eval.scala)
- Equivalent form: Win% = 100/(1+exp(-0.00368208·cp)) — [Lichess blog (python-chess)](https://lichess.org/@/JoaoTx/blog/exploring-the-python-chess-module/P0nb4FEs) (via snippet)
- [OFFICIAL source] Per-move accuracy, in lila `AccuracyPercent.scala`. If winAfter >= winBefore (from the mover's point of view), accuracy = 100. Otherwise `103.1668100711649*exp(-0.04354415386753951*(winBefore-winAfter)) - 3.166924740191411 + 1`, clamped to [0,100]. The +1 is an "uncertainty bonus" — [lila AccuracyPercent.scala](https://raw.githubusercontent.com/lichess-org/lila/master/modules/analyse/src/main/AccuracyPercent.scala)
- [OFFICIAL source] Game accuracy, same file:
  - `windowSize = clamp((positions-1)/10, 2, 8)`.
  - The windows are (windowSize-2) copies of the first window, followed by all sliding windows of the win% list.
  - Each window's weight = stddev(win%) clamped to [0.5, 12].
  - Moves alternate color by parity.
  - Per color: `accuracy = (weightedMean(acc, weights) + harmonicMean(acc)) / 2`.
  - Phase accuracy: the same function run on the opening, middlegame and endgame slices, split at `div.middle` and `div.end` plies.
  - [same](https://raw.githubusercontent.com/lichess-org/lila/master/modules/analyse/src/main/AccuracyPercent.scala)
- [OFFICIAL source] Judgements, lila `Advice.scala`. delta = loss in winningChances (scale [-1,1], mover's POV). delta >= 0.3 → Blunder, >= 0.2 → Mistake, >= 0.1 → Inaccuracy. On the 0–100 Win% scale these are drops of 15, 10 and 5 points. Mate rules:
  - Allowing a forced mate (MateCreated): Inaccuracy if the previous cp was < -999, Mistake if < -700, else Blunder.
  - Losing a forced mate (MateLost): Inaccuracy if the current cp is > 999, Mistake if > 700, else Blunder.
  - MateDelayed: no judgement.
  - [lila Advice.scala](https://raw.githubusercontent.com/lichess-org/lila/master/modules/tree/src/main/Advice.scala)
- [COMMUNITY] k is a fitted parameter. Fitting to GM games gives k≈0.007545, so the Lichess curve underestimates GM winning chances in classical games — [Chess Engine Lab](https://chessenginelab.substack.com/p/expected-score-of-grandmasters?open=false) (via snippet)

### Inferences
- A "rating-aware expected points" curve, close to chess.com's approach, can be built by fitting k per rating bucket on the Lichess database, in the same way as the GM fit above.

### Gaps
- I could not open the lichess.org/page/accuracy prose page (HTTP 403). The source code above is authoritative anyway.

## Q4. Open-source clones: Brilliant (sacrifice) and Great (only-move) algorithms

### Takeaway
**Chesskit** uses win% and multi-PV: "Splendid" means a sacrifice detected by material bookkeeping along the PV, and "Perfect" means the move changed the outcome or was the only good move (more than 10 win% ahead of the second-best line). **freechess/WintrChess** uses cp-loss thresholds that scale quadratically with the previous eval: Brilliant means a hanging-piece sacrifice that no viable capture can punish, and Great means the best move that punishes a blunder when the top two lines differ by at least 150cp.

### Cited Findings — Chesskit (GuillaumeSD/Chesskit, `moveClassification.ts`)
- [OFFICIAL source] Order of checks: Opening (piece-placement FEN found in the openings DB) → Forced (the previous position had only one legal line) → Splendid → Perfect → Best (played move == engine best) → fallback by win% drop — [moveClassification.ts](https://github.com/GuillaumeSD/Chesskit/blob/main/src/lib/engine/helpers/moveClassification.ts)
- [OFFICIAL source] Fallback, where diff = mover's change in win%: < -20 Blunder; < -10 Mistake; < -5 Inaccuracy; < -2 Okay; otherwise Excellent — [same](https://github.com/GuillaumeSD/Chesskit/blob/main/src/lib/engine/helpers/moveClassification.ts)
- [OFFICIAL source] **Splendid (Brilliant)** requires all of:
  - an alternative line exists (the first multi-PV line whose first move ≠ the played move);
  - diff >= -2;
  - `getIsPieceSacrifice` is true;
  - NOT (the mover is losing after the move, i.e. win% < 50 for that side) and NOT (the alternative line was already > 97% winning).
  - [same](https://github.com/GuillaumeSD/Chesskit/blob/main/src/lib/engine/helpers/moveClassification.ts)
- [OFFICIAL source] **Perfect (Great)** requires all of:
  - an alternative line exists;
  - diff >= -2;
  - not a simple recapture;
  - the same losing/already-winning exclusions as Splendid;
  - and either (a) the outcome changed: diff > 10 and win% crossed 50 in either direction, or (b) it was the only good move: (win% after the move − win% of the alternative line) × sign > 10.
  - [same](https://github.com/GuillaumeSD/Chesskit/blob/main/src/lib/engine/helpers/moveClassification.ts)
- [OFFICIAL source] `getIsPieceSacrifice(fen, playedMove, bestPV)`:
  1. Sequence = played move + PV, trimmed to an even length.
  2. Play the sequence, logging the piece type captured by each side. One quiet move is tolerated; a second consecutive quiet move stops the scan.
  3. Cancel matching piece types between the two sides.
  4. If only pawns remain and the counts differ by at most 1, it is not a sacrifice.
  5. Otherwise it is a sacrifice when the material difference (values P1 N3 B3 R5 Q9 K0) from the mover's POV went down across the sequence.
  - `isSimplePieceRecapture`: the two moves land on the same square and a piece stood there (a capture followed by a recapture).
  - [Chesskit chess.ts](https://raw.githubusercontent.com/GuillaumeSD/Chesskit/main/src/lib/chess.ts)

### Cited Findings — freechess (WintrCat/freechess; precursor of WintrChess)
- [OFFICIAL source] Eval loss = min(drop vs the previous best line, drop vs the cutoff eval, drop vs the played-line eval), all from the mover's POV. If there is no second-best line, the move is FORCED. If played == top move, it is BEST — [analysis.ts](https://github.com/WintrCat/freechess/blob/master/src/lib/analysis.ts)
- [OFFICIAL source] cp-loss thresholds as a function of the previous eval `e`, clamped at a minimum of 0:
  - BEST: `0.0001e² + 0.0236e − 3.7143`
  - EXCELLENT: `0.0002e² + 0.1231e + 27.5455`
  - GOOD: `0.0002e² + 0.2643e + 60.5455`
  - INACCURACY: `0.0002e² + 0.3624e + 108.0909`
  - MISTAKE: `0.0003e² + 0.4027e + 225.8182`
  - anything above that is BLUNDER.
  - [classification.ts](https://raw.githubusercontent.com/WintrCat/freechess/master/src/lib/classification.ts)
- [OFFICIAL source] Mate transitions:
  - cp → mate against the mover: abs mate distance >= -2 → BLUNDER, >= -5 → MISTAKE, else INACCURACY.
  - mate → cp: the result is >= 400 → GOOD, >= 150 → INACCURACY, >= -100 → MISTAKE, else BLUNDER.
  - Blunder overrides: becomes GOOD if the eval is still >= +600, or if the position was already <= -600.
  - [analysis.ts](https://github.com/WintrCat/freechess/blob/master/src/lib/analysis.ts)
- [OFFICIAL source] **Brilliant** conditions:
  - The move is already BEST, the mover is not losing (eval >= 0), and the move is not winning anyway (second line >= 700cp, or both lines are mates are excluded).
  - It is not a promotion and the previous position was not in check.
  - Candidate sacrifices: for each of the mover's non-king, non-pawn pieces worth more than the piece just captured, check `isPieceHanging`.
  - For each hanging piece, test every enemy capture. A capture is "viable" unless the capturer is pinned in a way that loses equal or greater material. For captured pieces below a rook, a capture that allows mate-in-1 is also not viable.
  - If no capture is viable, downgrade to BEST.
  - [analysis.ts](https://github.com/WintrCat/freechess/blob/master/src/lib/analysis.ts)
- [OFFICIAL source] **Great** conditions: no mates involved, not Brilliant, the previous (opponent) move was a BLUNDER, the gap between the top two engine lines is >= 150cp, and the moved piece's destination square is not hanging — [same](https://github.com/WintrCat/freechess/blob/master/src/lib/analysis.ts)
- [OFFICIAL source] Book: a FEN match in `openings.json`; unclassified moves default to BOOK. Accuracy = mean of per-move class values × 100, with blunder 0, mistake 0.2, inaccuracy 0.4, good 0.65, excellent 0.9, and best/great/brilliant/book/forced 1 — [analysis.ts](https://github.com/WintrCat/freechess/blob/master/src/lib/analysis.ts); [classification.ts](https://raw.githubusercontent.com/WintrCat/freechess/master/src/lib/classification.ts)

### Inferences
- Recommended hybrid for a clone:
  - Use multi-PV 2–3 at a fixed depth or node count.
  - Classify basic moves by drop in win% or expected points, using the chess.com EP bands.
  - Detect Brilliant with Chesskit's PV material bookkeeping, plus freechess's hanging-piece and viable-capture check to cut false positives. Add the official gates: not losing after the move, and not already completely winning.
  - Detect Great as "only good move" (best minus second-best > ~10 win%), or "outcome-changing" (win% crosses a band, losing→equal or equal→winning), or "punishes a blunder".
  - Scale the gates by rating to mirror chess.com's leniency toward new players.
- WintrChess (the successor to freechess) may use revised logic. I did not inspect its repo.

### Gaps
- Not inspected: WintrChess (new repo), En Croissant, and the other "chess-analysis" repos (hit the tool-call budget). En Croissant is believed to show Lichess-style annotations, but I did not verify this.
- The internals of freechess `isPieceHanging` were not retrieved.

## Q5. Account-level insights: chess.com Insights, Lichess Insights, Aimchess, Chessigma

### Takeaway
Chess.com Insights (Diamond membership) covers Games, Openings, Tactics, Moves, Calendar and Geography, with peer and past-period comparisons. Lichess Insights is a pivot tool: about 24 dimensions × metrics such as accuracy, ACPL, win chances and time. Aimchess gives a 6-category score compared with peers. Chessigma markets a "Chess DNA" report with 250+ metrics.

### Cited Findings
- [OFFICIAL] Chess.com Insights requires **Diamond** membership. Insights are visible to all members by default, with an option to restrict them to "only you". Sections:
  - **Games Overview:** games over time, average accuracy over time, accuracy by move number, results by opponent rating. Tabs compare you with similar players and with your past performance.
  - **Game Results:** wins and losses by timeout, mate, resignation or abandonment; draws by agreement, repetition, stalemate, insufficient material, timeout vs insufficient material, or the 50-move rule.
  - **Game Shapes:** groups games by the shape of the eval graph.
  - **Game Phases:** the percentage of games ending in each phase, accuracy per phase, and results per phase.
  - **Openings:** performance (results and accuracy) for the top 10 openings with each color; Mastery (the average number of book moves before leaving theory).
  - **Tactics:** forks, pins and mates found vs missed; pieces left hanging by you and by opponents.
  - **Moves:** move-quality percentages (brilliant, best, great and so on) over time; per piece, how often you move it and your accuracy with it; castling phase vs results.
  - **Calendar:** games, accuracy and results by time of day and day of week (in the profile time zone).
  - **Geography:** where opponents are from.
  - **Requirements:** a game counts if it has at least 10 moves, is standard chess, is not aborted, is not against a computer, and at least one player has Insights.
  - [chess.com help: What is Insights](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- [OFFICIAL] Example from the launch post: a player's accuracy dropped from 93.3 to 78.6 in the middlegame — [Chess.com Releases Insights](https://www.chess.com/news/view/chesscom-releases-new-insights-feature) (via snippet)
- [OFFICIAL] July 2026: "Advanced stats", including all brilliant moves in one place — [July 2026 update](https://www.chess.com/article/view/chesscom-update-july-2026); [announcing advanced stats](https://www.chess.com/news/view/announcing-advanced-stats)
- [OFFICIAL source] Lichess Insights dimensions: Date (period), Date, Variant, Game phase, Game result, Termination, Color, Opening family, Opening variation, Opponent strength, Piece moved, Move time, My castling side, Opponent castling side, Queen trade, Material imbalance, Move blur, Time variance, Centipawn loss, Evaluation, Accuracy, Winning chances, Time pressure, Game source — [lila InsightDimension.scala](https://raw.githubusercontent.com/lichess-org/lila/master/modules/insight/src/main/InsightDimension.scala)
- [COMMUNITY] Aimchess analyzes recent games (about 40 per report on the free plan) and scores **six categories**: openings, tactics, endgames, converting advantages, resourcefulness, and time management, each compared with similarly rated players. The official site lists the free plan as 3 reports of 40 games each, and Premium ($7.99/mo) as up to 1,000 games. Ownership claims conflict: Play Magnus Group in 2021, then Chess.com, vs a claim of Lichess. The first is more plausible, but I did not verify it — [U Regina blog review](https://edusites.uregina.ca/kaelinkrukoff/?p=94); [aimchess.com](https://aimchess.com); [Play Magnus Group: Aimchess](https://playmagnusgroup.com/brands/aimchess)
- [COMMUNITY/vendor marketing] Chessigma "SuperCoach": a "Chess DNA" report on 1,000 of your Chess.com games with 250+ metrics, pitched as a replacement for Chess.com Diamond plus Aimchess Premium. Pricing is $14/month for 3 months, then $19/month. There is no independent review — [chessigma.com/supercoach](https://chessigma.com/supercoach)

### Inferences
- A minimum viable insights layer for a clone:
  - Store per-move rows: game_id, ply, phase, piece, SAN, classification, cp/win% before and after, accuracy, clock remaining, time spent, opening ECO/name, opponent rating, tactic motif tags.
  - Aggregate by phase, opening, piece, time of day, clock bucket (time pressure), opponent strength, and result/termination.
  - Add peer comparisons by rating bucket.
- Tactic tags (fork, pin, hanging, mate found vs missed) can be computed with python-chess or chess.js heuristics on the PV at Miss and Blunder moments.

### Gaps
- Lichess Insights metric list: I fetched only the dimensions file, not the metrics file (`InsightMetric.scala`). From the dimension list, the metrics likely include ACPL, accuracy, win chances, move time, material, blur and result rates, but I did not verify this.
- I did not open the Lichess Insights blog (HTTP 403).
- Chessigma's per-game Game Review clone details and its classification logic were not found.
