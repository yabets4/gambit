# Opening Repertoire Trainers: Teaching Mechanics (research notes, Nov 2026)

Note on sourcing: most product facts come from vendor pages and app-store listings fetched in Nov 2026. Several key pages could not be fetched: Chesstempo returned 403, the Chessbook wiki returned 522, a Lichess blog returned 403, and the Chessreps compare page returned 404. Items marked "[background, unverified]" come from the researcher's prior knowledge, not from a page fetched for this report. Verify them before relying on them.

## 1. How does chessreps.com work?

### Takeaway
Chessreps is course-based, not a build-your-own repertoire tool. Authors (GMs, the community and Chessreps itself) write lines. Chessreps uses Lichess move frequencies to find gaps that need covering: any opponent reply played in at least 1% of games. Each *line* is scheduled with FSRS. Six modes (Learn, Practice, Drill, Time Trials, Puzzles, Arena) add game-like variety on top of the SRS.

### Cited Findings
- Core loop: you play the moves yourself, the course replies with "a move real opponents play", and an author note explains the position before your next move — [Chessreps About](https://www.chessreps.com/about)
- Content: 60+ courses by titled players (named GMs include Wei Yi, Esipenko, Gelfand and Mitrabha Guha), plus Chessreps' own courses and community courses built with a course creator. The authors choose the lines and write the notes. The page describes no separate "personal repertoire" builder — [Chessreps About](https://www.chessreps.com/about)
- **Handling "all possible lines" (coverage model):** at each opponent-to-move position, Chessreps looks up the replies Lichess players chose. Any reply played in **≥1% of games** counts as a gap until the course answers it. A gap is weighted by how often you would reach that position (reach probability). Answered positions add up to a course **coverage score**, and authors fill the biggest gaps first — [Chessreps About](https://www.chessreps.com/about)
- Rating awareness: the site has a page on "what players choose at each rating". **Arena draws opponent moves from Lichess games near your Arena rating** — [Chessreps About](https://www.chessreps.com/about)
- Six modes — [Chessreps About](https://www.chessreps.com/about):
  - **Learn**: play each line move by move, with notes.
  - **Practice**: replay learned lines without hints. **FSRS schedules each line** to come back just before you would forget it, which makes the line the unit of scheduling.
  - **Drill**: learned lines in random order. A streak ends at the first mistake, and there are leaderboards.
  - **Time Trials**: a 60-second clock that speeds up as you score. Each clean line (no mistake, no hint) adds seconds.
  - **Puzzles**: positions from real Lichess games where the opponent **left your line and blundered**, so you find the punishment.
  - **Arena**: play the opening as a game against Lichess-sampled moves. An engine verdict at the end raises or lowers a per-course rating that starts at 950.
- Explanations: author notes give the idea behind each move and say what to do if the opponent deviates — [Chessreps About](https://www.chessreps.com/about)
- App-store listing: "Powered by real moves from millions of Lichess games" — [App Store](https://apps.apple.com/app/id6744000612)
- Pricing (2026):
  - Free: the first line of every course, playable without an account.
  - Trial: 7 days.
  - Membership: **$34.99/yr on the web**, covering all courses, all modes and the course creator — [Chessreps About](https://www.chessreps.com/about)
  - The iOS in-app yearly plan is listed at **$49.99**, with weekly and monthly options also offered — [App Store via search](https://apps.apple.com/app/id6744000612)
- No independent reviews were found. AlternativeTo lists no user reviews. The testimonials page is self-selected; users mention the London System and "trappy side lines" — [AlternativeTo](https://alternativeto.net/software/chessreps/about/), [Chessreps love page](https://www.chessreps.com/love)
- The public OpenAPI spec exposes only `/api/health`, `/api/agent/openings` and `/api/agent/community-courses`. It has no scheduling or move-tree schema — [OpenAPI](https://www.chessreps.com/api/openapi.json)

### Inferences
- The best idea to reuse is the **coverage score**. Weight each uncovered opponent reply by P(reach position) × P(reply | position, rating band). Prune replies under a threshold, such as 1%. Show "% of your likely games covered".
- Per-line FSRS plus per-mistake feedback is simpler than per-move scheduling. The cost is that you re-drill moves you already know when you replay a whole line.
- Punish-the-deviation puzzles and the Arena opening-to-engine-eval mode go beyond memorisation and help with transfer.

### Gaps
- The exact FSRS parameters, the meaning of "line" when lines share prefixes, and transposition handling are not documented publicly.
- The compare page with the worked coverage example returned 404 at the URL guessed.

## 2. How do comparable tools handle the same things?

### Takeaway
There are two families. **Course-driven** tools (Chessable/MoveTrainer, Chessreps) give you author lines and explanations. **Build-your-own** tools (Chessbook, Listudy, Chesstempo, Chessdriller, En Croissant, Lichess Studies) work from your own PGN/tree, sometimes guided by explorer frequencies. Most schedule per move. Chessreps schedules per line.

### Cited Findings
- **Chessable MoveTrainer** (support now hosted on support.chess.com; Chessable is owned by Chess.com):
  - Each **move** has its own timer, so moves in one line can sit at different levels.
  - Level ladder: L1 4h, L2 1d, L3 3d, L4 1w, L5 2w, L6 1mo, L7 3mo, L8 6mo.
  - A correct answer moves up a level. A mistake resets the move to L1.
  - Source: [Chess.com support](https://support.chess.com/en/articles/10319267-when-will-the-variations-be-ready-for-my-review)
- MoveTrainer interaction is fine-grained: read the commentary for a move, play the move, then replay the whole sequence from the start. Andy Matuschak calls it a digitised book with incremental reading. He argues that move-only input "can't reinforce conceptual knowledge" — [Matuschak notes](https://notes.andymatuschak.org/zDr94hP6bG3jJYrdYy8B5hx)
- **Listudy** (free, AGPL-3.0, github.com/ArneVogel/listudy):
  - Uses the **Leitner system**. "Each move is internally considered like a 'card'."
  - A correct move raises the card's value, so the position comes up less often. A wrong move resets the value to 0.
  - You can upload your own repertoire.
  - Sources: [Listudy blog](https://listudy.org/en/blog/spaced-repetition-for-chess), [AlternativeTo](https://alternativeto.net/software/listudy/about)
- **Chessbook**:
  - Builds a repertoire around "probabilities of the most likely lines".
  - Scores moves with Lichess data **for your rating level**, plus engine evals and master-game stats.
  - SRS asks missed moves again soon and correct ones less often.
  - Imports PGN or Lichess games. Supports multiple repertoires. Links Lichess and Chess.com accounts to find where your recent games **deviated from your repertoire**.
  - Free tier: up to 400 moves. Pro: $7.99/mo or $79.99/yr.
  - Sources: [App Store](https://apps.apple.com/us/app/chessbook/id6466343415), Lichess-blog review (via search snippet, [link](https://en.lichess.org/ublog/B3xp08nE/redirect))
- **Chesstempo opening trainer**:
  - Free with a login. You create and manage your repertoire and train it with SRS.
  - **Detects move transpositions**, and variations can be copied between repertoires.
  - A user says up to 20,000 positions can be uploaded for free.
  - A user complains the opponent's moves are animated slowly, though a setting fixes this.
  - Sources: search snippets citing [chesstempo.com/opening-training](https://el.chesstempo.com/opening-training) and Lichess/Chess.com forums. The page itself returned 403, so the details are unverified.
- **Chessdriller** (open source, Svelte + Prisma, Lichess login):
  - The repertoire lives in Lichess Studies.
  - Positions are canonicalised by FEN without the en-passant square, halfmove clock or fullmove number, which handles transpositions. Known edge cases: repetitions and rare en-passant transpositions.
  - Uses chess.js, plus a cm-chess fork for parsing PGN with nested variations (RAV).
  - The repo is now **archived**.
  - Sources: [GitHub](https://github.com/gtim/chessdriller), [notes.md](https://raw.githubusercontent.com/gtim/chessdriller/main/notes.md)
- **En Croissant** (desktop, open source) has a repertoire-building and opening-training guide — [En Croissant docs](https://www.mintlify.com/franciscoBSalgueiro/en-croissant/guides/building-repertoire), [Lichess blog](https://lichess.org/@/FrankWillow/blog/training-openings-with-en-croissant/r8PrLTGW)

### Inferences
- The common denominator for a personal trainer is a position-keyed DAG built from PGN/Lichess studies. Use a normalised FEN key (first 4 fields) so transpositions merge. Store an SRS card on each (position → your move) edge.

### Gaps
- Not researched with fetched sources, due to the tool-call budget: Lichess Studies' "interactive lesson/practice" mode, ChessBase Repertoire/Opening Explorer, Aimchess, OpeningTree.
- [background, unverified] OpeningTree.com builds a tree from a player's own games (useful for scouting and finding your leaks). Aimchess offers analytics and opening-performance reports rather than SRS drilling. ChessBase stores repertoire databases and can check games against them, but it is not an SRS trainer.

## 3. Which SRS algorithms are used and how are they applied to move trees?

### Takeaway
- Chessable uses a fixed 8-level Leitner-like ladder, reset to L1 on a miss.
- Listudy uses Leitner.
- Chessreps uses FSRS, per line.
- Chessbook uses an unspecified "miss → sooner" scheme.
- The dominant card unit is a per-move card keyed by position. Transpositions are handled by FEN normalisation in Chessdriller and Chesstempo.

### Cited Findings
- The Chessable ladder and per-move timers are described in section 2 — [Chess.com support](https://support.chess.com/en/articles/10319267-when-will-the-variations-be-ready-for-my-review)
- Listudy: Leitner, per-move cards, reset to 0 on a miss — [Listudy](https://listudy.org/en/blog/spaced-repetition-for-chess)
- Chessreps: FSRS schedules each line — [Chessreps About](https://www.chessreps.com/about)
- Transpositions: FEN canonicalisation without the clocks — [Chessdriller notes](https://raw.githubusercontent.com/gtim/chessdriller/main/notes.md). A tool builder says it is "hard to remember if a fen ... exists elsewhere in the repertoire tree" — [search result, Lichess forum](https://lichess.org/forum/general-chess-discussion/free-open-source-pgn-trainer-software-with-spaced-repetition)
- The FSRS documentation has moved to the awesome-fsrs wiki ("The Algorithm") — [fsrs4anki wiki](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm)

### Inferences
- **Recommended design:** per-move cards on your own move edges, keyed by normalised FEN, scheduled with FSRS.
  - Drill a line by walking from the root and only *grading* the cards that are due.
  - Auto-play the moves that are not due, or play them quickly.
  - Pick which line to walk by its sum of due-card urgency × reach probability.
  - This combines the efficiency of per-move scheduling with the context of per-line play.
- FSRS ratings can be derived automatically:
  - Again: wrong move.
  - Hard: correct after a hint or a slow answer.
  - Good: correct.
  - Easy: correct and fast.

### Gaps
- [background, unverified] FSRS uses a DSR model (Difficulty, Stability, Retrievability) with a power-law forgetting curve and a user-set target retention, often 0.9. FSRS-5 and FSRS-6 have about 19 and 21 trainable parameters. Open-source implementations include ts-fsrs and py-fsrs. Confirm against the awesome-fsrs wiki.
- Whether any tool optimises FSRS parameters for each user on chess data is unknown.

## 4. How do tools decide which lines to drill first?

### Takeaway
The best practice is frequency at your rating. Chessreps (≥1% reply threshold, gaps weighted by reach, Arena sampling near your rating) and Chessbook (Lichess data at your rating level, "most likely lines") both do this. Chessable is order-of-course plus SRS urgency.

### Cited Findings
- Chessreps: the ≥1% threshold, reach-weighted gap filling, and Arena moves sampled near your rating — [Chessreps About](https://www.chessreps.com/about)
- Chessbook: Lichess data for your rating, likely-line probabilities, and spotting deviations in your recent games — [App Store](https://apps.apple.com/us/app/chessbook/id6466343415)
- Chessable trains "more in the lines that you remember less well" (user blog) — [Lichess blog](https://bn.lichess.org/@/mainsequence/blog/how-to-use-chessable-when-studying-openings/o1tKSyfA)

### Inferences
- Priority score per line: P(reach) at your rating band × (1 − retrievability), plus a boost for lines where you deviated in recent real games.
- Sample opponent replies in proportion to explorer frequency rather than uniformly. This mirrors real games and is what Chessreps' Arena does.

### Gaps
- [background, unverified] The Lichess opening explorer API (`explorer.lichess.ovh/lichess`) accepts `ratings` buckets (e.g. 1600, 1800, 2000) and `speeds` filters, and returns move counts with W/D/L. Check the current API docs and rate limits; Lichess has required auth/tokens for the explorer since 2025, unverified.

## 5. What helps players pick an aggressive repertoire? Common recommendations

### Takeaway
Community sources repeatedly name a set of openings for club players. For White: Smith-Morra, Scotch Gambit, Vienna Gambit, Evans, King's and Danish. For Black: the Marshall Attack and the Albin. They also warn that gambits demand tactical skill and real preparation. Frequency data plus "punish-the-deviation" or trap content (as in Chessreps) suits gambit play.

### Cited Findings
- Smith-Morra: popular with club players, rare among GMs; a pawn sacrifice for fast development — [TheChessWorld](https://thechessworld.com/articles/openings/5-best-aggressive-openings-for-club-players-as-white/)
- A sharp, simple club repertoire: Scotch Gambit for White; Sicilian and Benoni for Black — [Lichess blog MatBobula](https://lichess.org/@/MatBobula/blog/the-sharp--simple-opening-repertoire-you-can-use-today/Z7ZXfUIR)
- Forum suggestions for White: Evans, King's Gambit, Danish, Smith-Morra — [Lichess forum](https://lichess.org/forum/general-chess-discussion/aggressive-openings?page=3)
- Vienna Gambit is promoted as dangerous for aggressive players — [Chess.com blog](https://www.chess.com/blog/Sentopro2/playing-the-vienna-gambit-a-dangerous-weapon-for-aggressive-players), [Illingworth](https://chess.com/blog/Illingworth/dangerous-chess-openings-the-vienna-gambit-1)
- Black: Marshall Attack and Albin Counter-Gambit — [Lichess forum](https://lichess.org/forum/general-chess-discussion/aggressive-openings?page=4)
- Caveats:
  - Gambits are risky: "if you do not win quickly" you will likely lose.
  - Preparing even a simple gambit repertoire is a lot of work.
  - A counterpoint holds that gambits remain the deadliest club weapon.
  - Sources: [Lichess forum](https://lichess.org/forum/general-chess-discussion/the-first-gambit-a-beginner-should-learn-and-at-which-rating?page=3), [Chess.com TigerLilov](https://www.chess.com/blog/TigerLilov/winning-with-gambits)

### Inferences
- Trainer features that help an aggressive player:
  - Score each candidate line by score % at your rating band (from explorer W/D/L).
  - Flag "trap" lines where the most popular reply at your level is a mistake.
  - Show engine-eval risk so you know how unsound a line is.
  - Show expected repertoire size, i.e. the number of positions needed for 90% coverage.

### Gaps
- No Reddit threads were retrieved, so a Reddit consensus is not verified.
- [background, unverified] Other often-named club weapons:
  - White: Fried Liver / Italian with an early Ng5, Stafford-avoidance lines, the Jobava London, the Blackmar-Diemer.
  - Black: Englund (trappy but dubious), Traxler, Budapest Gambit, Benko, Dragon/Najdorf, Elephant Gambit.

## 6. Known weaknesses and complaints

### Takeaway
The main complaints are:
- memorising without understanding;
- the review backlog growing out of control;
- course scope too big or irrelevant for the user's level;
- transpositions handled badly;
- slow UI in some trainers.

### Cited Findings
- MoveTrainer "seems to reward memorizing specific lines more than a general understanding of the structures"; it is hard to cover ground "without getting way behind in the review prompts" — [Chess.com forum](https://www.chess.com/forum/view/chess-openings/learning-with-movetrainer-vs-a-video-series)
- One user asks how memorising one line helps them learn to analyse positions — [Chess.com forum](https://www.chess.com/forum/view/general/i-dont-get-chessable)
- Strong players hold that understanding is the key to memorising. Some prefer learning typical piece placement, pawn structures and pawn breaks — [Lichess blog Avetik](https://lichess.org/@/Avetik_ChessMood/blog/how-grandmasters-memorize-opening-variations/PIQoYchZ), [Juntai Keda](https://juntaikeda.substack.com/p/why-opening-study-isnt-making-you)
- The real problem is memorising excessive or irrelevant lines — [Juntai Keda, 10 pitfalls](https://juntaikeda.substack.com/p/3-lifetime-repertoires-the-10-pitfalls)
- Move-only input cannot train conceptual knowledge — [Matuschak](https://notes.andymatuschak.org/zDr94hP6bG3jJYrdYy8B5hx)
- A late review can reset a move to L1, which punishes users who skip days — [Chess.com support](https://support.chess.com/en/articles/10319267-when-will-the-variations-be-ready-for-my-review)
- Chesstempo plays the opponent's moves slowly by default — [forum via search](https://lichess.org/forum/general-chess-discussion/how-do-you-train-openings-2?page=3)
- Chessdriller is archived, a sign of the maintenance risk of small open-source trainers — [GitHub](https://github.com/gtim/chessdriller)

### Inferences
- Design responses:
  - FSRS with retention-based scheduling instead of hard resets.
  - A daily review cap and load balancing.
  - Prune lines below the frequency threshold so the repertoire stays small.
  - Short "why" prompts and plan or structure cards alongside move cards.
  - Merge transpositions by FEN.
  - Instant opponent moves.
  - Import of your real games to find where you left the repertoire, as Chessbook does.

### Gaps
- No Reddit-specific complaint data was retrieved. Complaints specific to Chessbook and Chessreps were not found; their reviews are mostly self-published.
