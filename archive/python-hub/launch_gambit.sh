#!/usr/bin/env sh
# Start the Gambit desktop app (Linux) from a source checkout. The app starts its own hub.
#   (cd app && flutter build linux)   first, if the binary is missing.
root="$(cd "$(dirname "$0")" && pwd)"
exe="$(find "$root/app/build/linux" -path '*release/bundle/chess_trainer' -type f 2>/dev/null | head -n 1)"
if [ -z "$exe" ]; then
  echo "Gambit is not built yet. Run: cd app && flutter build linux"
  exit 1
fi
GAMBIT_HUB_DIR="$root/hub" exec "$exe"
