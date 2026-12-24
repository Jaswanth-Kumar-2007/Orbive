// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Telugu (`te`).
class AppLocalizationsTe extends AppLocalizations {
  AppLocalizationsTe([String locale = 'te']) : super(locale);

  @override
  String get navTerminal => 'టెర్మినల్';

  @override
  String get navProviders => 'ప్రొవైడర్లు';

  @override
  String get navSkills => 'నైపుణ్యాలు';

  @override
  String get navSettings => 'సెట్టింగ్స్';

  @override
  String get commandHint => 'Orbive కి చెప్పండి…';

  @override
  String get redirectHint => 'మార్పు చెప్పండి…';

  @override
  String get tapOrbToSpeak => 'మాట్లాడటానికి మైక్ నొక్కండి';

  @override
  String get simpleCommandsNote =>
      'సులభమైన ఆదేశాలు AI లేకుండా ఫోన్‌లోనే నడుస్తాయి';

  @override
  String get languageTitle => 'భాష';

  @override
  String get languageHelp =>
      'వినడానికి, సమాధానాలకు, ముఖ్య స్క్రీన్‌లకు ఈ భాష వాడుతుంది. ఆటోమేటిక్‌లో మీరు వాడే భాషలోనే సమాధానం ఇస్తుంది, కానీ మైక్ ఫోన్ భాషలో వింటుంది. \"ఇంగ్లీష్ లో మాట్లాడు\" అని కూడా చెప్పవచ్చు.';

  @override
  String get langAuto => 'ఆటోమేటిక్';

  @override
  String get cursorModeTitle => 'కర్సర్ మోడ్';

  @override
  String get voiceTitle => 'వాయిస్, భాష';

  @override
  String get speakAnswers => 'సమాధానాలు చదివి వినిపించు';

  @override
  String get speakAnswersHelp => 'మీ ఫోన్‌లోని టెక్స్ట్-టు-స్పీచ్ వాడుతుంది.';

  @override
  String get speechSpeed => 'వేగం';

  @override
  String get voiceMissing =>
      'ఈ భాషకు మీ ఫోన్‌లో వాయిస్ లేదు. Android సెట్టింగ్స్‌లో Text-to-speech కింద ఇన్‌స్టాల్ చేయండి.';

  @override
  String get settingsTitle => 'సెట్టింగ్స్';
}
