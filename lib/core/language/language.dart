import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../security/secure_store.dart';


/// The language Orbive listens in, answers in and shows its screens in.
/// Telugu and Hindi are first-class, not translations bolted onto English.
enum AppLang {
  auto('auto', 'Automatic', null, null),
  en('en', 'English', 'en_IN', 'en-IN'),
  te('te', 'తెలుగు (Telugu)', 'te_IN', 'te-IN'),
  hi('hi', 'हिन्दी (Hindi)', 'hi_IN', 'hi-IN');

  const AppLang(this.code, this.label, this.speechLocale, this.ttsTag);
  final String code;
  final String label;

  /// Locale id for the speech recogniser (null = the phone's own language).
  final String? speechLocale;

  /// BCP-47 tag for text-to-speech.
  final String? ttsTag;

  static AppLang fromCode(String? c) => AppLang.values.firstWhere((l) => l.code == c, orElse: () => AppLang.auto);

  /// The locale used to draw the screens (automatic follows the phone).
  Locale? get uiLocale => this == AppLang.auto ? null : Locale(code);
}

/// The language chosen in Settings (or by saying "speak in Telugu"). English until the user changes it.
/// Per-caller languages of the AI call assistant are separate and not affected.
class LanguageController extends Notifier<AppLang> {
  static const _key = 'app_language';
  final SecureStore _store = KeystoreSecureStore();
  bool _changed = false;

  @override
  AppLang build() {
    _load();
    return AppLang.en;
  }

  Future<void> _load() async {
    try {
      final v = await _store.read(_key);
      if (v != null && !_changed) state = AppLang.fromCode(v);
    } catch (_) {
      // storage unavailable: stay in English
    }
  }

  Future<void> set(AppLang l) async {
    _changed = true;
    state = l;
    await _store.write(_key, l.code);
  }
}

final languageProvider = NotifierProvider<LanguageController, AppLang>(LanguageController.new);

final _telugu = RegExp(r'[\u0C00-\u0C7F]');
final _devanagari = RegExp(r'[\u0900-\u097F]');

/// Language tag for speaking [text]: it follows the script of what is being said, so a Telugu
/// answer is always spoken with a Telugu voice (English app names inside it stay readable) and an
/// English one with an Indian English voice, whatever language is selected.
String ttsTagFor(String text, AppLang pref) {
  final t = _telugu.allMatches(text).length, h = _devanagari.allMatches(text).length;
  if (t > 0 && t >= h) return 'te-IN';
  if (h > 0) return 'hi-IN';
  return RegExp(r'[A-Za-z]').hasMatch(text) ? 'en-IN' : (pref.ttsTag ?? 'en-IN');
}

/// What to tell the AI about the reply language.
String replyLanguageNote(AppLang pref) => switch (pref) {
  AppLang.en => 'Reply in English.',
  AppLang.te => 'Reply in simple spoken Telugu, in Telugu script (తెలుగు). Everyday English words are fine.',
  AppLang.hi => 'Reply in simple spoken Hindi, in Devanagari (हिन्दी). Everyday English words are fine.',
  AppLang.auto =>
    'Reply in the language of the user\'s latest message (English, Telugu, Hindi, or a natural mix), and follow them when they switch. Write Telugu and Hindi in their own script, even if the user typed them in Roman letters.',
} + ' Keep app names, commands, URLs and code exactly as they are.';

