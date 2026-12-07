"""Gambit's data tools for the coding-agent sandbox. Run with no arguments for the list."""
import sys
from pathlib import Path

HUB = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(HUB))

from hub import gambit_tools  # noqa: E402


def main() -> None:
    if len(sys.argv) < 2:
        print(gambit_tools.HELP)
        return
    print(gambit_tools.run(sys.argv[1], sys.argv[2:]))


if __name__ == "__main__":
    main()
