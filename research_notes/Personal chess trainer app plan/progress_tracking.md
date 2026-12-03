# Progress Tracking and Deliberate-Practice Methods for Chess Self-Improvement

Note on sources: several Lichess blog pages returned HTTP 403 to the fetcher, so some Lichess claims come from search snippets, not full-page reads. Product claims come mostly from vendors' own pages (self-reported). Research date: 2026-11-23.

## 1. Metrics used by existing tools (Aimchess, chess.com Insights, Lichess Insights, Chessigma, ChessTempo, Chessable)

### Takeaway
Existing tools converge on: accuracy (overall, by phase, by move number, by piece), opening performance and book-depth, tactic found/missed by motif, hanging pieces, time management, conversion of winning positions ("advantage capitalization"), defense ("resourcefulness"), results by color/opponent rating/time of day, and per-theme puzzle ratings. None tracks attacking-style metrics (initiative, sacrifice success) directly. That gap is the opening for a new app.

### Cited Findings
**Aimchess**
- Six core metrics, each compared against players of the same rating: Tactics, Endgame, Advantage capitalization, Resourcefulness, Time management, Opening performance — [Aimchess](https://aimchess.com)
- Trainers: Advantage Capitalization Trainer (replay won positions you previously lost), Opening Improver (fix frequent opening mistakes), Visualization, Blunder Preventer (judge whether a move is fine or a blunder), 360 Trainer, Intuition Trainer (spot the mistake in a move sequence), Tactics, Retry Mistakes (better move in positions from your own games), Endgame, Defender (defend complex positions), Time Trainer (when to calculate vs play a good-enough move), Blindfold Tactics, Checkmate Patterns flashcards — [Aimchess](https://aimchess.com)
- Free tier: weekly personalized study plan, one daily training session, one daily warm-up, one 40-game report per month. Premium $7.99/mo or $57.99/yr: unlimited reports, last 1,000 games, coach sharing, multi-account tracking (Chess.com, Lichess, Chess24) — [Aimchess](https://aimchess.com)
- Tactics puzzles adapt to show more of the puzzle types you struggle with — [Aimchess review, chess.com blog](https://www.chess.com/blog/SheldonOfOsaka/aimchess-a-review)
- A reviewer said the daily plan "forces us to practice areas of our game that we might otherwise avoid" — [chess.com blog review](https://www.chess.com/blog/SheldonOfOsaka/aimchess-a-review)

**Chess.com Insights** (from the official support page)
- Games: games over time, average accuracy over time, accuracy by move number, results by opponent rating, "Similar Players" comparison, "Past Performance" period-vs-period comparison — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Results broken down by how games end: win/loss by timeout, checkmate, resignation, abandonment; draws by agreement, repetition, stalemate, insufficient material, 50-move rule — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- "Game Shapes" (games grouped by shape, with results and accuracy) — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Game Phases: % of games ending in each phase, accuracy per phase, results by ending phase — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Openings: performance in 10 most-played openings per color; "Mastery" = average number of book moves made before leaving book — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Tactics: found vs missed forks, pins, mates; pieces you and opponent left hanging — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Moves: move-quality classification breakdown over time (brilliant/best/great/etc.), per-piece move frequency and accuracy, castling timing (opening/middlegame/endgame/never) with results — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Calendar: games, accuracy, results by time of day and day of week — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)
- Game Review: accuracy, move classifications, key moments, coach explanations, retry opportunities; retrying yields an adjusted accuracy score; links to relevant puzzles/lessons. Free users get one review/day — [Chess.com Support](https://support.chess.com/en/articles/8584089); [Chess.com News](https://www.chess.com/news/view/new-game-review)
- Users complain retry mode forces stepping through "key moments" rather than freely retrying only blunders/mistakes — [Chess.com forum](https://www.chess.com/forum/view/site-feedback/why-the-new-game-review-retry-button-is-a-puzzle-and-why-that-is-bad) (anecdotal)

**Lichess Insights**
- Structure: pick a metric, a dimension, optional filters. Indexes move times, phase detection (opening/middlegame/endgame), material imbalance, rating gain — [Lichess blog (snippet)](https://lichess.org/blog/VmZbaigAABACtXQC/chess-insights)
- Dimensions include material imbalance (piece values 1/3/3/5/9) and queen trade (whether queens came off before endgame) — [Lichess blog (snippet)](https://lichess.org/blog/VmZbaigAABACtXQC/chess-insights)
- "Luck" metric: how often your opponent fails to punish your blunders (100% = they miss all) — [Lichess blog (snippet)](https://lichess.org/blog/VmZbaigAABACtXQC/chess-insights)
- Lichess Accuracy metric is defined on its own page (win-probability based) — [Lichess Accuracy](https://www.lichess.org/page/accuracy)
- Puzzle Dashboard: "Improvement Areas" (worst themes) and "Strengths" (best themes) with per-theme performance rating and solve %, selectable time window, replay of failed puzzles; radar chart caps at 9 themes; does not show puzzle length — [Lichess blog](https://lichess.org/blog/YAMFfhUAAGjN49-C/some-puzzling-analysis); [Lichess forum](https://lichess.org/forum/general-chess-discussion/puzzle-dashboard-2); [Lichess forum](https://lichess.org/forum/lichess-feedback/puzzles-dashboard-does-not-include-puzzle-length)

**Chessigma** (self-reported)
- Free browser review with Stockfish 17 (WASM), move grades brilliant→blunder, turning points, eval graph, Elo and accuracy estimates, multiple profiles; "Blunder Shield"/"Blunder Training" drills from your blunder positions; Conversion Trainer; annual "Chess Wrapped" report; bulk analysis on roadmap — [Chessigma Play Store](https://play.google.com/store/apps/details?id=com.chessigma.app); [Chessigma blog](https://www.chessigma.com/blog/how-chessigma-analysis-works); [Chessigma Wrapped](https://www.chessigma.com/blog/chess-wrapped-2025)

**ChessTempo / Chessable**
- ChessTempo: custom spaced-repetition sets targeting a motif (pin, fork, discovered attack), sets that repeat missed problems, mobile SRS prioritizes problems you keep failing; quizzes main line plus subvariations — [ChessTempo app listing](https://apps.apple.com/app/id1441878094); [Lichess user blog (snippet)](https://lichess.org/@/zig_zag_zug_zwang/blog/a-data-driven-approach-to-chess-improvement-part-1-srs--woodpecker-method/i2k8ZqAn)
- Chessable MoveTrainer quizzes at "longer and longer intervals" (SRS) — [Chessable app listing](https://apps.apple.com/us/app/chessable/id1523279049); [Andy Matuschak notes](https://notes.andymatuschak.org/zDr94hP6bG3jJYrdYy8B5hx)

### Inferences
- Exhaustive candidate metric list for the app (derived from the above plus gaps):
  - **Results/rating:** rating per time control and color; performance vs opponent-rating buckets; results by termination type (flagged, mated, resigned); results by time of day/day of week; tilt detection (results after a loss, session length).
  - **Accuracy:** overall, per phase, per move number, per piece; accuracy trend vs similar-rated players; move-classification counts per game (blunders/mistakes/inaccuracies per 40 moves).
  - **Openings:** win/draw/loss per opening per color; book depth (move where you left repertoire); deviation point vs your prepared repertoire (who deviated, you or opponent); eval at move 15; time spent in opening.
  - **Tactics:** found vs missed by motif (fork, pin, skewer, discovered attack, back-rank, mate-in-N); hanging-piece rate (yours and opponent's unpunished); "Luck" (opponent missed your blunder) and its inverse (you missed opponent's blunder); per-theme puzzle rating and solve rate; solve time.
  - **Time management:** avg time per move per phase; time left at move 20/30/40; blunder rate when under X% of clock; flag losses in winning positions; "fast-move blunders" (moves under N seconds that dropped eval); over-thinking on obvious/forced moves.
  - **Conversion/defense:** % of games won from +2 or better (Aimchess "advantage capitalization"); % saved from -2 or worse ("resourcefulness"/comeback rate); max eval reached vs result; endgame result by type.
  - **Training activity:** puzzles solved, SRS cards due/cleared, games reviewed within 24 h, study minutes by category.
- Comparing to same-rated peers (Aimchess, chess.com "Similar Players") is a common pattern and gives context to raw numbers.

### Gaps
- Could not read the full Lichess Insights blog (403); full list of Lichess metrics/dimensions not verified.
- Chessable interval lengths and ChessTempo rating formula not found.
- Aimchess's exact formulas for "advantage capitalization" and "resourcefulness" thresholds not published on its homepage.

## 2. Evidence on what improves chess skill

### Takeaway
Hours of solitary "serious study" are the best-documented predictor of chess rating, but explain only about a third of variance; spacing and retrieval practice are strongly supported in general learning science; evidence that puzzles or game review causally raise rating is mostly correlational or vendor-reported. Woodpecker has anecdotal and one vendor dataset (+35 Elo) behind it.

### Cited Findings
- Charness et al. (2005): total hours of serious (solitary) study was the strongest predictor of rating; for older players only serious study hours predicted current rating — [Burgoyne et al. 2019 (PDF)](https://englelab.gatech.edu/articles/2019/Burgoyne_et_al_2019_AJP.pdf)
- Burgoyne et al. (2019) reanalysis supported serious study's role but not the claim that formal instruction makes serious study more effective — [Burgoyne et al. 2019 (PDF)](https://hhs.purdue.edu/skill-learning-and-performance-lab/wp-content/uploads/sites/43/2024/08/Burgoyne-ImpactDomainSpecificExperience-2019.pdf)
- Campitelli & Gobet (2008), 104 players: strong correlation between skill and practice hours, but large individual differences in hours needed (limits of the deliberate practice framework) — [core.ac.uk](https://core.ac.uk/download/334073.pdf)
- Meta-analytic framing: deliberate practice explained about 34% of reliable variance in chess performance, "necessary but not sufficient" — [LSE Research Online](https://researchonline.lse.ac.uk/id/eprint/102854)
- Earlier serious starting age correlates with rating even after controlling for hours (Gobet & Campitelli 2007) — [core.ac.uk](https://core.ac.uk/download/333345.pdf)
- Moxley et al. (2012): skill differences already visible in first move considered, but all levels improved their choice with more thinking on complex positions; first-move quality explained 7.8% and final-move quality 15.2% of skill variance (secondary summary) — [Springer, Psych Research 2023](https://link.springer.com/content/pdf/10.1007/s00426-023-01823-x.pdf); [Weill Cornell record](https://vivo.weill.cornell.edu/display/pubid22541584)
- Spaced vs massed retrieval practice meta-analysis (29 studies): g = 0.74; no significant difference between expanding and uniform spacing (g = 0.034) — [Educational Psychology Review via Springer](https://link.springer.com/10.1007/s10648-021-09595-9) (figure from search summary; verify)
- Distributed practice effect sizes elsewhere: d = 0.85 (Donoghue & Hattie 2021), d = 0.54 classroom, g = 0.28 mathematics — [Springer](https://link.springer.com/10.1007/s10648-020-09572-8); [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC12189222/); [Cepeda et al. 2006](https://www.evullab.org/pdf/CepedaPashlerVulWixtedRohrer-PB-2006.pdf)
- **Woodpecker Method** (Smith & Tikkanen): repeat the same puzzle set in cycles, each roughly half the time of the previous, ending with the whole set in one day; goal is pattern recognition. Tikkanen reportedly scored three GM norms in seven weeks after it — [Zwischenzug](https://zwischenzug.substack.com/p/the-woodpecker-method)
- Example user log: cycle 1 = 1,033 min at 88.9% accuracy; cycle 2 = 663 min at 93.7% — [Chess Chatter substack](https://chesschatter.substack.com/p/135-hours-of-the-woodpecker-method)
- Critiques: fast progression implies memorization; uses shrinking intervals, opposite of SRS — [Zwischenzug revisited](https://zwischenzug.substack.com/p/the-woodpecker-method-revisited)
- Disco Chess dataset: 1,952 users, 431,899 puzzle attempts, 60,081 rated games, reported +35 Elo from Woodpecker training, with effects lagging 3–5 weeks; vendor-published, not peer reviewed — [Lichess blog by DiscoChessApp](https://lichess.org/@/DiscoChessApp/blog/woodpecker-method-training-431000-puzzles-60000-rated-games-and-35-elo/yrWsFF1N)
- Puzzle rating correlates with game rating, but this cannot show causation — [Lichess blog "Do puzzles matter"](https://lichess.org/@/ggSayItBack/blog/do-puzzles-matter-a-data-analysis/twAyjQDX)
- Marchesich & Tamburini (2024) reported blindfold tactics training induced objective changes in playing performance (sample/methods not verified) — [Chessable blog](https://www.chess.com/blog/Chessable/blindfold-chess-tactics-project)
- **Heisman "Real Chess" vs "Hope Chess":** for each candidate move, ask what checks, captures, and threats the opponent could reply with and how you'd answer (Real Chess); Hope Chess = moving without checking forcing replies — [Heisman, chess.com blog](https://www.chess.com/blog/danheisman/spotting-and-avoiding-tactics); [chess.com article](https://www.chess.com/article/view/passive-vs-basic-hope-chess)
- Heisman: players progress from coin-flip to Hope Chess to Real Chess, and some never get there because it is tedious; safety checking needs more than tactical vision — [chess.com forum](https://www.chess.com/clubs/forum/view/the-secret-of-real-chess-by-dan-heisman); [Heisman blog](https://www.chess.com/blog/danheisman/checking-for-safety-requires-more-than-using-tactical-vision)
- Hope chess does not cause every blunder, but makes blunders very likely — [Lichess blog](https://lichess.org/@/TomEaton/blog/hope-chess/SxRLomNz)

### Inferences
- Log study time by category ("serious study" vs casual play) since serious study is the best-supported predictor; but don't promise hours alone guarantee rating.
- Use SRS (growing intervals) for missed positions; Woodpecker-style cycles are a reasonable optional mode, but warn about memorization; consider rotating fresh puzzles per cycle.
- Train thought process: an in-app "blunder check" prompt (checks/captures/threats) before submitting moves in slow-mode puzzles; track how often blunders came from moves played quickly or without a safety check.
- Combine puzzles (pattern breadth) with own-game review (targets positions you actually reach).
- Delayed effect (3–5 weeks claimed) means dashboards should show rolling trends, not daily rating swings.

### Gaps
- No peer-reviewed study directly comparing puzzles vs own-game review vs opening study for rating gain.
- No controlled study of Woodpecker vs SRS for chess.
- Original Charness 2005 / Moxley 2012 papers not read directly; figures from secondary sources.

## 3. Gamification and habit features (and pitfalls)

### Takeaway
Streaks, daily plans, and peer comparison drive engagement, but evidence shows broken streaks raise churn and streaks can replace the real goal (learning). Design for learning outcomes, with forgiving streaks.

### Cited Findings
- Silverman et al. (2023, J. Consumer Research): people value extending a streak over the activity itself; breaking a streak makes users more likely to quit (secondhand summary) — [The Decision Lab](https://thedecisionlab.com/insights/consumer-insights/streak-creep-the-perils-of-too-much-gamification)
- Duolingo qualitative study (15 interviews + forum posts): "gamification misuse"; users felt gamification became "another chore" — [Mogavi et al. 2022, arXiv](https://arxiv.org/pdf/2203.16175)
- Too many streaks dilute meaning and shift motivation from intrinsic to extrinsic — [The Decision Lab](https://thedecisionlab.com/insights/consumer-insights/streak-creep-the-perils-of-too-much-gamification)
- Consultant claim: streaks shift users to loss avoidance around day 30; suggests capped streaks (e.g., 7-day) — [Yu-kai Chou](https://yukaichou.com/gamification-analysis/streak-design-gamification-motivation-burnout/) (opinion; citation mismatch noted)
- Aimchess uses weekly plan + daily session + daily warm-up — [Aimchess](https://aimchess.com)

### Inferences
- Use streak freezes/weekly goals instead of strict daily streaks; reward quality (e.g., SRS cards cleared, games reviewed) not just minutes or puzzle counts.
- Avoid XP for fast puzzle solving, which can encourage Hope-Chess-style guessing; reward accuracy at slow solving.
- Show "skill" metrics (conversion rate, blunders per game) as the real progress bar.

### Gaps
- No chess-specific research on gamification effects found.

## 4. Ideas specific to aggressive/attacking play

### Takeaway
No surveyed tool tracks attacking-style metrics. Coaching advice says attacks start after building advantages (time, space, targets) and sacrifices become sound once pieces aim at the king; app metrics would need to be custom-built from engine + position features.

### Cited Findings
- Attack preparation: gain time, space, targets, bring pieces to enemy king while keeping own king safe — [World Chess](https://shop.worldchess.com/blogs/news/how-to-attack-in-chess)
- Sacrifices become sound once pieces are already aimed at the king — [chess.com blog](https://www.chess.com/blog/ppandachess/sacrificing-a-piece-to-weaken-the-king-a-masterclass-in-attack)
- Study attacking masters (Tal sacrifices, Kasparov initiative/exchange sacs, Polgar king hunts); attacking puzzles and goal-oriented training games — [World Chess](https://shop.worldchess.com/blogs/news/how-to-attack-in-chess)
- Curriculum structure by king position: uncastled king, same-side castling, opposite-side castling, central attacks — [Chess.com Lessons](https://www.chess.com/lessons/basic-attacking-plans)
- Books: Müller *How to Attack* (typical attacking structures), Neishtadt *Attacking the King*, Crouch *Attacking Technique*, Prusikin *Attacking Strategies for Club Players* — [ChessBase review](https://en.chessbase.com/newsroom/post/karsten-mueller-how-to-attack-review?page=0); [Lichess review](https://lichess.org/@/Minckwitz/blog/review-attacking-strategies-for-club-players-by-michael-prusikin/JePUiy5E)
- Chess.com Insights already tracks castling timing with results and mate found/missed — [Chess.com Support](https://support.chess.com/en/articles/8708925-what-is-insights-on-chess-com)

### Inferences (proposed custom metrics, no source tracks these)
- **Sacrifice success rate:** moves that drop material (by static count) while engine eval stays ≥ prior or game won; split sound (eval held) vs speculative (eval dropped but won) vs failed.
- **Gambit outcomes:** W/D/L and eval at move 15 for gambit lines played, vs non-gambit openings.
- **King-attack conversion:** games where you had pieces/pawns near enemy king and eval +2 → % mated or won.
- **Initiative proxy:** share of moves that are checks/captures/threats; number of consecutive forcing moves; opponent's forced-reply ratio.
- **Opposite-side castling record:** results when kings castled on opposite wings.
- **Missed mates / missed attacking wins:** your own mate-in-N misses as targeted SRS puzzles.
- **Over-pressing cost:** games lost from winning eval after an unsound sac (balances aggression with risk).
- **Attack themes puzzle rating:** per-theme rating on kingside attack, sacrifice, attraction, deflection, mate patterns.

### Gaps
- No evidence base on whether attacking-style training improves rating more than balanced training.
- Definitions of "initiative" for automated detection are not standardized; would require testing.

## 5. Personalized training loops

### Takeaway
Retry-your-own-mistakes is now standard (Aimchess Retry Mistakes, chess.com Game Review retries, Chessigma Blunder Training, Lichess replay failed puzzles); the opportunity is to add spacing over time and weakness-weighted daily plans.

### Cited Findings
- Aimchess "Retry Mistakes" and Advantage Capitalization Trainer use positions from your own games — [Aimchess](https://aimchess.com)
- Chess.com Game Review retry produces adjusted accuracy; links relevant puzzles — [Chess.com News](https://www.chess.com/news/view/new-game-review)
- Chessigma Blunder Training drills from your blunder positions; Conversion Trainer — [Chessigma Play Store](https://play.google.com/store/apps/details?id=com.chessigma.app)
- Lichess Puzzle Dashboard lets you replay failed puzzles and see weakest themes — [Lichess blog](https://lichess.org/blog/YAMFfhUAAGjN49-C/some-puzzling-analysis)
- ChessTempo SRS sets prioritize problems you keep failing — [ChessTempo app listing](https://apps.apple.com/app/id1441878094)
- Spaced retrieval beats massed retrieval (g = 0.74) — [Springer](https://link.springer.com/10.1007/s10648-021-09595-9)

### Inferences
- Loop: import games → engine flags mistakes (eval swing threshold) → auto-tag motif/phase/time-left → turn into puzzles → SRS schedule (1d, 3d, 7d, 21d...) → re-test → daily plan weighted by weakest metrics (e.g., 40% own-mistakes SRS, 30% weakest puzzle theme, 20% attacking themes, 10% endgame/conversion).
- Track "fixed mistakes" (retest pass rate) and whether the same motif recurs in later games: the key outcome metric.

### Gaps
- No published data on retention rates for own-game puzzles vs generic puzzles.