/// Fixes the words the speech recogniser keeps getting wrong: app and brand names, said the way
/// people say them. Applied to what you said before anything acts on it.
class SpeechLexicon {
  static final _rules = <(RegExp, String)>[
    // The assistant's own name as the Telugu and Hindi recognisers write it.
    (RegExp('(?:ఆ|ఓ|అ)ర్బ[ిీ](?:వ్|ట్)|(?:ऑ|ओ|आ|औ|अ)र्ब[िी](?:व|ट)्?(?![\u0900-\u097F])'), 'Orbive'),
    (RegExp(r'\b(?:chat\s*g\.?\s*p\.?\s*t|charge\s*g\.?\s*p\.?\s*t|chad\s*g\.?\s*p\.?\s*t|chat\s*gp\s*t|chat\s*gbt|chatgpt|chat\s*gpd)\b', caseSensitive: false), 'ChatGPT'),
    (RegExp(r'\b(?:you\s*tube|u\s*tube|youtub)\b', caseSensitive: false), 'YouTube'),
    (RegExp(r"\b(?:what'?s\s*app|whats\s*app|watsapp|whatsap|what\s*sap)\b", caseSensitive: false), 'WhatsApp'),
    (RegExp(r'\b(?:insta\s*gram|insta)\b', caseSensitive: false), 'Instagram'),
    (RegExp(r'\b(?:linked\s*in|link\s*din|linkdin)\b', caseSensitive: false), 'LinkedIn'),
    (RegExp(r'\b(?:git\s*hub|get\s*hub|github)\b', caseSensitive: false), 'GitHub'),
    (RegExp(r'\b(?:zo\s*mato|so\s*mato|zomatto|zomata|romato|tomato\s+app)\b', caseSensitive: false), 'Zomato'),
    (RegExp(r'\b(?:swigy|swiggi|swig\s*ee|swiggy)\b', caseSensitive: false), 'Swiggy'),
    (RegExp(r'\b(?:blink\s*it|blinkit|blink\s*kit)\b', caseSensitive: false), 'Blinkit'),
    (RegExp(r'\b(?:spot\s*if\s*y|spotify|spotty\s*fi)\b', caseSensitive: false), 'Spotify'),
    (RegExp(r'\b(?:g\s*mail|gmail)\b', caseSensitive: false), 'Gmail'),
    (RegExp(r'\b(?:phone\s*pe|phonepe|phone\s*pay)\b', caseSensitive: false), 'PhonePe'),
    (RegExp(r'\b(?:g\s*pay|google\s*pay)\b', caseSensitive: false), 'Google Pay'),
    (RegExp(r'\b(?:play\s*store|google\s*play\s*store)\b', caseSensitive: false), 'Play Store'),
    (RegExp(r'\b(?:flip\s*cart|flipcart|flip\s*kart)\b', caseSensitive: false), 'Flipkart'),
    (RegExp(r'\b(?:this\s*cord|dis\s*cord|discard\s+app)\b', caseSensitive: false), 'Discord'),
    (RegExp(r'\b(?:kar\s*sar|kar\s*sir|kursor|kursar|curser|cursar|cursur|kasar|karsor|kersor|kurser|curse\s*or|cur\s*sir|car\s*sir|cur\s*sor|corsair|cursa|karsa)\b', caseSensitive: false), 'cursor'),
    // "move to" heard as "moto" / "mood to" / "moo to" when it is followed by something you would move to.
    (RegExp(r'\b(?:moto|mood\s+to|moo\s+to|mute\s+to|moved\s+two|moo\s+two|mood\s+two|mu\s+to|moove\s+to|moov\s+to|mov\s+to|move\s+too|moved\s+to)\b(?=\s+(?:the|it|my|a|an|cursor|pointer|arrow|bottom|top|left|right|centre|center|central|middle|slight|little|bit|upper|lower)\b)', caseSensitive: false), 'move to'),
    // At the start of a command they always mean "move to" / "go to", whatever follows, except Moto phones and MotoGP.
    (RegExp(r'^(\s*(?:please\s+|(?:the\s+)?cursor\s+)?)(?:moto|motto|mo\s+to|motu|mood\s+to|moo\s+to|mute\s+to|moved?\s+two|moo\s+two|mood\s+two|mu\s+to|moove\s+to|moov\s+to|mov\s+to|move\s+too|moved\s+to|మోటో|మూవ్\s*టు|मोटो|मूव\s*टू)(?=\s+(?!(?:gp|[gexz]\s?\d*|edge|razr|app|phones?|mobiles?|bikes?|racing|vlogs?)(?:\s|$))\S)', caseSensitive: false), r'$1move to'),
    (RegExp(r'^(\s*(?:please\s+|(?:the\s+)?cursor\s+)?)(?:goto|go\s+too|go\s+two|gotu|gotoo|గోటు|గో\s*టు|गोटू|गो\s*टू)(?=\s+\S)', caseSensitive: false), r'$1go to'),
    (RegExp(r'\bto\s+the\s+(?:cursor|pointer|arrow)\s+(?=(?:central|center|centre|bottom|top|left|right|middle|upper|lower))', caseSensitive: false), 'to the '),
    (RegExp(r'\b(?:amazone|a\s*mazon)\b', caseSensitive: false), 'Amazon'),
    (RegExp(r'\b(?:twitter|twiter)\b', caseSensitive: false), 'Twitter'),
    (RegExp(r'\b(?:orbit|orbiv|orbyv|orbi|orby|orbee|orbie|orbeve|orbif|orbib|orbyte|or\s*beef|or\s*bive|or\s*bee\s*v|or\s*bi\s*v|or\s*by\s*v|orb\s*eve|orb\s*eve\s*e|orb\s*ive|orb\s*if|ore\s*bive|oar\s*bive|all\s*bive|orville|arbive|arbiv|orbis|orb[iy]ve)\b', caseSensitive: false), 'Orbive'),
  ];

  static String fix(String text) {
    var t = text;
    for (final (re, to) in _rules) {
      t = to.startsWith(r'$1') ? t.replaceFirstMapped(re, (m) => '${m[1]}${to.substring(2)}') : t.replaceAll(re, to);
    }
    return t;
  }
}
