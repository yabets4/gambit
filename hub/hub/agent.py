"""Coding-agent coach: drives OpenCode or Antigravity (agy) with Stockfish as its only tool.

Same idea as OpenResearch: the hub has no strong model of its own. It runs an agent CLI the
user already has signed in, inside a sandbox folder (hub/data/agent_work) whose config only
lets the agent run `python sf.py ...` (Stockfish). The agent checks every idea with Stockfish
before it writes, so explanations, new repertoire lines and insights stay grounded.

Backends:
  agy       `agy acp`       } both over the Agent Client Protocol (JSON-RPC on stdio). The hub
  opencode  `opencode acp`  } answers every permission request and allows only sf.py commands.
            (`opencode run --standalone` ignored opencode.json's bash rules, so it is not used.)
  local     the small Ollama model (explain.py), used when no agent works.
"""
from __future__ import annotations

import json
import queue
import re
import shutil
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

from . import db
from .config import DATA_DIR, HUB_DIR, load_settings

WORK = DATA_DIR / "agent_work"
RESEARCH = DATA_DIR / "agent_research"      # same, plus web search for building courses
DEFAULT_OPENCODE_MODEL = "opencode/deepseek-v4.1-flash-free"
SF_ALLOWED = re.compile(r"^\s*(python|py)(\.exe)?\s+(sf|gb)\.py(\s|$)")   # gb.py: Gambit's data tools
SHELL_META = re.compile(r"[;&|<>`$%^\r\n(){}]|\.\.")   # chaining, redirects, expansion, parent dirs


CHAIN = re.compile(r"\s*(?:&&|;)\s*")


def sf_command_ok(command: str) -> bool:
    """True only for `python sf.py ...` / `python gb.py ...` calls, optionally chained with ; or &&
    (each part checked). gb.py exists only in Gambit's sandbox."""
    parts = CHAIN.split(command.strip())
    return bool(parts) and all(SF_ALLOWED.match(p) and not SHELL_META.search(p) for p in parts)


# Every OpenCode tool is set to "ask": over ACP each request comes to the hub, which allows only
# sf.py commands (and web search while building courses). Static allow/deny rules in opencode.json
# were not enforced in `opencode run --standalone`, so the hub never relies on them.
OPENCODE_TOOLS = ("edit", "read", "glob", "grep", "list", "task", "external_directory", "webfetch",
                  "websearch", "bash", "todowrite", "skill", "codesearch", "lsp")


AGENTS_MD = """# Chess coach sandbox

You are a chess coach. Your only tool is Stockfish, through this shell command:

  python sf.py eval  "<fen>"                 evaluation + best line
  python sf.py lines "<fen>" [n]             top n moves with lines
  python sf.py play  "<fen>" <san> [san...]  play moves, see the new FEN and eval
  python sf.py check "<fen>" <san>           how much a move loses vs the best
  python sf.py legal "<fen>"                 legal moves
  python sf.py explorer "<fen>"              what masters played here, with results

Rules:
- Never trust your own chess calculation. Check every concrete claim (a tactic, a threat,
  "this wins material", "this is better") with sf.py before you write it.
- Evaluations are from White's side in pawns.
- Run ONE sf.py command per shell call. Do not chain commands, do not edit files and do not
  run any other command: the hub refuses them.
"""


def ensure_workdir() -> None:
    for d, web in ((WORK, False), (RESEARCH, True)):
        _write_sandbox(d, web)


