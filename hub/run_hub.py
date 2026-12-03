"""Start the hub. Default: only this PC can connect.

    python run_hub.py            # 127.0.0.1:8765
    python run_hub.py --lan      # also reachable from phone/laptop (paired devices only)
"""
import argparse
import sys
from pathlib import Path

# pythonw.exe (no console) has no stdout/stderr, and uvicorn's logging crashes on start.
# Send output to data/hub.log instead.
if sys.stdout is None or sys.stderr is None:
    _log = open(Path(__file__).resolve().parent / "data" / "hub.log", "a", buffering=1, encoding="utf-8")
    sys.stdout = sys.stdout or _log
    sys.stderr = sys.stderr or _log

import uvicorn  # noqa: E402

from hub import config  # noqa: E402

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--lan", action="store_true", help="listen on all interfaces")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    if args.lan:
        config.hub_token()  # make sure it exists
        print("LAN mode: pair phones from the app (Settings > Pair a phone).")
    uvicorn.run("hub.server:app", host="0.0.0.0" if args.lan else "127.0.0.1", port=args.port)
