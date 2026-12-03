# Cross-platform stack for a chess app (Android, iOS, Windows, macOS, Linux), as of Nov 2026

Research date: 2026-11-23. Scope: one codebase for 5 targets, with chess libraries, storage/sync, Stockfish and LLM integration. Many 2026 "framework comparison" articles are vendor or SEO blogs with inconsistent numbers. Where they are used, they are marked as directional only.

## 1. Framework maturity per target, Linux quality, performance, size, native/FFI

### Takeaway
Flutter is the only option where all 5 targets are first-class and that a major chess app (Lichess) runs on in production. Compose Multiplatform is the closest rival: iOS went stable in 2025 and desktop covers Windows, macOS and Linux. Tauri 2 is excellent on desktop, but its mobile side is younger and it cannot run a Stockfish sidecar binary on mobile. React Native has no maintained Linux target. Avalonia 12 covers all 5 targets, but its chess ecosystem is thin.

### Cited Findings
**Flutter**
- Lichess's official app uses Flutter 3.50.0 / Dart ^3.14.0 (pubspec of lichess-org/mobile, app version 0.31.8). — [lichess mobile pubspec.yaml](https://raw.githubusercontent.com/lichess-org/mobile/main/pubspec.yaml)
- The Lichess repo is a Flutter project targeting iOS and Android. It uses Riverpod (state), Freezed (immutable data) and build_runner code generation. — [lichess-org/mobile CLAUDE.md](https://raw.githubusercontent.com/lichess-org/mobile/main/CLAUDE.md)
- The Lichess wiki has a Linux build note: Linux devs should install Flutter manually, because the snap install has an issue when building Stockfish. — [Lichess mobile wiki: Setting up device emulators](https://github.com/lichess-org/mobile/wiki/Setting-up-device-emulators)
- Flutter desktop is described as stable since 2022 and production-ready in 2026. One less reliable source still calls Flutter Linux "experimental" and cites a nonexistent "Flutter 4.0", so disregard that claim. — [fyrosofttech 2026](https://fyrosofttech.com/blog/cross-platform-desktop-apps-2026/); contradicted by [johal.in (unreliable)](https://johal.in/comparison-tauri-20-vs-flutter-40-desktop-cross-platform-comparison/)
- Directional size and memory figures for desktop: Flutter installer roughly 15-80 MB depending on source, Tauri about 5 MB, Electron the heaviest. Idle memory is quoted as Electron ~180 MB, Tauri ~45 MB, Flutter ~90 MB. — [rustify.rs Tauri vs Flutter 2026](https://rustify.rs/articles/rust-tauri-vs-flutter-2026); [kanopylabs](https://kanopylabs.com/blog/tauri-vs-electron-vs-flutter-desktop-apps); [youngju.dev desktop frameworks 2026](https://www.youngju.dev/blog/culture/2026-05-14-desktop-app-frameworks-2026-tauri-electron-wails-compose-multiplatform-maui-flutter-comparison-deep-dive-2026.en)
- Flutter renders itself, so visuals are consistent across platforms. Tauri depends on the OS webview: WebView2 on Windows, WebKit on macOS, WebKitGTK on Linux, each with different performance. — [rustify.rs](https://rustify.rs/articles/rust-tauri-vs-flutter-2026)

**Tauri 2**
- Tauri 2.0 went stable in October 2024 and added iOS and Android. Not all official plugins were mobile-compatible at launch. — [AlternativeTo news](https://alternativeto.net/news/2024/10/tauri-2-0-enhances-cross-platform-app-development-with-mobile-support-and-improved-plugins)
- A July 2026 post puts Tauri on the 2.11 line (2.11.5, 1 Jul 2026). It calls desktop mostly sound and says mobile support is newer than the desktop path. — [mayhemcode Jul 2026](https://www.mayhemcode.com/2026/07/build-mobile-and-desktop-apps-from-one.html)
- En Croissant's Cargo.toml already uses tauri 2.12.4, so 2.12.x exists by late 2026. — [En Croissant Cargo.toml](https://raw.githubusercontent.com/franciscoBSalgueiro/en-croissant/master/src-tauri/Cargo.toml)
- The 2024 beta-era review listed missing mobile features (camera, gallery, sharing). — [Medium: Tauri v2 One Codebase 4 All?](https://medium.com/andamp/tauri-v2-one-codebase-4-all-909a07e9c827)
- Sidecars (bundled external binaries, the usual way to ship Stockfish on desktop) are not supported on mobile, according to a contributor in issue #9774. The binary is not included in the APK/AAB. — [tauri issue #9774](https://WWW.GITHUB.COM/tauri-apps/tauri/issues/9774); desktop sidecar docs: [v2.tauri.app/develop/sidecar](https://v2.tauri.app/develop/sidecar)

**React Native (+ desktop)**
- React Native Windows 0.85 is current. It requires VS 2026, .NET 10 and WinAppSDK 1.8. 0.82 moved to Fabric-only. — [MS devblog RNW 0.85](https://devblogs.microsoft.com/react-native/react-native-windows-v0-85-is-here/); [RNW 0.82](https://devblogs.microsoft.com/react-native/%f0%9f%9a%80react-native-windows-v0-82-is-here/)
- Microsoft also maintains react-native-macos. — [microsoft.github.io/react-native-windows](https://microsoft.github.io:443/react-native-windows)
- Linux: one comparison says no maintained project offers Linux desktop. Callstack claims Windows, macOS and Linux reach. Treat Linux as unsupported. — [platform.uno 2026](https://platform.uno/articles/best-cross-platform-frameworks-2026/); contradicted by [Callstack desktop](https://www.callstack.com/insights/desktop-development)
- React moved to the React Foundation under the Linux Foundation in Feb 2026. — [heise RN 0.85](https://heise.de/-11258964)

**Kotlin / Compose Multiplatform (CMP)**
- CMP 1.8.0 (May 2025) made iOS stable and production-ready. — [JetBrains blog](https://blog.jetbrains.com/kotlin/2025/05/compose-multiplatform-1-8-0-released-compose-multiplatform-for-ios-is-stable-and-production-ready/)
- The official FAQ marks Android, iOS and desktop as Stable. Desktop builds for Windows, macOS and Linux. — [KMP FAQ](https://kotlinlang.org/docs/multiplatform/faq.html); [supported platforms](https://kotlinlang.org/docs/multiplatform/supported-platforms.html); [CMP get started](https://kotlinlang.org/compose-multiplatform/)
- 1.10.x shipped in early 2026 and 1.11 was in alpha in Jan 2026. The changelog includes Linux-specific fixes, such as WindowDraggableArea with JetBrains Runtime. — [CMP CHANGELOG mirror](https://gitcode.com/GitHub_Trending/co/compose-multiplatform/blob/9fd1a5c28934a02a073bfddfc6b5a22c6f2ad465/CHANGELOG.md)
- Desktop CMP bundles a JVM runtime, so installers are about 50-150 MB (directional). — [youngju.dev](https://www.youngju.dev/blog/culture/2026-05-14-desktop-app-frameworks-2026-tauri-electron-wails-compose-multiplatform-maui-flutter-comparison-deep-dive-2026.en)
- iOS and macOS builds need Apple hardware. This is true for every stack. — [KMP FAQ](https://kotlinlang.org/docs/multiplatform/faq.html)

**.NET MAUI / Avalonia**
- Avalonia 12 supports Windows, macOS, Linux, iOS and Android. It adds touch-first navigation for mobile, a rebuilt Android backend, native Wayland and a Linux accessibility backend. — [avaloniaui.net](https://avaloniaui.net/avalonia); [Avalonia 12 blog](https://avaloniaui.net/blog/avalonia-12)
- The docs page still says X11 is used and Wayland is in private preview. This conflicts with the v12 marketing. — [Avalonia supported platforms](https://docs.avaloniaui.net/docs/supported-platforms)
- Avalonia mobile needs .NET 10. NuGet lists Avalonia 12.1.x. — [docs](https://docs.avaloniaui.net/docs/supported-platforms); [NuGet Avalonia](https://packages.nuget.org/packages/Avalonia)
- MAUI has no Linux target. Avalonia previewed a MAUI backend on .NET 11 (Mar 2026) that adds Linux and WASM. The Register expects low adoption. — [The Register Mar 2026](https://theregister.com/2026/03/23/maui_linux_avalonia); [The Register Nov 2025](https://www.theregister.com/2025/11/13/dotnet_maui_linux_avalonia/)

**Capacitor / Electron**
- Electron is the heaviest desktop option, at about 180 MB idle memory and large bundles (directional). — [rustify.rs](https://rustify.rs/articles/rust-tauri-vs-flutter-2026)

### Inferences
- Ranking for "5 targets, one codebase" in Nov 2026: Flutter > Compose Multiplatform > Avalonia 12 > Tauri 2 (desktop strong, mobile weaker) > Capacitor (mobile) + Electron (desktop), which shares a web UI but is two shells > React Native (no Linux).
- Tauri can still reach mobile Stockfish. Compile Stockfish as a static library linked into the Rust core, or use a Rust-native engine. Both mean extra build work on iOS. No sidecar route exists.
- The JVM size and startup cost of desktop CMP is acceptable for a chess trainer, but the chess library gap (section 2) is the bigger cost.

### Gaps
- No primary 2026 benchmark covering all stacks on Linux. Size and memory numbers come from secondary blogs and conflict.
- I could not confirm whether Tauri closed its mobile plugin gaps (camera, share) by late 2026.
- I did not research Capacitor's 2026 status or Electron on Linux (Wayland) in depth.

## 2. Chess libraries per stack

### Takeaway
Flutter and JS/TS have the richest, Lichess-maintained chess stacks. Rust has shakmaty, which is solid and used by Lichess servers and En Croissant. Kotlin and .NET have only small community libraries. Most Lichess libraries are GPL-3.0. That matters if the app will ever be closed-source.

### Cited Findings
- Flutter: Lichess app dependencies are `dartchess ^0.15.0` (rules, PGN, FEN), `chessground ^11.1.0` (board UI), `multistockfish ^0.7.0`, `lc0 ^0.1.0` and `flutter_onnxruntime ^1.9.0`. The last two suggest Leela/NN inference on device. — [lichess pubspec](https://raw.githubusercontent.com/lichess-org/mobile/main/pubspec.yaml)
- The Flutter chessground package depends on dartchess and is GPL-3.0. It has no chess logic of its own (variant-agnostic), and provides themes, Lichess piece sets and drag and drop. — [pub.dev chessground](https://pub.dev/packages/chessground); [docs](https://pub.dev/documentation/chessground/latest/)
- Rust: En Croissant (v0.16.1, GPL-3.0) uses `shakmaty 0.30.0`, `pgn-reader 0.29.0`, a forked `vampirc-uci` (UCI protocol), `polyglot-book-rs` (opening books), `rusqlite 0.41.1` (bundled), `duckdb` and `candle-core/candle-nn 0.11` (ML). — [En Croissant Cargo.toml](https://raw.githubusercontent.com/franciscoBSalgueiro/en-croissant/master/src-tauri/Cargo.toml)
- En Croissant is TypeScript/React + Rust on Tauri. Its features include a game database and analysis of games imported from lichess.org and chess.com. — [ecosyste.ms entry](https://awesome.ecosyste.ms/projects/github.com%2FfranciscoBSalgueiro%2Fen-croissant)
- JS/TS libraries, listed from known repos (versions and licences not re-verified this session):
  - chess.js: move generation and validation, BSD-2. — [github.com/jhlywa/chess.js](https://github.com/jhlywa/chess.js)
  - chessops: Lichess TS rules, PGN and variants, GPL-3.0. — [github.com/niklasf/chessops](https://github.com/niklasf/chessops)
  - chessground: Lichess board, GPL-3.0. — [github.com/lichess-org/chessground](https://github.com/lichess-org/chessground)
  - cm-chessboard. — [github.com/shaack/cm-chessboard](https://github.com/shaack/cm-chessboard)
  - react-chessboard. — [github.com/Clariity/react-chessboard](https://github.com/Clariity/react-chessboard)

### Inferences
- Flutter gives the Lichess-grade board, rules and engine combination off the shelf, all maintained by Lichess.
- Tauri reuses the JS libraries (chessground, chessops) in the UI and shakmaty in Rust. En Croissant proves this works on desktop.
- With React Native, the web chessground does not run natively. Use react-native boards or a WebView.
- Kotlin and Avalonia need a hand-rolled board and rules, or a JVM library such as chesslib (not researched). Substantial extra work.
- GPL-3.0 is everywhere: dartchess, chessground, multistockfish, chessops and Stockfish. Plan on releasing the app as GPL, or keep the engine in a separate process or download.

### Gaps
- I did not verify dartchess's licence (likely GPL-3.0, as with other Lichess Dart packages) or a current Kotlin chess library such as bhlangonijr/chesslib.
- I did not confirm whether En Croissant has a mobile build. Its Cargo.toml shows no mobile config, which suggests desktop only.

## 3. Local storage and single-user sync

### Takeaway
SQLite is the common choice in every stack. Lichess uses sqflite + sqflite_common_ffi (desktop). En Croissant uses rusqlite + DuckDB. In Flutter, drift (typed SQLite) + PowerSync is the most official sync path. A self-hosted Supabase/Postgres backend or plain file sync of a SQLite/PGN file is enough for one user.

### Cited Findings
- Lichess mobile storage: `sqflite ^2.4.5`, `sqflite_common_ffi ^2.4.5`, `shared_preferences`, `flutter_secure_storage`. No drift. — [lichess pubspec](https://raw.githubusercontent.com/lichess-org/mobile/main/pubspec.yaml)
- The drift docs call PowerSync a sync solution with stable, official Flutter support. The PowerSync-Drift package (`drift_sqlite_async`) is Beta. PowerSync sponsors drift and employs its maintainer, so the recommendation has a conflict of interest. — [drift: backend sync](https://drift.simonbinder.eu/examples/server_sync); [PowerSync Flutter ORM docs](https://docs.powersync.com/client-sdks/orms/flutter-orm-support)
- ElectricSQL with a Dart client was discussed as an alternative in an older drift thread. — [drift discussion #2880](https://github.com/simolus3/drift/discussions/2880)
- Tauri/Rust: rusqlite (bundled) and DuckDB in En Croissant. — [En Croissant Cargo.toml](https://raw.githubusercontent.com/franciscoBSalgueiro/en-croissant/master/src-tauri/Cargo.toml)

### Inferences
- For one user, the simplest robust sync is append-only game and training records (PGN + JSON) with last-writer-wins, pushed to Supabase or self-hosted Postgres via PowerSync. A low-tech alternative is exporting a SQLite/PGN file to Syncthing or Dropbox-style folders. File sync risks DB corruption if two devices write at once, so sync export files, not the live DB.
- Isar is not recommended. It is not cited here, and its maintenance status should be checked before use.

### Gaps
- I did not research PowerSync self-host licensing or Supabase pricing for 2026, Isar's maintenance status, or SQLDelight (Kotlin) and Room KMP. Those are the Kotlin-side equivalents and were not verified.

## 4. Running Stockfish natively and running an LLM, per stack

### Takeaway
Flutter has a direct path on both sides. multistockfish (Lichess, Stockfish 19) covers mobile and desktop packages cover desktop. The llamadart package runs llama.cpp locally on all 5 targets, and any stack can call a cloud LLM over HTTP. Tauri uses sidecars on desktop only. Mobile Stockfish there needs static linking.

### Cited Findings
- multistockfish 0.7.0 (publisher lichess.org, GPL-3.0) bundles Stockfish 19 "light", which embeds a ~1 MB NNUE and needs no download. It also bundles full Stockfish 19, where you download the `.nnue` file and pass `nnuePath`, and Fairy-Stockfish for variants. Platforms listed: Android and iOS only. — [pub.dev multistockfish](https://pub.dev/packages/multistockfish)
- Flutter desktop Stockfish packages:
  - `stockfish_for_desktop` 0.1.1: Windows, Linux, macOS; GPL-3.0. — [pub.dev stockfish_for_desktop](https://pub.dev/packages/stockfish_for_desktop)
  - `stockfish_chess_engine` 0.8.x: Android, Windows, Linux; macOS added but "not tested" per its changelog. — [changelog](https://pub.dev/packages/stockfish_chess_engine/changelog); [score](https://pub.dev/packages/stockfish_chess_engine/score)
  - `stockfish` 1.x: Android and iOS only. — [pub.dev stockfish](https://pub.dev/packages/stockfish/score)
- Lichess also ships `lc0` and `flutter_onnxruntime`, which shows neural-net inference on device in Flutter is feasible. — [lichess pubspec](https://raw.githubusercontent.com/lichess-org/mobile/main/pubspec.yaml)
- Tauri desktop: sidecar binaries need target-triple names. Mobile is not supported. — [Tauri sidecar docs](https://v2.tauri.app/develop/sidecar); [issue #9774](https://WWW.GITHUB.COM/tauri-apps/tauri/issues/9774)
- En Croissant talks UCI via vampirc-uci from Rust and includes candle (a Rust ML framework). — [Cargo.toml](https://raw.githubusercontent.com/franciscoBSalgueiro/en-croissant/master/src-tauri/Cargo.toml)
- Local LLM in Flutter: `llamadart` runs GGUF via llama.cpp (plus LiteRT-LM bundles) on Android, iOS, macOS, Windows, Linux and web (web experimental), behind one Dart API. Other options: `llm_llamacpp` (single unverified uploader), `fllamer` (experimental), and mobile-only packages `mt_llmkit`, `llamafu`, `flutter_mind_local`. — [pub.dev llamadart](https://pub.dev/packages/llamadart); [llm_llamacpp](https://pub.dev/documentation/llm_llamacpp/latest/); [fllamer](https://pub.dev/packages/fllamer)

### Inferences
- Flutter engine plan: on mobile, use multistockfish. On desktop, either use stockfish_for_desktop or spawn an official Stockfish binary via `Process.start` and talk UCI. That is allowed on desktop. iOS forbids spawning executables, which is why the mobile packages embed the engine as a library.
- Tauri: Rust crates for UCI and llama.cpp bindings work on desktop. On mobile, both Stockfish and llama.cpp must be statically linked C++ libraries in the Rust build. Doable, but harder and less documented.
- Compose MP: JVM `ProcessBuilder` on desktop. On Android, JNI + NDK build. On iOS, Kotlin/Native cinterop to a static Stockfish lib. No ready package was found.
- An API LLM (Claude, OpenAI and similar) is plain HTTPS in every stack. For a coach, it is simpler and stronger than a local model on phones. Keep the API key on a backend or user-supplied, not baked into the app.

### Gaps
- I did not verify a ready Stockfish package for Compose MP, React Native (react-native-stockfish variants) or Avalonia.
- I did not check whether multistockfish plans desktop support.
- I did not research llamadart model size and performance on mid-range phones.

## 5. Real chess apps per stack and their experience

### Takeaway
Lichess rebuilt its mobile app in Flutter, chosen for near-native performance and look plus a good widget library, after the volunteer-run old app (lichobile) became unsustainable. En Croissant shows Tauri + React + Rust (shakmaty) works well for a desktop chess database.

### Cited Findings
- The original Lichess app was a hobby project maintained by volunteers. Lichess hired a full-time mobile dev to rebuild in Flutter for much better quality. — [Lichess: recruits full-time mobile developer](https://lichess.org/@/lichess/blog/lichess-recruits-full-time-mobile-developer/Y2Z47hEA)
- The official release post says Flutter was chosen for near-native performance and looks and a high-quality widget library. — [Lichess: mobile app official release](https://lichess.org/@/Lichess/blog/mobile-app-official-release/wiwu6goO)
- lichobile stayed available without new features during the transition. — [Lichess: the new mobile app (public beta)](https://lichess.org/@/Lichess/blog/the-new-mobile-app/KXlgb3X2)
- The community asked why Lichess did not improve the PWA instead. Staff said the Flutter app does not replace the web UI. — [Lichess forum thread](https://lichess.org/forum/lichess-feedback/why-are-the-devs-developing-a-flutter-app-instead-of-just-improving-the-pwa?page=1)
- The Lichess app's Flutter stack includes Firebase (Crashlytics, messaging), flutter_appauth (OAuth), home widgets, share_plus and liquid_glass_widgets (iOS 26 look). This shows a broad, mature plugin ecosystem. — [lichess pubspec](https://raw.githubusercontent.com/lichess-org/mobile/main/pubspec.yaml)
- En Croissant: Tauri 2.12.4 with many official plugins (fs, dialog, updater, deep-link, single-instance and others) and tauri-specta for typed TS bindings. — [Cargo.toml](https://raw.githubusercontent.com/franciscoBSalgueiro/en-croissant/master/src-tauri/Cargo.toml)

### Inferences
- Recommendation: Flutter. It is the only stack with production proof for chess on mobile (Lichess) and maintained chess and engine packages, plus working desktop including Linux. Its Lichess-sourced libraries (dartchess, chessground, multistockfish) cover rules, board and engine. Add drift (or sqflite) + PowerSync/Supabase for sync, llamadart or a cloud API for the LLM, and desktop Stockfish via a process or stockfish_for_desktop.
- Runner-up: Tauri 2 + TS (chessground/chessops) + Rust (shakmaty). Pick it if desktop is primary, a small binary matters, or the dev prefers web/Rust. Accept extra mobile engine work and WebKitGTK variance on Linux.
- Avoid for this project: React Native (no Linux), MAUI (no Linux without the preview Avalonia backend), and Compose MP / Avalonia (no chess ecosystem).

### Gaps
- I found no published post-mortem with quantified results (crash rate, performance) from the Lichess Flutter migration, and no En Croissant developer blog on Tauri.
- I found no notable chess app on Compose MP, Avalonia or React Native desktop.
