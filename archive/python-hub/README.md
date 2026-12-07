# Archived: the Python hub

Gambit used to run its analysis in this Python server (`hub/`), started by `launch_gambit.*`.
Since v1.0 everything runs inside the app itself (`packages/chess_core`, Dart), on the PC and
on the phone, so **the app no longer uses anything in this folder**.

It is kept for reference and for the parity tools (`hub/tools/export_parity.py`) that checked
the Dart port move by move. A desktop app started for the first time copies an old
`hub/data/trainer.db`, its settings and its Stockfish over, so nothing is lost.
