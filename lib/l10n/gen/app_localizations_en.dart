// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get navTerminal => 'Terminal';

  @override
  String get navProviders => 'Providers';

  @override
  String get navSkills => 'Skills';

  @override
  String get navSettings => 'Settings';

  @override
  String get commandHint => 'Command Orbive…';

  @override
  String get redirectHint => 'Redirect Orbive…';

  @override
  String get tapOrbToSpeak => 'Tap the mic to speak';

  @override
  String get simpleCommandsNote =>
      'Simple commands run on the phone without AI';

  @override
  String get languageTitle => 'Language';

  @override
  String get languageHelp =>
      'Used for listening, replies and the main screens. Automatic answers in the language you use, but the microphone listens in your phone\'s language. You can also say \"speak in Telugu\".';

  @override
  String get langAuto => 'Automatic';

  @override
  String get cursorModeTitle => 'Cursor mode';

  @override
  String get voiceTitle => 'Voice and language';

  @override
  String get speakAnswers => 'Speak answers aloud';

  @override
  String get speakAnswersHelp => 'Uses your phone\'s text-to-speech engine.';

  @override
  String get speechSpeed => 'Speed';

  @override
  String get voiceMissing =>
      'Your phone has no voice for this language yet. Install it in Android settings under Text-to-speech.';

  @override
  String get settingsTitle => 'SETTINGS';
}
