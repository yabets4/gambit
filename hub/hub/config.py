"""Hub configuration: paths and user settings stored as JSON."""
from __future__ import annotations

import json
import secrets
import threading
from pathlib import Path
from typing import Any, Dict

HUB_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = HUB_DIR / "data"
ENGINES_DIR = HUB_DIR / "engines"
OPENINGS_DIR = DATA_DIR / "openings"
DB_PATH = DATA_DIR / "trainer.db"
SETTINGS_PATH = DATA_DIR / "settings.json"
TOKEN_PATH = DATA_DIR / "token.txt"

USER_AGENT = "personal-chess-trainer/0.1"

DEFAULTS: Dict[str, Any] = {
    "chesscom_username": "",
    "lichess_username": "",
    # Engine. Path is auto-detected under hub/engines if left empty.
    "stockfish_path": "",
    "engine_threads": 3,
    "engine_hash_mb": 256,
    # Nodes per position for game review. Fixed nodes keep results reproducible.
    "review_nodes": 400_000,
    "review_multipv": 3,
    # Local LLM used only to put engine facts into words.
    "ollama_url": "http://127.0.0.1:11434",
    "ollama_model": "qwen2.5:3b",
    # Layers kept on the GPU. 32 of qwen2.5:3b's 37 fits a 2 GB GTX 860M (~8 tok/s);
    # all 37 spills into shared memory and gets slower. -1 = let Ollama decide.
    "ollama_gpu_layers": 32,
    # Coach brain: a coding agent you already have signed in, with Stockfish as its tool.
    # 'opencode' | 'agy' | 'local' (the Ollama model above).
    "coach_backend": "agy",  # agy: the hub approves every command (OpenCode is disabled, see agent.py)
    "opencode_model": "opencode/deepseek-v4.1-flash-free",
    "agy_model": "gemini-3.8-flash-medium",
    # Optional personal Lichess token: unlocks the Lichess (non-masters) opening explorer.
    "lichess_token": "",
}

_lock = threading.Lock()


def _ensure_dirs() -> None:
    for d in (DATA_DIR, ENGINES_DIR, OPENINGS_DIR):
        d.mkdir(parents=True, exist_ok=True)


def load_settings() -> Dict[str, Any]:
    _ensure_dirs()
    with _lock:
        data: Dict[str, Any] = dict(DEFAULTS)
        if SETTINGS_PATH.exists():
            data.update(json.loads(SETTINGS_PATH.read_text(encoding="utf-8")))
        return data


def save_settings(update: Dict[str, Any]) -> Dict[str, Any]:
    current = load_settings()
    for key, value in update.items():
        if key in DEFAULTS:
            current[key] = value
    with _lock:
        SETTINGS_PATH.write_text(json.dumps(current, indent=2), encoding="utf-8")
    return current


def hub_token() -> str:
    """Token other devices (phone, laptop) must send. Localhost needs none."""
    _ensure_dirs()
    if not TOKEN_PATH.exists():
        TOKEN_PATH.write_text(secrets.token_urlsafe(24), encoding="utf-8")
    return TOKEN_PATH.read_text(encoding="utf-8").strip()


def find_stockfish(settings: Dict[str, Any]) -> str:
    configured = settings.get("stockfish_path") or ""
    if configured and Path(configured).exists():
        return configured
    for exe in sorted(ENGINES_DIR.rglob("stockfish*.exe")) + sorted(ENGINES_DIR.rglob("stockfish*")):
        if exe.is_file() and (exe.suffix in (".exe", "")):
            return str(exe)
    return ""
