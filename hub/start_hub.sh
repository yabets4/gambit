#!/usr/bin/env sh
# Start the Gambit hub on this machine (Linux/macOS).
#   ./start_hub.sh          only this machine can connect
#   ./start_hub.sh --lan    paired phones can connect too
cd "$(dirname "$0")" || exit 1
exec ./.venv/bin/python run_hub.py "$@"
