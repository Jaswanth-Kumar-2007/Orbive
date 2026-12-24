// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Hindi (`hi`).
class AppLocalizationsHi extends AppLocalizations {
  AppLocalizationsHi([String locale = 'hi']) : super(locale);

  @override
  String get navTerminal => 'टर्मिनल';

  @override
  String get navProviders => 'प्रोवाइडर';

  @override
  String get navSkills => 'स्किल';

  @override
  String get navSettings => 'सेटिंग्स';

  @override
  String get commandHint => 'Orbive से कहें…';

  @override
  String get redirectHint => 'बदलाव बताएँ…';

  @override
  String get tapOrbToSpeak => 'बोलने के लिए माइक दबाएँ';

  @override
  String get simpleCommandsNote => 'आसान कमांड बिना AI के फ़ोन पर ही चलते हैं';

  @override
  String get languageTitle => 'भाषा';

  @override
  String get languageHelp =>
      'सुनने, जवाब देने और मुख्य स्क्रीन के लिए यही भाषा इस्तेमाल होती है। ऑटोमैटिक में जवाब आपकी भाषा में मिलता है, पर माइक फ़ोन की भाषा में सुनता है। \"इंग्लिश में बात करो\" भी कह सकते हैं।';

  @override
  String get langAuto => 'ऑटोमैटिक';

  @override
  String get cursorModeTitle => 'कर्सर मोड';

  @override
  String get voiceTitle => 'आवाज़ और भाषा';

  @override
  String get speakAnswers => 'जवाब बोलकर सुनाएँ';

  @override
  String get speakAnswersHelp =>
      'आपके फ़ोन का टेक्स्ट-टू-स्पीच इस्तेमाल होता है।';

  @override
  String get speechSpeed => 'गति';

  @override
  String get voiceMissing =>
      'आपके फ़ोन में इस भाषा की आवाज़ नहीं है। Android सेटिंग्स में Text-to-speech से इंस्टॉल करें।';

  @override
  String get settingsTitle => 'सेटिंग्स';
}
