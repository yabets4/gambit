# LLM as Chess Coach / Teacher in a Personal Chess App

Research date: 2026-11-23. Scope: feasibility, architecture, model choice, local vs API, fine-tuning, cost of an LLM coach that explains moves, mistakes, plans and openings.

## 1. How good are current LLMs at chess on their own? Failure modes

### Takeaway
Frontier LLMs alone still play at roughly novice/amateur strength (best measured around 1100-1700 Elo depending on benchmark) and still make illegal moves and hallucinate tactics. Without engine grounding, even GPT-5.4 gets about 22% of chess commentary sub-claims wrong; small open models get over 40% wrong. Use the LLM as narrator, never as analyst.

### Cited Findings
- ChessBench (July 2026 blog analysis): best model gemini-3.1-pro-preview rated 1149 Elo, called "broadly characteristic of novice or casual-player strength". The best model forfeits up to 8.5% of games to an illegal move; weaker frontier systems forfeit up to about a third. — [JSO blog, York U., 2026-07-28](https://jso.eecs.yorku.ca/?p=373); [PDF](https://jso.eecs.yorku.ca/wp-content/uploads/2026/07/chessbench-llm-failures-1.pdf)
- Same source: giving Claude Opus a precomputed legal-move list lifted its legal-move rate from 8% to 73%. The author concludes LLMs fail to keep an adequate internal board model. — [JSO blog](https://jso.eecs.yorku.ca/?p=373). Caveat: blog post (summary partly written by Claude), thin methodology; ChessBench Elo not FIDE-equivalent.
- ChessArena (arXiv 2509.24239, Sept 2025): 13 LLMs, 800+ games, four play modes (incl. blindfold). No model beats Maia-1100 ("human amateur level"); some lose to random play. Paper has per-model illegal-move tables for GPT-4.1, o3, Gemini-2.5-Pro, Claude-3.7-Sonnet; rates vary widely by mode. — [arXiv 2509.24239](https://arxiv.org/abs/2509.24239)
- LLM Chess benchmark (Saplin et al., arXiv 2512.01992, Dec 2025): against a Komodo Dragon engine ladder, o3 (low) reached only 758 Elo. Elo formula: 125 x (level + 1). Public leaderboard plus game dataset. — [arXiv 2512.01992](https://arxiv.org/abs/2512.01992v1); [dev.to write-up](https://dev.to/maximsaplin/can-llms-play-chess-ive-tested-13-models-2154)
- Kaggle Game Arena (Aug 2025, text only, no tools, no move validation): o3 won the exhibition over Grok 4; Gemini 2.5 Pro third. One outlet estimated o3 at 1686 and Grok 4 at 1395 (secondary, unverified). Feb 2026 Google post showed Gemini 3 Pro Preview first on the chess leaderboard. — [chess.com](https://www.chess.com/news/view/which-ai-model-is-the-best-at-chess-kaggle-game-arena); [Chessdom](https://www.chessdom.com/o3-openai-wins-kaggle-game-arena-ai-exhibition-chess/); [Google blog](https://blog.google/innovation-and-ai/models-and-research/google-deepmind/kaggle-game-arena-updates/)
- Spectator (Aug 2025) notes most Game Arena games ended in checkmate, not illegal-move disqualification. Illegal moves are shrinking but not solved. — [Spectator](https://www.spectator.co.uk/?p=575105)
- Board-representation fragility (arXiv 2512.15033, Dec 2025): ~3,000 positions, GPT-5.1, Claude Sonnet 4.5 and others. GPT-5.1 degrades sharply on rotated boards; Gemini 2.5 Flash rejected illegal board states most often (96.0%). — [arXiv 2512.15033](https://arxiv.org/abs/2512.15033v1)
- Commentary hallucination (ACT-Eval, arXiv 2608.04240, Aug 2026): 325 position-move pairs, 125 with expert gold atoms, five-class error taxonomy. GPT-5.4 without tools: 22.0% incorrect sub-claims; smaller open-weight models over 40%. Tool augmentation "substantially improves factual correctness and move-quality assessment", but coverage of expert strategic/tactical ideas stays limited for all models. "Factual hallucinations remain pervasive in chess commentary." — [arXiv 2608.04240](https://arxiv.org/abs/2608.04240)
- Same paper: LLM-as-judge is unreliable here. A hallucinated commentary got 4.9/5 from GCC-Eval while 2 of 3 main claims were wrong. — [alphaXiv 2608.04240](https://www.alphaxiv.org/abs/2608.04240)
- ChessQA (arXiv 2510.23948): benchmark of LLM chess understanding; argues prior evaluations are ad hoc and narrow. — [arXiv 2510.23948](https://arxiv.org/pdf/2510.23948v1)
- Hobby project ThinkFish (Stockfish.js + GPT-4o): author reports models struggled with accurate move explanations; project abandoned. — [GitHub thinkfish](https://github.com/ronaldsuwandi/thinkfish)

### Inferences
- Known failure modes to design against: illegal or impossible moves; wrong piece locations (board-state drift); invented tactics ("wins the queen" when it does not); wrong evaluation sign or magnitude; confident but generic plans; misnamed openings; missing mates.
- An LLM must never decide "best move" or "blunder"; the engine decides, the LLM explains. Even with tools, expect a residual error rate (~5% in the TNG production case, see section 3).
- Do not use LLM-as-judge alone to QA coach output; check claims against the engine.

### Gaps
- No single authoritative late-2026 leaderboard comparing Claude, GPT and Gemini illegal-move rates head to head. ChessBench model names (e.g. GPT-5.5, Gemini 3.6 Flash in search snippets) could not be verified from primary pages.
- No per-model ACT-Eval numbers for Claude found in the abstract.

## 2. Best-practice architecture: engine-grounded explanations, tool use, RAG

### Takeaway
Consensus pattern: deterministic code (chess.js/python-chess + Stockfish + Syzygy + feature extractors) computes all facts; the LLM only turns a structured fact packet into human language, optionally calling engine tools itself. Research (CCC, MATE, ACT-Eval) and production (TNG, chess.com-style coach) all converge on this.

### Cited Findings
- Concept-guided Chess Commentary (CCC, NAACL 2025): extracts concept vectors from an expert engine model, scores how much each move changes each concept, feeds top concepts to the LLM to steer commentary. Human judges and GCC-Eval rate output accurate, informative, fluent. Problem framing: engines accurate but opaque; LLMs fluent but hallucinate. — [arXiv 2410.20811](https://arxiv.org/abs/2410.20811); [ACL Anthology](https://aclanthology.org/2025.naacl-long.481)
- TNG automated chess video system (agent with tools): legal-move generator; board where the agent plays and takes back moves to explore variations; engine evals; checks-captures-threats analysis; Maia (predicts human moves by rating, to explain typical human errors); web search for history. Error rate about 5% (1 in 20 videos: missed mates, wrong analysis). Moved from heavy Python preprocessing into a curated data packet toward an agent that decides when to call tools as models improved. Cost about $0.20-0.30 per standard video. Model reported as Gemini ("Flash 1.5 Pro" as written, likely garbled); Grok 4 was best earlier. — [ZenML LLMOps DB](https://www.zenml.io/llmops-database/automated-chess-video-commentary-generation-using-llm-agents-and-chess-engines)
- edmozley/chess (open source): Stockfish.js in a Web Worker gives top 3 moves, evals and threats; chess.js validates; Claude explains via PHP proxy endpoints (tutor, commentary). README: "Claude never tries to analyse chess positions itself — it only explains what Stockfish tells it." — [GitHub edmozley/chess](https://github.com/edmozley/chess)
- Representation-Aligned Auxiliary Supervision (arXiv 2610.04098): appendix describes a suite of engine-analysis tool functions letting an LLM verify chess claims via chained tool calls. — [arXiv 2610.04098](https://arxiv.org/pdf/2610.04098)
- Lichess blog "why a chess coach shouldn't be allowed to invent the position" describes a design where Stockfish "MoveFacts" constrain what the model may say (page returned 403 to fetch; known only from search snippet). — [Lichess blog](https://lichess.org/@/baskervile/blog/why-a-chess-coach-shouldnt-be-allowed-to-invent-the-position/MUo90GyJ)
- Legal-move list as input raises legality from 8% to 73% for Claude Opus (see section 1). — [JSO blog](https://jso.eecs.yorku.ca/?p=373)
- MATE strategy categories usable as a feature schema: material, piece activity, pawn structure, space, king safety; tactics: pins, forks, skewers etc. — [arXiv 2411.06655](https://arxiv.org/abs/2411.06655)

### Inferences (recommended design)
- Pipeline per game:
  1. Engine pass: Stockfish multi-PV (3) at fixed depth/nodes for every ply; compute eval delta and win-probability delta (Lichess-style) to classify inaccuracy/mistake/blunder deterministically.
  2. Key-moment selection in code (biggest win-% drops, missed tactics, turning points, opening exit point). Explain only 5-10 moments, not every move; this caps tokens.
  3. Fact packet per moment (JSON): FEN, side to move, move played (SAN), engine best move + PV (SAN, 4-8 plies), evals before/after, threat of the move (null-move or "what does opponent threaten" search), hanging/attacked pieces, checks-captures-threats list, material balance, pawn-structure flags (isolated/doubled/passed), king-safety features, mobility, Syzygy WDL/DTZ if 7 pieces or fewer, opening name/ECO from a local book, Maia-predicted "human" move at user rating (optional).
  4. LLM prompt: role = coach for rating X; rule = only state facts present in packet; cite lines in SAN from packet; say "engine prefers" instead of inventing reasons; output structured JSON (moment id, short explanation, concept tags, plan, 1 takeaway) via structured outputs.
  5. Validator: parse every SAN move the LLM mentions, check legality in that position with python-chess/chess.js, and check that claimed lines match engine PV; regenerate or strip on failure.
- Interactive Q&A ("why not Nxe5?"): expose tools: `analyze(fen, depth, multipv)`, `play_line(fen, moves)`, `legal_moves(fen)`, `threats(fen)`, `tablebase(fen)`, `opening_lookup(fen|moves)`, `search_notes(query)`. The model calls the engine instead of guessing.
- RAG over opening notes: index the user's own repertoire/notes and opening explanations keyed by ECO/FEN/move sequence. Exact-key lookup (FEN or move-sequence hash) beats embedding search for chess positions; use embeddings only for free-text questions ("what's the idea of the Catalan?").
- Personalisation: store recurring mistake tags (e.g. "hung piece after castling", "early queen moves") from the JSON output, so later coaching can reference patterns across games.

### Gaps
- No published head-to-head of "preprocessed fact packet" vs "agent with tool calls" quality for chess; TNG reports anecdotally that the agent approach improved as models got better.
- No official chess.com documentation of its Coach pipeline (see section 3).

## 3. Existing projects and products

### Takeaway
Commercial coaches (chess.com Game Review Coach, DecodeChess, Aimchess) publish little about internals. Research datasets and models exist (ChessGPT/ChessCLIP, MATE, GameKnot commentary, CCC, ACT-Eval), and many open-source "Stockfish + LLM" tutors exist, all with engine-first designs.

### Cited Findings
- chess.com Game Review: Coach gives feedback when you pick a wrong move; replaced "Retry" with "Explain" for deeper line explanations. — [chess.com support](https://support.chess.com/article/364-how-does-the-game-report-analysis-work); [chess.com announcement](https://www.chess.com/announcements/view/update-game-reviews-coach-now-with-more-in-depth-line-explanation)
- A non-official design case study describes Game Review as Stockfish eval/lines plus an LLM translating to plain English tailored to rating. Not chess.com documentation. — [case study](https://chess-case-study.pages.dev/)
- Forum claim that move explanations are Diamond-only: unverified. — search snippet via [chess.com forum](https://www.chess.com/forum/view/help-support/game-review-stopped-giving-explanations)
- A chess.com blog argues such AI explanations often fail at conceptualising the reasons behind moves. — [chess.com blog](https://www.chess.com/blog/sbernst8/state-of-chess-ai-for-move-interpretation)
- ChessGPT / ChessCLIP (Feng et al., NeurIPS 2023 datasets track, arXiv 2306.09200): large game+language dataset in four parts (game, language, mixed, conversation); 17.5M Lichess game records from five months; ChessCLIP trained on annotated PGNs; ChessGPT-Base/Chat models on Hugging Face. Book, forum, blog and YouTube-transcript parts withheld for licensing. — [arXiv 2306.09200](https://arxiv.org/abs/2306.09200); [HF dataset card](https://huggingface.co/datasets/Waterhorse/chess_data/raw/main/README.md)
- MATE (Wang et al., NAACL 2025 short, arXiv 2411.06655): ~1M positions from Lichess games/puzzles, candidate moves annotated by chess experts with strategy and tactics; four subsets (none, strategy, tactic, both). LLaMA-3-8B fine-tuned on it beat GPT, Claude and Gemini at choosing the better move; language explanations improved reasoning. — [arXiv 2411.06655](https://arxiv.org/abs/2411.06655); [project site](https://mate-chess.github.io)
- CCC + GCC-Eval (NAACL 2025): see section 2. — [arXiv 2410.20811](https://arxiv.org/abs/2410.20811)
- ACT-Eval (Aug 2026): tool-augmented, claim-level factuality evaluation for chess commentary. — [arXiv 2608.04240](https://arxiv.org/abs/2608.04240)
- Automated Chess Commentator powered by neural chess engine (2019, pre-LLM). — [arXiv 1909.10413](https://arxiv.org/pdf/1909.10413)
- Open-source LLM tutors on GitHub:
  - ShashGuru: ShashChess (Stockfish derivative) + LLaMA 3.1-8B for evaluations plus readable explanations (Bologna thesis). — [thesis PDF](https://amslaurea.unibo.it/35457/1/ShashGuru%20Bridging%20Chess%20Engines%20and%20Large%20Language%20Models%20for%20Human-Interpretable%20Analysis.pdf); [GitHub Bosslibra/ShashGuru](https://github.com/Bosslibra/ShashGuru)
  - LLM-ChessCoach: GPT-5-Nano + Stockfish, with rule-based fallback when the LLM is unavailable. — [GitHub](https://github.com/ai-chess-training/LLM-ChessCoach)
  - skysyaz/Chess: MIT, optional LLM per-move commentary, works with Ollama. — [GitHub](https://github.com/skysyaz/Chess)
  - edmozley/chess: Stockfish.js + Claude tutor. — [GitHub](https://github.com/edmozley/chess)
  - chessxplain: engine-to-text explainer. — [GitHub jalpp/chessxplain](https://github.com/jalpp/chessxplain)
  - ThinkFish: abandoned; accuracy problems with GPT-4o. — [GitHub](https://github.com/ronaldsuwandi/thinkfish)
- 2026 roundup of AI chess coaches exists (commercial, marketing-flavoured). — [Chessiro blog, Mar 2026](https://chessiro.com/blog/best-ai-chess-coach)

### Inferences
- DecodeChess (explains engine moves in plain language, pre-dates LLMs, rule/feature-based) and Aimchess (stat-based training plans from your games) are reference products; their feature lists are worth copying (threat explanations, "plans", per-skill stats), but internals are not public.
- Best reusable assets for a personal app: MATE strategy/tactic schema, CCC concept-delta idea, ACT-Eval as an offline QA method, Maia for "human-like mistake" framing.

### Gaps
- Found nothing official on DecodeChess or Aimchess methods or whether they now use LLMs.
- Could not verify chess.com's model vendor or exact pipeline.

## 4. Local models (Ollama / llama.cpp / MLC) on desktop and phone

### Takeaway
Feasible as a narrator over an engine fact packet, but small models hallucinate much more (open small models over 40% wrong claims without tools vs 22% for GPT-5.4). Phone: 1-4B models at roughly 5-40 tok/s; desktop: 7-14B quantized is the practical tier. Treat local as offline/privacy fallback, API as quality path.

### Cited Findings
- Smaller open-weight models exceed 40% incorrect commentary sub-claims without tools. — [arXiv 2608.04240](https://arxiv.org/abs/2608.04240)
- Fine-tuned Qwen3-8B "substantially improves performance", approaching much larger reasoning models (play/understanding, not commentary). — [arXiv 2509.24239](https://arxiv.org/abs/2509.24239)
- ShashGuru uses LLaMA 3.1-8B locally with an engine. skysyaz/Chess supports Ollama. — [ShashGuru](https://github.com/Bosslibra/ShashGuru); [skysyaz/Chess](https://github.com/skysyaz/Chess)
- Phone speeds (low-quality, inconsistent sources): Gemma 3 4B about 10-13 tok/s on iPhone 17 Pro in one guide, about 27 tok/s in another leaderboard (device unspecified); Gemma 3 1B about 35-45 tok/s, SmolLM2 26-32 tok/s on iPhone 17 Pro. — [PromptQuorum](https://www.promptquorum.com/power-local-llm/mobile-llm-models-phi4-gemma-smollm); [awesomeagents leaderboard](https://awesomeagents.ai/leaderboards/edge-mobile-llm-leaderboard/)
- Gemma 3n E4B via Google AI Edge Gallery on Pixel 7a: about 4-5 tok/s, single user report. — [GrapheneOS forum](https://discuss.grapheneos.org/d/22846-local-language-model)
- Qwen3.5 small models (0.8B/2B/4B/9B) released March 2026 targeting phones/edge (secondary source). — [tech-insider](https://tech-insider.org/ca/minicpm5-2b-vs-qwen3-5-4b-vs-gemma-3-4b-2026/)
- Artificial Analysis + Liquid AI run a real-phone inference benchmark (speed, latency, memory). — [Artificial Analysis](https://artificialanalysis.ai/articles/mobile-phone-intelligence-inference)

### Inferences
- A 300-token explanation at 10 tok/s is ~30 s on phone: acceptable for post-game review run in background, poor for interactive chat. 4B is the realistic phone ceiling; 1-2B too weak for reliable chess prose.
- Desktop with 8-16 GB VRAM can run 7-14B Q4 via Ollama/llama.cpp at interactive speed (general knowledge, not measured here).
- Local models are weaker at tool calling; prefer the "fact packet + strict template + legality validator" mode for local, and the tool-use agent mode for API models.
- Stockfish itself runs fine on phone (WASM/native), so the engine side is not the bottleneck.

### Gaps
- No reliable llama.cpp/MLC phone benchmarks for Qwen3/Qwen3.5 4B found; no chess-commentary quality comparison of local 4-14B models vs API models with identical engine packets.

## 5. Fine-tuning a custom commentary model

### Takeaway
Datasets exist (GameKnot ~298K move-comment pairs, MATE ~1M annotated positions, ChessGPT corpora, Lichess studies), and LoRA on 7-8B models measurably helps chess reasoning. But no evidence a fine-tuned small model beats a frontier model prompted with engine data for explanation quality. Fine-tune only for cost/offline goals, ideally by distilling from frontier-model + engine outputs.

### Cited Findings
- GameKnot commentary corpus (Jhamtani et al., ACL 2018): >298K move-commentary pairs across ~11K games (11,578 in some counts); six comment types: Description, Quality, Comparison, Planning, Contexts, General. Informal forum writing, noisy. — [ACL P18-1154](https://preview.aclanthology.org/setup/P18-1154)
- CCC uses the GameKnot data for evaluation/baselines. — [arXiv 2410.20811](https://arxiv.org/pdf/2410.20811)
- MATE: expert strategy/tactic annotations; fine-tuned LLaMA-3-8B beat GPT, Claude, Gemini at better-move selection. — [arXiv 2411.06655](https://arxiv.org/abs/2411.06655)
- ChessArena fine-tuned Qwen3-8B approaches much larger reasoning models. — [arXiv 2509.24239](https://arxiv.org/abs/2509.24239)
- ChessGPT datasets/models released (some text sources withheld for licence). — [arXiv 2306.09200](https://arxiv.org/abs/2306.09200)
- Stanford CS224N report fine-tuned GPT-2-XL on Jhamtani data. — [CS224N report](https://web.stanford.edu/class/archive/cs/cs224n/cs224n.1234/final-reports/final-report-169466939.pdf)
- Even with tools, all models cover expert strategic ideas poorly; tools fix facts more than insight. — [arXiv 2608.04240](https://arxiv.org/abs/2608.04240)

### Inferences
- Recommended path if fine-tuning: (1) build the engine fact-packet pipeline; (2) generate 5-20K packet -> explanation pairs with a frontier model; (3) filter with the legality/PV validator plus ACT-Eval-style claim checks; (4) QLoRA a 4-8B model (Qwen3/3.5, Gemma, Llama class) on packet -> explanation. This teaches style and faithfulness to the packet, not chess calculation.
- Rough compute cost (inference from typical QLoRA practice, not sourced): a few GPU-hours on one 24 GB GPU or a rented A100/H100, i.e. tens of dollars; data generation via API at Haiku/Sonnet pricing for 10K examples is roughly $5-$50 (see section 6 rates). The dominant cost is engineering/eval time.
- GameKnot text is noisy amateur forum language; use it for concept tags/style, not as gold truth. Lichess studies and annotated PGNs (NAG symbols, comments) are better but licensing per study varies.
- Prediction: prompted frontier model + engine data beats fine-tuned 8B on insight and fluency; fine-tuned 8B can approach it on faithfulness to the packet, at near-zero marginal cost offline.

### Gaps
- No 2025-2026 paper found specifically on LoRA fine-tuning for chess commentary vs prompted frontier models with engine context.
- Lichess studies bulk-licence status not checked.

## 6. Cost of Claude API for per-game coaching

### Takeaway
With engine-grounded key-moment coaching, a full game review costs about $0.005 (Haiku 5.5), ~$0.08 (Sonnet 5.5) or ~$0.16 (Opus 5.5) per game; an agentic tool loop roughly 2-4x that. 100 games/month on Sonnet is under $10. Cost is not a blocker.

### Cited Findings
- Claude API list prices (per 1M tokens, input/output), Anthropic first-party, cached 2026-11-03: Opus 5.5 $4/$20 (cache read $0.20); Sonnet 5.5 $2/$10 (cache read $0.10); Haiku 5.5 $0.10/$0.50 (prompts up to 100K; $0.50/$2.50 beyond); Opus 5 $5/$25; Sonnet 4.6 $3/$15; Haiku 4.5 $1/$5. All current models 1M context except Haiku 4.5 (200K). Message Batches API runs async at 50% cost. — [Anthropic pricing docs](https://platform.claude.com/docs/en/about-claude/pricing) (figures taken from Anthropic's claude-api reference skill, cache dated 2026-11-03; verify live)
- Opus 5.5 default effort is `medium`; thinking cannot be disabled on Opus 5.5 (effort is the control); Sonnet 5.5 allows `between_tools` to turn thinking off. Structured outputs via `output_config.format`; forced `tool_choice` any/tool not supported on Opus 5.5/Sonnet 5.5 (use `auto` + `strict: true`). — [Anthropic docs](https://platform.claude.com/docs/en/about-claude/pricing) (same skill source)
- External reference point: TNG agentic chess video commentary costs about $0.20-0.30 per video. — [ZenML](https://www.zenml.io/llmops-database/automated-chess-video-commentary-generation-using-llm-agents-and-chess-engines)

### Inferences (worked estimate; assumptions mine)
- Assumptions per game: 40 moves (80 plies); compact per-ply eval list ~5K tokens; 8 key moments x ~800-token fact packets = ~6.4K; system prompt + rubric ~2K. Total input ~13K. Output: ~2.5K visible + ~3K thinking = ~5.5K.
  - Haiku 5.5: 13K x $0.10/M + 5.5K x $0.50/M = ~$0.004/game.
  - Sonnet 5.5: $0.026 + $0.055 = ~$0.08/game.
  - Opus 5.5: $0.052 + $0.11 = ~$0.16/game.
  - Batch API (non-interactive overnight review): halve these.
- Agentic tool loop (model calls analyze/play_line ~8-10 times, context resent each turn, ~100K cumulative input with caching): Sonnet 5.5 ~$0.15-0.35/game; similar to TNG's figure.
- Interactive follow-up question with cached game context (~10K cached input + ~400 output): Sonnet 5.5 ~$0.005/question; Opus 5.5 ~$0.01.
- Monthly, 100 reviewed games + 200 questions: Haiku ~$1; Sonnet ~$9; Opus ~$18.
- Recommendation: Sonnet 5.5 (or Haiku 5.5 for per-move quick hints) as default; Opus 5.5 for deep "teach me this game" sessions. Cache the static system prompt + opening notes; keep per-game data after the cache breakpoint.

### Gaps
- Real token counts depend on prompt design; measure with `count_tokens` on sample games.
- No published quality comparison of Haiku 5.5 vs Sonnet 5.5 vs Opus 5.5 on chess explanations; needs an in-app eval (e.g. ACT-Eval-style claim checking against Stockfish).
