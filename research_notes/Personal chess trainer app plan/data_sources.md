# Chess Data Sources and APIs for a Personal Chess Learning App (as of 2026-11-23)

Method note: these notes use primary docs (database.lichess.org, the lichess-org/api OpenAPI spec on GitHub, the chess.com Published-Data API page, GitHub READMEs). I also ran live probes with curl on 2026-11-23, marked "[live probe]". lichess.org/api and the lichess blog returned HTTP 403 to the fetch tool, so I read the Lichess API spec from its GitHub source instead.

## Lichess puzzle database: format, size, fields, license, cadence

### Takeaway
Lichess publishes one CC0 CSV (zstd-compressed) with about 6.19M rated, theme-tagged puzzles, including opening tags and popularity. A puzzle trainer can ingest it directly with no legal friction. The file was last refreshed 2026-11-11.

### Cited Findings
- File: `lichess_db_puzzle.csv.zst`. It holds 6,193,530 rated, tagged puzzles — [database.lichess.org](https://database.lichess.org/)
- CSV columns: `PuzzleId, FEN, Moves, Rating, RatingDeviation, Popularity, NbPlays, Themes, GameUrl, OpeningTags, DailyDate` — [database.lichess.org](https://database.lichess.org/)
- Lichess database exports, puzzles included, are released under CC0 — [database.lichess.org](https://database.lichess.org/)
- The puzzle file and the eval file both show "last updated 2026-11-11" — [database.lichess.org](https://database.lichess.org/)
- Related Lichess API endpoints: `/api/puzzle/activity` (a user's puzzle history) and `/api/puzzle/dashboard/{days}` — [lichess-org/api spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/lichess-api.yaml)

### Inferences
- From the documented Lichess puzzle format (not re-verified on the page): FEN is the position *before* the opponent's move. The first UCI move in `Moves` is the opponent's setup move, and the solver plays from the second move on. Themes and OpeningTags are space-separated lists. Popularity runs from -100 to 100. Treat this as background knowledge and check it against a sample row.
- A new `DailyDate` column now appears in the field list. Older parsers that hard-code 10 columns may break, so parse by header name.
- Monthly snapshots let you sync by full re-download. No diff or incremental feed was found.

### Gaps
- The page does not state the compressed file size. From memory it is a few hundred MB, but this is unverified.
- No documented fixed update cadence. The page shows only a "last updated" date. Historically the file has been regenerated roughly monthly, but that is unverified.

## Lichess API: game export, opening explorer, cloud eval, tablebase, rate limits, auth

### Takeaway
Game export is free and works without auth: PGN or NDJSON, with optional evals, clocks, accuracy and opening. A token speeds up the stream. The opening explorer has moved to `explorer.lichess.org`, and its **lichess** and **player** databases now return 401 without an OAuth token. In a probe, **masters** still answered anonymously. Cloud eval and tablebase need no auth.

### Cited Findings
**General / auth / limits**
- Every request is rate-limited. Send one request at a time. On a 429, wait about a minute, and some limits require longer. A `User-Agent` header with an app name, URL or contact is required — [lichess-org/api spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/lichess-api.yaml)
- Auth options are personal access tokens (Bearer) or OAuth2 authorization code with PKCE (S256 only, public clients allowed). Tokens last about 1 year, refresh tokens are not supported, and apps should handle tokens up to 512 characters — [lichess-org/api spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/lichess-api.yaml)

**Game export: `GET /api/games/user/{username}`**
- Output is PGN or NDJSON, chosen by the `Accept` header. Streaming is recommended — [api-games-user-username.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/games/api-games-user-username.yaml)
- Params: `since`/`until` (ms timestamps), `max`, `vs`, `rated`, `perfType` (comma list), `color`, `analysed`, `moves`, `pgnInJson`, `tags`, `clocks` (default false), `evals` (default false), `accuracy` (JSON only), `opening`, `division` (JSON only: middlegame/endgame start plies), `ongoing`, `finished`, `literate`, `lastFen`, `withBookmarked`, `sort` (dateAsc/dateDesc) — [same](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/games/api-games-user-username.yaml)
- Stream speed: 20 games/s anonymous, 30 games/s with OAuth, 60 games/s for your own games with a token — [same](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/games/api-games-user-username.yaml)
- In NDJSON, clocks come as a `clocks` array in centiseconds and evals as an `analysis` array. In PGN they are comments — [same](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/games/api-games-user-username.yaml)
- [live probe] An anonymous `GET /api/games/user/thibault?max=1` returned 200 with `application/x-chess-pgn`.

**Opening explorer (`https://explorer.lichess.org`)**
- `/masters`: params `fen`, `play` (UCI list), `since`/`until` (YYYY or YYYY-MM, default 1952-01), `moves` (default 12), `topGames` (max 15). The spec declares OAuth2 security — [masters.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/openingexplorer/masters.yaml)
- `/lichess`: params `variant`, `fen`, `play`, `speeds`, `ratings` (buckets 0, 1000, 1200, 1400, 1600, 1800, 2000, 2200, 2500, each running up to the next), `since`/`until`, `moves` (12), `topGames` (max 4), `recentGames` (max 4, possibly 8), `history` (bool). It covers rated games of all Lichess players — [lichess.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/openingexplorer/lichess.yaml)
- `/player`: params `player` (required), `color` (required), `variant`, `fen`, `play`, `speeds`, `modes`, `since`/`until`, `moves`, `recentGames` (max 8). It returns an NDJSON stream. Indexing starts on demand and streams updates. New games are indexed at most once per minute. A 503 means the indexing queue is full — [player.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/openingexplorer/player.yaml)
- Lichess announced that anonymous explorer requests are no longer allowed, because IP-based anti-DDoS fails against attackers with millions of IPs. The explorer stays free and unlimited for account holders, and API users must add an OAuth token to each request — [thibault blog, via search snippet](https://lichess.org/@/thibault/blog/the-opening-explorer-now-requires-authentication/FSWh9Zg3); confirmed by [Nibbler v2.5.4 release notes](https://newreleases.io/project/github/rooklift/nibbler/release/v2.5.4) adding a token config
- [live probe 2026-11-23] Anonymous `/lichess` and `/player` returned **401**. Anonymous `/masters` returned **200** with data: from the start position, 958,331 White wins, 1,346,565 draws and 692,516 Black wins, with ECO and opening names per move.
- An explorer outage around 2026-02-23, linked to an OVH infrastructure incident, is reported in a GitHub issue — [lila#19610 (via search)](https://github.com/lichess-org/lila/issues/19610)
- The explorer can be self-hosted. The spec lists `localhost:9002` as a server — [masters.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/openingexplorer/masters.yaml)

**Cloud eval: `GET /api/cloud-eval`**
- Params: `fen`, `multiPv` (default 1, up to 5 available), `variant`. A 404 means the position is not cached. It holds about 320M positions, mostly openings. It is meant for a few positions at a time, and the bulk export should be used for mass needs. Spec security is `[]`, so no auth — [api-cloud-eval.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/analysis/api-cloud-eval.yaml)
- [live probe] After 1.e4, the response returned depth 70, knodes 105,848,192, PV e7e5 g1f3 b8c6 f1b5 ..., and cp 18.
- The bulk eval dump `lichess_db_eval.jsonl.zst` has 417,862,375 positions under CC0. Each line has a FEN and evals with knodes, depth and pvs (cp/mate + line) — [database.lichess.org](https://database.lichess.org/)

**Tablebase:** see the endgame section.

### Inferences
- The spec counts about 320M cloud positions, while the dump page counts about 418M. The spec text is probably stale, so prefer the dump for bulk lookups (CC0, offline).
- For a personal app, one personal access token (no scopes needed for the explorer) unlocks the lichess and player explorers. Store it server-side or locally, and never ship it in a public client.
- Masters answering anonymously may be temporary or an oversight, since the spec marks it OAuth2. Send the token to all explorer endpoints anyway.
- To "analyze my weaknesses", use the `/player` explorer (needs a token) or export your own games with `evals=true&clocks=true&accuracy=true&division=true` in NDJSON. Evals exist only for games that were computer-analysed (`analysed=true` filter).

### Gaps
- The exact date of the explorer auth change was not found, because the blog returned 403. It falls between Nibbler v2.5.4 and now. I believe early 2026, but this is unverified.
- No numeric per-endpoint rate limits are published for the explorer, cloud eval or tablebase, beyond "one request at a time; 429 → wait ≥1 min".

## chess.com Published-Data API (PubAPI)

### Takeaway
PubAPI is read-only, needs no auth, and serves monthly game archives in JSON or PGN. Clocks are embedded in the PGN as `%clk`, and `accuracies` appear only when a review was run. Requests must be serial, since parallel ones risk a 429 or a block. Data is cached for 12–24 h. There is no formal open license, so it is fine for personal use, but brand IP must be respected.

### Cited Findings
- `GET https://api.chess.com/pub/player/{username}/games/archives` lists monthly archive URLs (ascending). `/games/{YYYY}/{MM}` returns a JSON `games` array of finished Live and Daily games. `/games/{YYYY}/{MM}/pgn` returns a multi-game PGN (`application/x-chess-pgn`) — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)
- Documented game fields include `pgn`, `fen`, `accuracies` (only if previously calculated), `eco` (URL), `time_class` (daily/rapid/blitz/bullet), `rules` (variant) and `time_control` — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)
- [live probe, Hikaru 2026/10, 583 games] Actual keys: `accuracies, black, eco, end_time, fen, initial_setup, pgn, rated, rules, tcn, time_class, time_control, url, uuid, white`. `white`/`black` hold `rating, result, @id, username, uuid`. PGN headers include ECO, ECOUrl, UTCDate/Time, Elo, TimeControl, Termination and Link. Moves carry `{[%clk 0:02:59.9]}`, at tenth-of-second resolution. There are **no engine evals** in the PGN. `tcn` is chess.com's compact move encoding.
- Rate limits: serial requests are unlimited. Parallel requests may get a 429. Abnormal activity can lead to a full block. Send a User-Agent with contact info — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)
- Caching: ETag/Last-Modified headers support 304s. The page says data refreshes "at most once every 12 hours" in one place and "every 24 hours" in another, which is internally inconsistent — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)
- Terms: the API is read-only. Respect brand IP (board palettes, pieces, sounds, move-classification glyphs); questions go to legal@chess.com. Republished Daily Puzzle content needs a visible credit link. No formal data license is stated — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)
- Changes: the page was updated 2026-04-22. It notes a "breaking change: player's clubs endpoint" and says v2-website support (about 3% of players, whose data may be stale) will be removed "in the coming months" — [chess.com PubAPI](https://www.chess.com/news/view/published-data-api)

### Inferences
- To get evals for chess.com games, the app must run its own engine (local Stockfish) or look positions up in the Lichess cloud-eval dump. Accuracy is present only for games the user reviewed.
- Do not reuse chess.com move-classification glyphs ("brilliant", "blunder" icons) or piece sets in the app UI.
- For incremental sync, fetch the archives list, re-fetch only the current month, and use If-None-Match.

### Gaps
- There is no OAuth or write API for chess.com. A private-data API (non-public) was not researched.
- No numeric request-per-second figure is published.

## Opening data: ECO/name sets, Masters access

### Takeaway
`lichess-org/chess-openings` is the standard choice: CC0 TSVs keyed by ECO with name and PGN, plus generated UCI and EPD. You can get Masters data through the `/masters` explorer endpoint (token recommended). No bulk Masters dump was found.

### Cited Findings
- Files `a.tsv` through `e.tsv`, one per ECO volume, with columns `eco, name, pgn`. Running `make` (needs python-chess) builds `dist/` with added `uci` and `epd`. A Parquet version is also available. License is CC0-1.0 — [lichess-org/chess-openings](https://github.com/lichess-org/chess-openings)
- Naming: "Family: Variation, Subvariation". Each name has a unique shortest line, and duplicate entries handle transpositions. Changes reach the Lichess explorer daily. The repo has 915 commits and is active in 2026 — [lichess-org/chess-openings](https://github.com/lichess-org/chess-openings)
- The Masters explorer offers from-position stats plus up to 15 top games, filterable by year (since 1952) — [masters.yaml](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/openingexplorer/masters.yaml)
- chess.com games carry ECO codes and ECOUrl names in the PGN, which are chess.com's own naming [live probe].
- PGN Mentor offers over 100 opening PGN files, for example the Benko Gambit (50,300 games), last updated 2026-01 — [pgnmentor.com](https://www.pgnmentor.com/files.html)

### Inferences
- Map chess.com games to Lichess names by replaying moves and matching EPD against `dist/` TSVs. Do not parse the ECOUrl.
- To build an offline "masters" tree, combine TWIC and PGN Mentor PGNs (see the "Other" section), though their licenses are less permissive.

### Gaps
- The row count of chess-openings was not stated on the page. From memory it is about 3,500 lines, but this is unverified.
- Other ECO sets (SCID `.eco`, niklasf/eco, hayatbiralem/eco.json) were not verified in this session.

## Endgame tablebases: online vs local

### Takeaway
The Lichess tablebase API (`tablebase.lichess.ovh`) serves Syzygy 7-piece data (DTZ/WDL) plus DTM, needs no auth, and makes local files unnecessary for a trainer. Local Syzygy is practical up to 5 pieces (under 1 GB) or 6 pieces (about 150 GB). 7-piece is about 18.4 TB.

### Cited Findings
- `GET /standard?fen=` returns `category` (win, cursed-win, draw, blessed-loss, loss, maybe-*, syzygy-*, unknown), `dtz`, `precise_dtz`, `dtm`, `dtc`, `dtw`, mate/stalemate flags, and `moves[]` best-first with per-move metrics. `/standard/mainline` returns the optimal line plus winner, or a 404 if out of scope. Atomic and antichess are also supported. Server is AGPL-3.0 (shakmaty-syzygy). Public instance: `https://tablebase.lichess.ovh` — [lila-tablebase](https://github.com/lichess-org/lila-tablebase)
- The API spec names the host as `tablebase.lichess.org` — [lichess-org/api spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/lichess-api.yaml). [live probe] `tablebase.lichess.ovh/standard` works anonymously and returned `dtz 1, dtm 17, category win`.
- Sizes: 6-piece WDL is about 68.2 GB and DTZ about 81.9 GB, while up to 5 pieces adds only a few hundred MB — [syzygy1/tb](https://github.com/syzygy1/tb) / [chessprogramming Syzygy](https://www.chessprogramming.org/Syzygy_Bases). 7-piece totals about 18.4 TB (16.7 TiB), completed in 2018 — [lichess blog](https://lichess.org/blog/W3WeMyQAACQAdfAL/7-piece-syzygy-tablebases-are-complete); [chessprogramming](https://www.chessprogramming.org/Syzygy_Bases)
- lila-tablebase blog titles mention a partial 8-piece tablebase — [lila-tablebase](https://github.com/lichess-org/lila-tablebase)

### Inferences
- Prefer the `.org` host (canonical in the spec) and fall back to `.ovh`. Both currently resolve.
- For offline or embedded use, bundle 3–5 piece Syzygy (under 1 GB) with the `python-chess` `chess.syzygy` module. Use the API for 6–7 pieces.

### Gaps
- No published rate limit for the tablebase API.
- The DTM source (Gaviota or Lichess's own op1 or 8-piece work) was not confirmed on the README.

## Other: Lichess game dumps, TWIC, PGN Mentor, annotated collections

### Takeaway
The Lichess standard dump is huge: 8.3B games, 2.63 TB compressed, about 95M games and 31 GB per month. One recent month, filtered by rating and speed and streamed through zstdcat, is plenty for an offline opening-frequency tree. TWIC (weekly OTB games) and PGN Mentor are free for personal use but not openly licensed.

### Cited Findings
- Standard rated dump: 8,315,708,510 games in 166 monthly files (2013-01 to 2026-10), 2.63 TB total. 2026-10 alone is 31 GB with 95,395,628 games. Format is `.pgn.zst` with torrents, about 7.1x larger uncompressed. Partial downloads can be decompressed, and `zstdcat` can pipe into a script. `pzstd -d` is faster — [database.lichess.org](https://database.lichess.org/)
- Since April 2017, clocks appear as `%clk`. About 6% of games carry `%eval` (White's POV, mate shown as `#-4`). Bots are tagged with Title "BOT" — [database.lichess.org](https://database.lichess.org/)
- Known issues: Mar 2021 results are wrong after a datacenter fire. Dec 2016 and Jul–Aug 2020 evals are bad. Exports up to Dec 2020 may lack Round/Date tags, among others — [database.lichess.org](https://database.lichess.org/)
- Variant dumps are offered too, for example Chess960 with 30.2M games at 9.9 GB — [database.lichess.org](https://database.lichess.org/)
- The broadcast dump (OTB/broadcast games) has 1,299,343 games in 82 files (767 MB, 2020-01 to 2026-10) under **CC BY-SA 4.0**, not CC0 — [database.lichess.org](https://database.lichess.org/)
- TWIC: weekly on Mondays since 1994. Latest is #1671 (2026-11-16) with 7,379 games. Each issue comes as zipped PGN and CBV, usually 4.5k–11k games. Terms: "free for personal use only", "All rights reserved" — [theweekinchess.com/twic](https://theweekinchess.com/twic)
- PGN Mentor offers player files (up to 8,727 games for Nakamura), more than 100 opening files and event files (1976–2024). Downloads are free, but bulk multi-file download needs paid software. No license is stated. Players were updated 2026-07 and openings 2026-01 — [pgnmentor.com](https://www.pgnmentor.com/files.html)

### Inferences
- Opening tree plan: stream one month (31 GB compressed, about 220 GB raw, so never decompress to disk). Filter by Elo band and speed, and count (position-hash → move → W/D/L) to depth 15–20 plies. The result is a few GB in SQLite or LMDB. This mirrors the hosted `/lichess` explorer without needing a token.
- The broadcast dump is a good CC BY-SA "masters-like" OTB source. Attribution and share-alike apply to redistributed derivatives.
- TWIC and PGN Mentor are fine for a private personal app. Do not redistribute them in a public app.
- Annotated games for "study" content: Lichess broadcasts and studies (study export API not researched here) and the `literate=true` export for auto-annotated user games.

### Gaps
- No verified, openly licensed annotated master-game collection was found. Lichess Studies are user-licensed per study and were not researched.
- Puzzle file size and standard dump licensing are not stated in the fetched excerpts. Lichess states CC0 for its database exports generally.
- I found no 2025–2026 changes to the chess.com game-archive endpoints beyond the clubs-endpoint breaking change and the v2 deprecation.
