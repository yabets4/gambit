# Chess Engines for a Cross-Platform Personal Chess Trainer (late 2026)

## Stockfish: current version, native and WASM builds, UCI, MultiPV, analysis budgets

### Takeaway
Stockfish 19 (5 Sep 2026) is current. It has a single NNUE net (SFNNv16), universal binaries that detect CPU features, and official WebAssembly targets. For a Flutter app, Lichess's `multistockfish` package (Android/iOS, SF19, embedded ~1 MB small net or external full net) is the ready-made option. On web/Tauri, stockfish.js v19 (lite ~1.6 MB / full ~94 MB) or lichess `stockfish-web` work. Desktop can simply spawn the official binary over UCI.

### Cited Findings
- **Stockfish 18** was released 31 Jan 2026. It introduced the SFNNv10 net architecture with "Threat Inputs", shared memory for NN weights, and Correction History in search. It gains up to +46 Elo over SF17 — [GitHub releases](https://github.com/official-stockfish/Stockfish/releases); [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-18/)
- **Stockfish 19** was released 5 Sep 2026 and gains up to +44 Elo over SF18 — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/); [GitHub releases](https://github.com/official-stockfish/Stockfish/releases); [Wikipedia](https://en.wikipedia.org/wiki/Stockfish_(chess))
  - New SFNNv16 architecture: redundant threat features removed (smaller binary) and pawn-pair features added. The secondary "small" net introduced in 16.1 is retired. The net was trained with quantization-aware training on positions rescored by a strong Leela net — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/)
  - Universal binaries: one download per OS that auto-detects CPU features, so no more choosing between AVX2 and AVX-512 builds — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/)
  - New native targets: RISC-V (RVV), LoongArch, and WebAssembly. Shared memory was reworked for Linux, macOS and BSD — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/)
  - Stricter UCI/FEN validation: on bad input the engine prints `info string CRITICAL ERROR` and **exits immediately**. The GUI must validate FENs and moves before sending them — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/); [GitHub releases](https://github.com/official-stockfish/Stockfish/releases)
- Net file sizes: I found no official MB figure for the SF19 SFNNv16 net. For reference, the SF16 main net was about 40 MB and the small net about 7 MB, per a Lichess forum post — [search summary, lichess forum](https://lichess.org/forum/team-lichess-beta-testers/stockfish-16-beta?page=2). One PicoChess post noted that SF18's embedded nets are large enough to slow loading — [picochess group](https://groups.google.com/g/picochess/c/s2zgA_JiEX8)
- **multistockfish (pub.dev, by lichess.org)** — [pub.dev](https://pub.dev/packages/multistockfish)
  - Flutter plugin for **Android and iOS only**.
  - Engine flavors: SF19 with a small embedded NNUE (~1 MB, the default "light" build); SF19 without an embedded net (you download the `.nnue` yourself and pass its path to `Stockfish.create()`); Fairy-Stockfish for variants.
  - API: `stdin` takes UCI strings and `stdout` is a stream. Only one engine per flavor at a time (a second one throws `StateError`), but different flavors can run at once. Engines run on native threads, not isolates. `dispose()` sends `quit`.
  - License GPL-3.0. Version 0.7.0, published about mid-Nov 2026.
- **lichess-org/stockfish-web** (WASM builds used on lichess.org) — [GitHub](https://github.com/lichess-org/stockfish-web)
  - Current builds: `sf_19`, `sf_19_smallnet` (size-optimised NNUE patches), `sf_dev`, and `fsf_14` (Fairy-SF 14). Older builds are kept: SF14 NNUE, SF classical, and SF10 `stockfish.js`.
  - Built with emscripten pthreads (`PTHREAD_POOL_SIZE=8`).
  - The README admits it "is not straight-forward to load and use". License GPL-3.0.
- **stockfish.js (nmrugg), v19.0.1** — [GitHub](https://github.com/nmrugg/stockfish.js)
  - Flavors: Full ≈94 MB (multi-threaded or single-threaded); Lite ≈1.6–1.7 MB (smaller net; multi- or single-threaded); ASM-JS ≈3 MB (very slow and weak).
  - The author recommends **lite single-threaded** for most projects.
  - Multi-threaded builds need `SharedArrayBuffer`, which means the server must send COOP `same-origin` and COEP `require-corp` headers.
  - Usage: npm `stockfish`; in the browser, a Web Worker plus `postMessage`. Engine code is GPL-3 and the wrapper is MIT.
- MultiPV through APIs: Lichess cloud eval returns up to 5 PVs, and chess-api.com allows up to 5 "variants" (see the cloud section) — [lichess API spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/analysis/api-cloud-eval.yaml); [chess-api.com](https://chess-api.com/)

### Inferences
- Per-platform plan:
  - Android/iOS (Flutter): use `multistockfish`. Start with the embedded small net (no download). Offer an optional full-net download for deeper analysis.
  - Windows/macOS/Linux: spawn the official SF19 universal binary as a subprocess (stdin/stdout UCI). Universal binaries remove per-CPU build selection.
  - Web/Tauri webview: stockfish.js lite single-threaded avoids COOP/COEP hassles.
  - Tauri desktop can instead bundle the native binary as a sidecar. That is faster than WASM.
- UCI flow for game review, per position:
  1. `ucinewgame`
  2. `setoption name MultiPV value 3`, plus `Threads` and `Hash`
  3. `position fen ... moves ...`
  4. `go movetime N` or `go depth D` (or `nodes`)
  5. Parse `info ... multipv k score cp|mate ... pv ...`, then `bestmove`
  - MultiPV 2–3 is enough to tell "only move" from "one of many" when classifying mistakes.
- Typical budgets are my estimates; I found no authoritative figures:
  - Phone: about 0.5–1 s/move or a fixed depth around 14–18 with the small net. That makes a 40-move game (80 plies) roughly 1–2 minutes.
  - Desktop: 1–3 s/move or depth 20–24 with the full net and several threads.
  - A fixed `nodes` limit gives more reproducible results across devices than `movetime`.
- Because SF19 exits on invalid input, run all moves through a move-legality library (dartchess / chess.js / python-chess) before sending them. Restart the process if it dies.

### Gaps
- No official SF19 `.nnue` file size found. The GitHub asset list and blog did not state it in fetched text.
- No published per-device benchmarks (NPS on phones) or official recommended depth/time for full-game review. The Lichess mobile app's default analysis settings were not verified, and the Lichess blog pages returned 403.
- Whether SF19's official release assets include Android ARM binaries was not confirmed. The blog does not mention ARM or Android.

## Lc0 (Leela) and Maia / Maia-2 / Maia-3: human-like play and training value

### Takeaway
Maia models predict the move a human of a given rating would play. That makes them good for rating-calibrated sparring bots and "would a 1500 find this?" mistake analysis. **Maia-3 (2026, Chessformer transformer, AGPL-3.0, UCI engine, 5M/23M/79M)** supersedes Maia-2 (MIT, Python, NeurIPS 2024). Lc0 BT4 nets (~330–380 MB, GPU-oriented) are too heavy for phones and add little over Stockfish for a trainer.

### Cited Findings
- **Maia-2** — [GitHub CSSLab/maia2](https://github.com/CSSLab/maia2); [arXiv 2409.20553](https://arxiv.org/abs/2409.20553)
  - One "skill-aware" model that predicts human moves and game outcome across Elo levels. Paper: Tang et al., NeurIPS 2024.
  - Usage: `pip install maia2` (Python 3.10–3.12), with `rapid` and `blitz` models. `inference_each(model, prepared, fen, elo_self, elo_oppo)` returns move probabilities plus a White-perspective expected score.
  - Runs on CUDA, Apple MPS or CPU. License MIT.
  - The repo now says "Maia-3 is recommended for new projects".
- **Maia-3** — [GitHub CSSLab/maia3](https://github.com/CSSLab/maia3); [Lichess blog announcement](https://lichess.org/@/ashtonanderson/blog/introducing-maia-3-free-and-open-source/vCPPRtX3); [HF collection](https://huggingface.co/collections/UofTCSSLab/maia3); [arXiv 2605.19091](https://arxiv.org/html/2605.19091)
  - Released open source in 2026 (weights, code, paper). New "Chessformer" transformer architecture.
  - Variants: 5M (the default; recommended for CPU and chess GUIs), 23M, 79M (most accurate), and a 3M ablation model. The 79M model was trained on Lichess games from Jan 2023 to Jul 2025.
  - **Runs as a UCI engine**: `pip install`, then `maia3-5m` / `maia3-23m` / `maia3-79m` or `maia3-uci --model <name>`. Weights are fetched from Hugging Face on first run. CPU mode: `--device cpu --no-use-amp`.
  - UCI options set rating: `Elo` (both sides), `SelfElo`, `OppoElo`. Checkpoints are PyTorch `.pt` files. No ONNX or browser build is mentioned.
  - **License AGPL-3.0**.
  - maiachess.com runs Maia-3 for free.
- An independent third party (DSC-23M model card) reports Maia-3 79M at 57.61% move-matching on its test setup, against 60.55% for its own model. This is a single outside comparison — [HF ChessDS/DSC-23M](https://huggingface.co/ChessDS/DSC-23M)
- **Lc0** — [lczero.org best nets](https://lczero.org/play/networks/bestnets); [Lc0 Android wiki](https://draft.lczero.org/dev/wiki/running-lc0-on-android-with-a-chess-gui)
  - Current top nets: BT4-it332 at 365 MB and BT4-1024x15x32h-swa-6147500 at 330 MB. Both are labelled "Large GPU" (about 4 GB VRAM). ONNX/DML builds and legacy smaller nets exist, e.g. the 128x10 "LD2".
  - Official Android APK since v0.24. The first start is slow while the OpenCL tuner runs.

### Inferences
- Trainer uses for Maia:
  1. Sparring bots: Maia at Elo X, optionally with a little sampling from its move distribution instead of argmax.
  2. "Human difficulty" of a puzzle or mistake: probability that Maia at the user's rating plays the correct move.
  3. Predicting likely mistakes in the user's repertoire positions.
- Maia-3 is Python/PyTorch. Embedding options:
  - On desktop, run it as a UCI subprocess (needs a bundled Python runtime or a frozen executable).
  - On mobile, export the 5M model to ONNX or TFLite/CoreML and write your own move encoding. That is non-trivial and I found no official mobile build.
  - Alternatively, host it on a small server.
  - The older Maia-1 nets (Lc0-format, per-rating 1100–1900) can run under Lc0 on CPU and are an easy fallback. This is from prior knowledge; licensing and sizes were not re-verified here.
- AGPL-3.0 on Maia-3 means that if it is offered as a network service to others, the source of the modified service must be made available. That is irrelevant for purely personal use.
- Lc0 is not worth embedding on phones for a trainer: the nets are huge and GPU-oriented. Stockfish covers the "truth" eval and Maia covers "human-like" play.

### Gaps
- Exact Maia-3 parameter-file sizes in MB and CPU latency per move were not found.
- The Elo range Maia-3 supports was not stated in the fetched pages.
- No official ONNX, mobile or WASM build of Maia-2 or Maia-3 was found.

## How existing apps embed engines

### Takeaway
- Lichess mobile (Flutter) uses Lichess's own `multistockfish` FFI plugin.
- lichess.org web uses `stockfish-web` WASM builds.
- En Croissant (Tauri + Rust + React, GPL-3) drives any external UCI engine and manages engine downloads.
- All of these are GPL/AGPL open source.

### Cited Findings
- `multistockfish` is published by lichess.org for Flutter (Android/iOS), with SF19 and Fairy-SF flavors and native-thread engines — [pub.dev](https://pub.dev/packages/multistockfish)
- lichess.org's web analysis uses `stockfish-web` builds (sf_19, sf_19_smallnet, fsf_14 and others) — [GitHub stockfish-web](https://github.com/lichess-org/stockfish-web)
- **En Croissant**: Tauri/Rust/React desktop GUI under GPL-3.0 — [GitHub](https://github.com/franciscoBSalgueiro/en-croissant)
  - Engines: "Supports all UCI engines", multi-engine analysis, and "simple engine and database installation and management".
  - Other features: game import from lichess and chess.com, position search across databases, and repertoire training with spaced repetition.

### Inferences
- The En Croissant pattern (a native UCI subprocess managed by the Rust backend) is the template for the desktop side of a Tauri app. The `multistockfish` pattern is the template for Flutter mobile.
- A Flutter-everywhere app would need its own desktop engine handling (spawn a process via `dart:io`), because `multistockfish` covers only Android/iOS.
- DroidFish (Android, GPL) historically bundles Stockfish natively and runs external UCI engines through the Open Exchange engine protocol. This is from prior knowledge and was not re-verified.

### Gaps
- Chessis: I found no technical information on how it embeds engines. It was not researched due to the tool-call budget.
- I did not verify the current DroidFish status or the Lichess mobile defaults (depth/time) for 2026.

## GPL-3 implications of bundling Stockfish

### Takeaway
Personal, private use has no GPL obligations. **Distributing** an app that bundles Stockfish (or Maia-3 under AGPL) requires releasing the whole combined app under GPL-compatible terms with source. The iOS App Store has a long-disputed compatibility with the GPL. In practice, GPL chess apps (Lichess mobile, the Stockfish app) ship on it, but that is not legal certainty.

### Cited Findings
- Stockfish is GPL-licensed — [Stockfish blog](https://stockfishchess.org/blog/2026/stockfish-19/). `multistockfish`, `stockfish-web` and stockfish.js are all GPL-3.0 (stockfish.js wrapper code is MIT) — [pub.dev](https://pub.dev/packages/multistockfish); [stockfish-web](https://github.com/lichess-org/stockfish-web); [stockfish.js](https://github.com/nmrugg/stockfish.js)
- FSF position: App Store distribution of GPL software doesn't comply, because Apple's usage terms add restrictions. Precedents: the FSF's 2010 complaint, and VLC's 2011 removal from the App Store — [LWN](https://lwn.net/Articles/391423); [michelf.ca](https://michelf.ca/blog/2011/gpl-ios-app-store)
- An Apple developer forum reply says using GPL code in App Store apps is "mostly OK" but flags the end-user terms as a possible conflict and advises consulting a lawyer — [Apple Developer Forums](https://developer.apple.com/forums/thread/722101)
- Forum posts note that GPL Stockfish is in the App Store, and that compiling the Stockfish sources into an iOS project makes that project GPL — [talkchess](https://talkchess.com/viewtopic.php?p=887141)
- Maia-3 is AGPL-3.0; Maia-2 is MIT — [maia3](https://github.com/CSSLab/maia3); [maia2](https://github.com/CSSLab/maia2)

### Inferences
- Personal use: you can build, sideload and run anything. GPL obligations trigger only on distribution to others.
- If distributed, the options are:
  - (a) Open-source the whole app under GPL-3. This is what Lichess and En Croissant do.
  - (b) Keep the app proprietary and have it talk to Stockfish only as a separate program over UCI (a subprocess or a user-installed engine). This "aggregate / separate program" argument is common on desktop but weaker when the engine is statically linked into a mobile binary through FFI.
  - (c) Use cloud evaluation instead of bundling.
- Maia-2 (MIT) is the license-friendlier human-model option if the app may later go closed source.

### Gaps
- No authoritative legal ruling or statement from the Stockfish project on App Store distribution. Sources are forum or blog opinion. This is not legal advice.

## Cloud alternatives

### Takeaway
The Lichess cloud eval API is free, needs no auth, returns up to 5 PVs, and covers only about 320M cached positions (mostly openings; 404 otherwise). chess-api.com offers free SF19 evaluations of any position but caps depth at 18 and think time at 100 ms. Both suit quick lookups, not deep full-game analysis.

### Cited Findings
- **Lichess `GET /api/cloud-eval`** — [lichess API spec](https://raw.githubusercontent.com/lichess-org/api/master/doc/specs/tags/analysis/api-cloud-eval.yaml)
  - Params: `fen` (required), `multiPv` (default 1, up to 5 variations), `variant`. No auth; CORS `*`.
  - Database of about 320M positions, with openings more likely cached. Returns 404 if the position isn't cached.
  - Intended for "a few positions at a time"; use the exported database for bulk.
- **chess-api.com** — [chess-api.com](https://chess-api.com/)
  - Backend: Stockfish 19 NNUE on 32 vCores / 128 GB (claims up to 80 MNPS).
  - Endpoints: REST `POST https://chess-api.com/v1` and WebSocket `wss://chess-api.com/v1`, which streams progressive results.
  - Params: `fen` or `input`; `variants` (max 5); `depth` (max 18, default 12); `maxThinkingTime` (max 100 ms, default 50); `searchmoves`; `taskId`.
  - Free; donors get higher limits (unspecified).
  - Response fields: eval, centipawns, mate, winChance, SAN/LAN, continuationArr, and others.

### Inferences
- Hybrid approach:
  1. Query Lichess cloud eval first for opening positions (instant, deep).
  2. Fall back to the local engine.
  3. Use chess-api.com only as a light fallback on weak devices. Depth 18 is shallow for reliable mistake classification in sharp positions.
- Cloud use sidesteps GPL distribution concerns, but it needs network access and is subject to fair-use limits.

### Gaps
- Lichess's general rate-limit guidance could not be fetched (lichess.org/api returned 403). Their usual guidance is to make one request at a time and wait a minute after a 429; this was not verified this session.
- chess-api.com's supporter limits and any rate limits are unspecified.

## Using engines for tactics/puzzle generation from your own games

### Takeaway
The open-source lichess-puzzler (AGPL-3.0) gives a proven recipe:
1. Engine-evaluate each game's mainline.
2. Find big win-chance swings after an opponent error.
3. Require each solver move to be the unique winning move, beating the second-best by more than 0.7 win-chance.
4. Use deep searches (up to 25M nodes or 30 s per position).

The same logic can run on your own games, preferably on desktop given the compute.

### Cited Findings
- Architecture: a Python generator (Stockfish plus python-chess) posts candidates to a validator web UI and MongoDB. Puzzles get a quality score (0–5), a rating and theme tags (tagger module). License AGPL-3.0 — [GitHub lichess-puzzler](https://github.com/ornicar/lichess-puzzler)
- Criteria from `generator.py` — [generator.py](https://raw.githubusercontent.com/ornicar/lichess-puzzler/master/generator/generator.py)
  - Search limits:
    - Main search: depth 50, 30 s, or 25M nodes.
    - Mate-defense replies: depth 15, 10 s, or 8M nodes.
    - Mate puzzles need mate within 15 moves.
  - Which positions qualify:
    - The advantage must reach at least +200 cp.
    - The win-chance gain over the previous eval must exceed 0.6.
    - Positions where the side was already above +300 before the swing are skipped ("too winning").
    - Positions where the side to move is already ahead in material are skipped. Positions under +400 where the side to move isn't down material are skipped.
  - Uniqueness: each solver move must be the only winning move, beating the second-best by more than 0.7 win-chance. Tablebases are checked first, then the engine. For mate-in-one, MultiPV checks that non-mating alternatives score at most 0.6 win-chance.
  - Length: advantage puzzles must have an odd number of plies (the solver moves last). One-move puzzles are discarded. Two-move puzzles are discarded below tier 3. Trailing forced moves are trimmed. Repetition cycles are rejected.
  - Games without evals are rejected, as are positions with fewer than 2 legal moves and non-standard castling rights.

### Inferences
- Pipeline for your own games:
  1. Import PGNs (Lichess or chess.com APIs).
  2. Run a quick pass (for example depth 16–18 or about 1 M nodes per ply) to get an eval curve.
  3. Flag your blunders and missed wins: win-chance drops above about 0.2–0.3 for "mistakes"; the puzzler's 0.6 swing is the bar for puzzle-grade tactics.
  4. Re-search the flagged positions deeply with MultiPV 2 to verify a unique solution.
  5. Store FEN, solution PV and theme.
  - Maia at your rating can then score how "human-hard" each puzzle is.
- Puzzles from your own **missed** opportunities (positions where you had a winning only-move and didn't play it) are the most personally relevant set, and the puzzler logic applies directly from your side's perspective.
- Running 25M-node verification on a phone is impractical. Do deep verification on desktop or in the cloud and sync the results to mobile.
- Reusing lichess-puzzler code directly brings AGPL obligations if distributed. Reimplementing the criteria (they are ideas, not code) avoids that.

### Gaps
- The lichess-puzzler tagger heuristics (fork, pin and other theme detection) were not examined in detail.
- No sourced figure for how many puzzles a typical player's game archive yields.
