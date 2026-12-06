<div align="center">

<img src="app/assets/icon/app_icon.png" width="128" alt="Gambit icon">

# Gambit

### Your games. Your mistakes. Your coach.

Gambit pulls in your chess.com and Lichess games, tears them apart with Stockfish,<br>
and turns every blunder into your next lesson. All on your own PC.

![License](https://img.shields.io/badge/license-GPL--3.0-7fb04a)
![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-7fb04a)
![Flutter](https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white)
![Python](https://img.shields.io/badge/Python-3776AB?logo=python&logoColor=white)
![Stockfish](https://img.shields.io/badge/engine-Stockfish-333333)

<img src="docs/gambit-chat.png" alt="Gambit desktop app: game list beside the coach chat with a board and best-move arrow">

</div>

## ♞ Ask Gambit

> *"How did my last game go?"*

A coach that has actually read your games. It checks positions with Stockfish before it speaks,
draws the critical moment on a board, and tells you what you should have played.

## ‼️ Find your brilliancies

Full game review with **Brilliant, Great, Best, Miss and Blunder** grades, accuracy, an evaluation
graph and plain-language explanations. Your best sacrifices are saved in the **Sacrifice Journal**.

<img src="docs/review.png" alt="Game review showing a brilliant knight capture, evaluation graph and move list">

## ⚔️ Play to attack

Built-in aggressive repertoires: Scotch Gambit, Smith-Morra, Budapest and more. Drill them line by
line with spaced repetition, or let the coach build a new one for you.

<img src="docs/trainer.png" alt="Opening trainer teaching a Scotch Gambit line">

<img src="docs/openings.png" alt="Openings dashboard with streak, review calendar and repertoires">

## 📈 Know where you leak points

See which phase of the game costs you, what you do well, what to fix, and what to train this week.
**Puzzles are made from your own mistakes**, so you practise exactly what you got wrong.

<img src="docs/progress.png" alt="Progress page with accuracy, weak phases, strengths and a weekly plan">

## 📱 In your pocket

<div align="center">
<img src="docs/phone-chat.png" width="270" alt="Coach chat on a phone">
&nbsp;&nbsp;
<img src="docs/phone-review.png" width="270" alt="Game review on a phone">
&nbsp;&nbsp;
<img src="docs/phone-trainer.png" width="270" alt="Opening trainer on a phone">
</div>

<sub>Screenshots use demo data.</sub>

## 🚀 Quick start

You need Python 3, the [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart 3.13.5+)
and [Stockfish](https://stockfishchess.org/download/) extracted into `hub/engines/`.

**1. Start the hub**

```powershell
cd hub
python -m venv .venv
.\.venv\Scripts\pip install -r requirements.txt
.\start_hub.ps1
```

**2. Run the app** (in a second terminal)

```powershell
cd app
flutter run -d windows
```

**3.** Enter your username in Settings and hit **Sync games**.

**Optional:** sign in to the Antigravity CLI (`agy`) for the coach, or install
[Ollama](https://ollama.com) with `qwen2.5:3b` for offline explanations.

**Phone:** turn on **Settings > Allow phones to connect** in the desktop app (or start the hub with
`.\start_hub.ps1 -Lan`), then pair with the six-digit code shown on the PC. Each phone gets its own
token, and you can remove a phone from the same Settings page.

## 🧠 Under the hood

| Folder | What it does |
|---|---|
| `hub/` | Python (FastAPI) service: game import, Stockfish review, coach, SQLite |
| `app/` | Flutter app for desktop and phone |
| `packages/chess_core/` | Pure Dart models, hub client and replay logic |

<details>
<summary><b>How moves are graded</b></summary>

- Move classes use chess.com's published expected-points bands. A Blunder must also lose material or
  allow mate.
- Brilliant, Great and Miss are reconstructions, because chess.com does not publish those rules.
- Accuracy uses Lichess's open formula.
- The local language model never judges moves. It only rewords engine facts.

</details>

<details>
<summary><b>Privacy and security</b></summary>

- Your database stays in `hub/data/` on your PC.
- The hub contacts chess.com and Lichess for games and opening data. The coaching agent sends the
  positions and game data it reads to its model provider.
- The hub listens only on this PC unless you allow phones to connect.
- Requests from the same PC are trusted only when they name a local host and carry the app's
  header, so websites cannot drive the hub. Other devices need their own pairing token, which
  the PC can revoke. The engine path and Ollama address can only be changed on the PC.
- Traffic is plain HTTP. Use a trusted network or a VPN such as Tailscale, and never expose port
  8765 to the internet.

</details>

<details>
<summary><b>Tests</b></summary>

```powershell
cd hub; .\.venv\Scripts\python -m unittest discover tests
```

```powershell
cd packages/chess_core; dart test
```

</details>

## 📄 License

[GPL-3.0](LICENSE). Built on [chessground](https://pub.dev/packages/chessground),
[dartchess](https://pub.dev/packages/dartchess) and
[python-chess](https://github.com/niklasf/python-chess). Not affiliated with chess.com or Lichess.
