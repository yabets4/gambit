// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Gambit';

  @override
  String get welcomeTitle => 'Welcome to Gambit';

  @override
  String get welcomeBody =>
      'Import your games. Stockfish reviews them, and your mistakes become puzzles and drills.';

  @override
  String get chesscomUsername => 'chess.com username';

  @override
  String get lichessUsername => 'Lichess username';

  @override
  String get fillOneOrBoth => 'Fill in one or both.';

  @override
  String get importMyGames => 'Import my games';

  @override
  String get trySampleGames => 'Try with sample games';

  @override
  String get haveGambitOnPc => 'I have Gambit on my PC';

  @override
  String get enterAUsername => 'Enter a chess.com or Lichess username.';

  @override
  String get importingGames => 'Importing your games…';

  @override
  String get reviewingLatest => 'Stockfish is reviewing your latest game…';

  @override
  String get sampleGames => 'Sample games';

  @override
  String get pcAppMessage =>
      'Gambit has a PC app that enables powerful analysis.';

  @override
  String get getIt => 'Get it';

  @override
  String get useMyGames => 'Use my games';

  @override
  String boardLabel(String position) {
    return 'Chess board. $position';
  }

  @override
  String moveLabel(String number, String move) {
    return 'Move $number: $move';
  }
}
