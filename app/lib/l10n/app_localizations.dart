import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Gambit'**
  String get appTitle;

  /// No description provided for @welcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Welcome to Gambit'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In en, this message translates to:
  /// **'Import your games. Stockfish reviews them, and your mistakes become puzzles and drills.'**
  String get welcomeBody;

  /// No description provided for @chesscomUsername.
  ///
  /// In en, this message translates to:
  /// **'chess.com username'**
  String get chesscomUsername;

  /// No description provided for @lichessUsername.
  ///
  /// In en, this message translates to:
  /// **'Lichess username'**
  String get lichessUsername;

  /// No description provided for @fillOneOrBoth.
  ///
  /// In en, this message translates to:
  /// **'Fill in one or both.'**
  String get fillOneOrBoth;

  /// No description provided for @importMyGames.
  ///
  /// In en, this message translates to:
  /// **'Import my games'**
  String get importMyGames;

  /// No description provided for @trySampleGames.
  ///
  /// In en, this message translates to:
  /// **'Try with sample games'**
  String get trySampleGames;

  /// No description provided for @haveGambitOnPc.
  ///
  /// In en, this message translates to:
  /// **'I have Gambit on my PC'**
  String get haveGambitOnPc;

  /// No description provided for @enterAUsername.
  ///
  /// In en, this message translates to:
  /// **'Enter a chess.com or Lichess username.'**
  String get enterAUsername;

  /// No description provided for @importingGames.
  ///
  /// In en, this message translates to:
  /// **'Importing your games…'**
  String get importingGames;

  /// No description provided for @reviewingLatest.
  ///
  /// In en, this message translates to:
  /// **'Stockfish is reviewing your latest game…'**
  String get reviewingLatest;

  /// No description provided for @sampleGames.
  ///
  /// In en, this message translates to:
  /// **'Sample games'**
  String get sampleGames;

  /// No description provided for @pcAppMessage.
  ///
  /// In en, this message translates to:
  /// **'Gambit has a PC app that enables powerful analysis.'**
  String get pcAppMessage;

  /// No description provided for @getIt.
  ///
  /// In en, this message translates to:
  /// **'Get it'**
  String get getIt;

  /// No description provided for @useMyGames.
  ///
  /// In en, this message translates to:
  /// **'Use my games'**
  String get useMyGames;

  /// Screen reader label for a board; position is the position in words.
  ///
  /// In en, this message translates to:
  /// **'Chess board. {position}'**
  String boardLabel(String position);

  /// No description provided for @moveLabel.
  ///
  /// In en, this message translates to:
  /// **'Move {number}: {move}'**
  String moveLabel(String number, String move);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
