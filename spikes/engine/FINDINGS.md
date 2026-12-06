# Engine spike findings

Status: **code written, analysed, unit-tested. Nothing built or run on a device.**
The session owner said "don't build any app", so no `flutter build` / `flutter run` was executed.
Everything marked UNVERIFIED needs one build pass later.

## What was done

- `flutter analyze`: clean. `flutter test`: 3/3 pass (UCI parser + multipv collector, FEN validation, cloud-eval client).
- Cloud-eval test uses a mock HTTP client: 404 returns null, 429 triggers one 60 s wait then retry, requests are serial, UA is `Gambit/<version> (+<repo url>)`, `multiPv=3` sent. Not tested against the live Lichess API.
- Desktop UCI wrapper not run against a real SF19 binary (needs a download, not done).

## Confirmed package versions (resolved by `pub add`, Flutter 3.47.7, Dart ^3.13)

| package | version |
|---|---|
| multistockfish | 0.7.1 (+ multistockfish_chess 0.7.1, _light 0.2.1, _variant 0.5.1) |
| dartchess | 0.15.0 |
| sqlite3 | 3.9.3 |
| sqlite3_flutter_libs | 0.6.0+eol |
| flutter_secure_storage | 11.2.0 |
| shelf | 1.4.3 |
| http / crypto | 1.6.0 / 3.0.8 |

All resolve together with no conflicts. Platforms scaffolded: android, windows, linux.

## Findings

1. **multistockfish is Android + iOS only** (`platforms:` in its pubspec). It will not compile into the Windows/Linux runner. Desktop must use the UCI subprocess path (`lib/src/desktop_uci.dart`). Plan matches this. Keep `multistockfish` out of desktop-only builds if the plugin registrant complains (UNVERIFIED; Flutter normally ignores plugins that lack a platform).
2. **No prebuilt engine binaries**: multistockfish compiles Stockfish from C++ source with CMake/NDK during the Android build (`-O3`, NEON, ABIs `arm64-v8a`, `armeabi-v7a`, `x86_64`, minSdk 21). Consequences: first Android build needs the NDK and takes a while; APK size cannot be read from the package. The `light` flavor embeds a 1.11 MB net (`nn-61e7af4bb97d.nnue`).
3. **`sqlite3_flutter_libs` is marked `+eol`**. sqlite3 3.x ships its native library via build hooks, so the libs package is likely unnecessary and can be dropped (UNVERIFIED until a build). Check that the Windows/Linux/Android builds find sqlite without it; if so, remove it from the real app.
4. `flutter_secure_storage` 11.2.0 pulls Tink on Android (minSdk 24 from sqlite3_flutter_libs, likely similar here). Set `minSdk` to 24 in the real app. Linux needs `libsecret-1-dev` + `libjsoncpp-dev` on the build machine.
5. `shelf` is pure Dart, no platform concern.
6. SF19 exits on bad FEN. `DesktopUci.analyse` validates with dartchess first (`isValidFen`, rejects syntax errors and illegal setups such as no kings), throws `FormatException` instead of sending it, and restarts the process and retries once if it dies mid-job. `MobileEngine` expects pre-validated FENs; on crash the handle goes to `StockfishState.error` and the caller must `Stockfish.create` again (restart logic for mobile not written).
7. multistockfish allows one live engine per flavor.

## Blockers on this machine

- **Android licences not accepted** (`flutter doctor`): needs `flutter doctor --android-licenses`, a user action. Android SDK is at `D:\Android\Sdk` (platform 36, build-tools 36). NDK presence not checked.
- **No emulator or device** attached (Windows/Chrome/Edge only). nodes/s on phone cannot be measured here.
- Disk is tight (C ~3.8 GB free, D ~12.9 GB free when checked). An Android build (Gradle cache + NDK + CMake objects) needs several GB.

## APK size per ABI

NOT MEASURED. Rough expectation (estimate, not data): Flutter release APK baseline ~7-9 MB per ABI, plus Stockfish native lib ~1-2 MB, plus sqlite ~1 MB, so about 10-14 MB per ABI split. Run `flutter build apk --release --split-per-abi` to confirm.

## Speed and node budgets (ESTIMATES, no measurement)

Typical SF NNUE on a modern phone arm64 core: ~0.4-1 M nodes/s/thread. Budgets below target roughly 1-2 s per position with MultiPV 3, assuming 2 threads. Desktop dev box is an i7-5500U (2c/4t, AVX2): expect ~0.8-1.2 M nodes/s with 2 threads.

| target | MultiPV | node budget | wall time (est.) |
|---|---|---|---|
| phone, review (per move) | 3 | 300k | 1-2 s |
| phone, interactive analysis | 3 | 1M, then user can extend | 3-5 s |
| desktop, review (per move) | 3 | 1M | 1-2 s |
| desktop, deep/background | 3 | 5M | 5-8 s |

Since cloud-eval usually returns depth 30+ for common positions, local nodes are only spent on cache+cloud misses (mostly later in games). Re-measure with the harness in `lib/main.dart` (prints n/s per FEN on Android) and adjust.

## Recommended next steps

1. User runs `flutter doctor --android-licenses`, plugs in a phone or creates an AVD.
2. One build pass: `flutter build apk --release --split-per-abi`, `flutter build windows`, `flutter build linux` (Linux needs a Linux host or WSL), then record sizes and n/s here.
3. Pin the real SF19 release URL and SHA-256 in an `EngineAsset` (stub in `engine_download.dart` does consent check, temp file, hash verify, rename; archive extraction not implemented).
4. Replace `OWNER` in `CloudEvalClient.repoUrl` with the real repo URL.

## Layout

- `lib/src/position_eval.dart` — `PositionEval`, `PvLine`, info-line parser, `EvalCollector`
- `lib/src/cloud_eval.dart` — Lichess client
- `lib/src/desktop_uci.dart` — subprocess wrapper + `isValidFen`
- `lib/src/engine_download.dart` — consent-gated download stub
- `lib/src/mobile_engine.dart` — multistockfish wrapper
- `lib/main.dart` — smoke page touching sqlite3, secure storage, shelf, engines