def _write_sandbox(work: Path, web: bool) -> None:
    WORK = work
    WORK.mkdir(parents=True, exist_ok=True)
    py = HUB_DIR / ".venv" / "Scripts" / "python.exe"
    if not py.exists():
        py = Path(sys.executable)
    (WORK / "sf.py").write_text(
        '"""Stockfish tool. Run: python sf.py (no args) for help."""\n'
        "import subprocess, sys\n"
        f"sys.exit(subprocess.call([{str(py)!r}, {str(HUB_DIR / 'hub' / 'agent_tools' / 'sf.py')!r}, *sys.argv[1:]]))\n",
        encoding="utf-8")
    cfg = {
        "$schema": "https://opencode.ai/config.json",
        "model": load_settings().get("opencode_model") or DEFAULT_OPENCODE_MODEL,
        "permission": {k: "ask" for k in OPENCODE_TOOLS},
    }
    (WORK / "opencode.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    (WORK / "AGENTS.md").write_text(AGENTS_MD, encoding="utf-8")


class AgentError(RuntimeError):
    pass


def _which(name: str) -> Optional[str]:
    return shutil.which(name) or shutil.which(name + ".cmd") or shutil.which(name + ".exe")


# ---------------- agents over the Agent Client Protocol ----------------

class _Acp:
    """Minimal ACP client: initialize, new session, one prompt, answer permission requests."""

    def __init__(self, args: List[str], work: Path, web: bool, name: str = "agent",
                 on_step: Optional[Callable[[Dict[str, Any]], None]] = None,
                 on_text: Optional[Callable[[str], None]] = None):
        self.work, self.web, self.name = work, web, name
        self.on_step, self.on_text = on_step, on_text
        self.p = subprocess.Popen(args, cwd=str(work), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, encoding="utf-8", errors="replace", bufsize=1,
                                  creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        self.next_id = 0
        self.lines: "queue.Queue[Optional[str]]" = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        self.text: List[str] = []
        self.tools: List[Dict[str, Any]] = []
        self.permissions: List[Dict[str, Any]] = []

    def _read(self) -> None:
        for line in self.p.stdout:  # type: ignore[union-attr]
            self.lines.put(line)
        self.lines.put(None)

    def _send(self, obj: Dict[str, Any]) -> None:
        self.p.stdin.write(json.dumps(obj) + "\n")  # type: ignore[union-attr]
        self.p.stdin.flush()  # type: ignore[union-attr]

    def request(self, method: str, params: Dict[str, Any], deadline: float) -> Dict[str, Any]:
        self.next_id += 1
        rid = self.next_id
        self._send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
        while True:
            left = deadline - time.time()
            if left <= 0:
                raise AgentError(f"{self.name} timed out")
            try:
                line = self.lines.get(timeout=left)
            except queue.Empty:
                raise AgentError(f"{self.name} timed out")
            if line is None:
                raise AgentError(f"{self.name} exited")
            try:
                msg = json.loads(line)
            except ValueError:
                continue                   # banners and notices
            if msg.get("id") == rid and "method" not in msg:
                if "error" in msg:
                    raise AgentError(str(msg["error"].get("message")))
                return msg.get("result") or {}
            self._handle(msg)

    def _handle(self, msg: Dict[str, Any]) -> None:
        method = msg.get("method")
        params = msg.get("params") or {}
        if method == "session/update":
            up = params.get("update") or {}
            kind = up.get("sessionUpdate")
            if kind == "agent_message_chunk":
                c = up.get("content") or {}
                if c.get("type") == "text":
                    self.text.append(c.get("text", ""))
                    if self.on_text:
                        self.on_text("".join(self.text))
            elif kind in ("tool_call", "tool_call_update") and up.get("rawInput"):
                self.tools.append({"input": json.dumps(up.get("rawInput"))[:500]})
        elif method == "session/request_permission":
            call = params.get("toolCall") or {}
            raw = call.get("rawInput") or {}
            command = raw.get("command") or raw.get("CommandLine") or raw.get("cmd") or ""
            if isinstance(command, list):
                command = " ".join(map(str, command))
            ok = bool(command) and sf_command_ok(str(command))
            if not command and self.web and call.get("kind") in ("search", "fetch", "think"):
                ok = True                  # course research may search the web
            options = params.get("options") or []
            want = "allow_once" if ok else "reject_once"
            choice = next((o for o in options if o.get("kind") == want), None)
            if choice is None and not ok:
                choice = next((o for o in options if str(o.get("kind", "")).startswith("reject")), None)
            outcome = ({"outcome": "selected", "optionId": choice["optionId"]} if choice
                       else {"outcome": "cancelled"})
            if self.text and not self.text[-1].endswith("\n"):
                self.text.append("\n\n")    # text before and after a tool call are separate paragraphs
            self.permissions.append({"kind": call.get("kind"), "command": str(command)[:300], "allowed": ok})
            if self.on_step:
                self.on_step({"kind": call.get("kind"), "command": str(command)[:300], "allowed": ok,
                              "title": call.get("title")})
            self._send({"jsonrpc": "2.0", "id": msg.get("id"), "result": {"outcome": outcome}})
        elif "id" in msg and method:      # anything else the agent asks: refuse
            self._send({"jsonrpc": "2.0", "id": msg["id"],
                        "error": {"code": -32601, "message": "not supported by the chess hub"}})

    def close(self) -> None:
        try:
            self.p.kill()
        except Exception:
            pass


ACP_ARGS = {"agy": ["acp", "--disable-telemetry"], "opencode": ["acp"]}


def _run_acp(backend: str, prompt: str, timeout: int, work: Path = WORK,
             web: bool = False, on_step: Optional[Callable[[Dict[str, Any]], None]] = None,
             on_text: Optional[Callable[[str], None]] = None) -> Tuple[str, List[Dict[str, Any]]]:
    exe = _which(backend)
    if not exe:
        raise AgentError(f"{backend} is not installed")
    deadline = time.time() + timeout
    acp = _Acp([exe, *ACP_ARGS[backend]], work, web, backend, on_step, on_text)
    try:
        acp.request("initialize", {"protocolVersion": 1, "clientCapabilities": {
            "fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False}}, deadline)
        sess = acp.request("session/new", {"cwd": str(work), "mcpServers": []}, deadline)
        prompt_text = prompt
        for _ in range(3):
            denied_before = sum(not p["allowed"] for p in acp.permissions)
            acp.request("session/prompt", {"sessionId": sess["sessionId"],
                                           "prompt": [{"type": "text", "text": prompt_text}]}, deadline)
            denied = sum(not p["allowed"] for p in acp.permissions) - denied_before
            if "".join(acp.text).strip() or not denied:
                break
            # A refused command ends agy's turn. Tell it why and let it carry on in the same session.
            last = next(p for p in reversed(acp.permissions) if not p["allowed"])
            prompt_text = (f"The hub refused this command: {last['command'][:200]}\n"
                           "Only single `python sf.py ...` (or `python gb.py ...`) calls are allowed (one command per call, no chaining, "
                           "no other programs). Continue the original task from where you stopped.")
        text = "".join(acp.text).strip()
        if not text:
            raise AgentError(f"{backend} gave no answer")
        return text, acp.tools
    finally:
        acp.close()


# ---------------- public API ----------------

BACKENDS = ("agy", "opencode")


def backends() -> Dict[str, Any]:
    s = load_settings()
    return {
        "selected": s.get("coach_backend", "agy"),
        "opencode": {"installed": bool(_which("opencode")),
                     "model": s.get("opencode_model") or DEFAULT_OPENCODE_MODEL},
        "agy": {"installed": bool(_which("agy"))},
    }


def ask(prompt: str, timeout: int = 240, web: bool = False) -> Dict[str, Any]:
    """Run one agent turn with the agent picked in Settings (agy or OpenCode).

    Both run over ACP: they ask the hub before every command, edit and read, and the hub allows
    only `python sf.py ...` calls (plus web search when building courses).
    """
    backend = load_settings().get("coach_backend", "agy")
    if backend not in BACKENDS:
        raise AgentError("the coach is set to Offline: pick Antigravity or OpenCode in Settings")
    ensure_workdir()
    work = RESEARCH if web else WORK
    t0 = time.time()
    try:
        text, tools = _run_acp(backend, prompt, timeout, work, web)
    except AgentError as e:
        raise AgentError(f"{backend}: {e}")
    return {"text": text, "tools": tools, "backend": backend, "seconds": round(time.time() - t0, 1)}


# ---------------- cache ----------------

def cache_get(key: str) -> Optional[Dict[str, Any]]:
    row = db.conn().execute("SELECT data FROM agent_cache WHERE key = ?", (key,)).fetchone()
    return json.loads(row["data"]) if row else None


def cache_put(key: str, data: Dict[str, Any]) -> None:
    c = db.conn()
    c.execute("INSERT OR REPLACE INTO agent_cache (key, data, created_at) VALUES (?, ?, ?)",
              (key, json.dumps(data), db.now()))
    c.commit()


# ---------------- agent worker (separate from the engine worker) ----------------

_q: "queue.Queue[Tuple[int, Callable[[int], None]]]" = queue.Queue()
_started = False


def enqueue(kind: str, fn: Callable[[int], None], ref: Optional[str] = None) -> int:
    job_id = db.create_job(kind, ref)
    _q.put((job_id, fn))
    _start()
    return job_id


def _worker() -> None:
    while True:
        job_id, fn = _q.get()
        db.update_job(job_id, status="running", message="agent is thinking")
        try:
            fn(job_id)
        except Exception as e:
            traceback.print_exc()
            db.update_job(job_id, status="error", message=f"{type(e).__name__}: {e}"[:500])
        finally:
            _q.task_done()


def _start() -> None:
    global _started
    if not _started:
        threading.Thread(target=_worker, name="agent-worker", daemon=True).start()
        _started = True
