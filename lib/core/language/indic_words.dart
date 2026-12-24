import 'language.dart';

/// Short spoken controls that must work instantly, in any of the three languages, without AI.
enum Control { yes, no, stop, pause, resume, clear, sleep }

/// Lower-cased, without punctuation, joiners, nukta dots or polite/wake words around it, so the many
/// ways a recogniser writes the same phrase compare equal.
String plainPhrase(String s) {
  var t = s
      .toLowerCase()
      .replaceAll(RegExp('[\u200B-\u200D\uFEFF\u093C]'), '')
      .replaceAll('\u0958', 'क')
      .replaceAll('\u0959', 'ख')
      .replaceAll('\u095B', 'ज')
      .replaceAll('\u095E', 'फ')
      .replaceAll('ँ', 'ं')
      .replaceAll(RegExp(r'[.,!?।॥:;"“”]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  t = t.replaceFirst(RegExp(r'^(?:(?:hey|ok|okay|हे|हेलो|హే|హలో) )?orbive '), '');
  t = t.replaceFirst(RegExp(r'^(?:please|दयाकर|कृपया|प्लीज|దయచేసి|ప్లీజ్) '), '');
  return t.replaceFirst(RegExp(r' (?:please|प्लीज|ప్లీజ్)$'), '');
}

const _doTe = r'(?: (?:చెయ్|చేయి|చెయ్యి|చేయ్|చెయ్యండి|చేయండి|చేసేయ్|చెయ్యవా))';
const _doHi = r'(?: (?:करो|कर दो|कर|करें|कीजिए|कर दीजिए|करना))';
const _doRom = r'(?: (?:chey|cheyi|cheyyi|cheyyandi|cheyandi|karo|kar do|kardo|kar|kijiye))';

/// Telugu and Hindi control words, in their own script and in Roman letters. English ones stay where they
/// always were. The WHOLE phrase must match: "పంపు" sends, "రవికి పంపు" is a new request.
class IndicControls {
  static final _yes = RegExp('^(?:'
      '(?:అవును |సరే )?(?:అవును|సరే|ఓకే|ఎస్|కొనసాగించు|కొనసాగించండి|కంటిన్యూ$_doTe?|పంపు|పంపించు|పంపండి|పంపించండి|పంపేయ్|సెండ్$_doTe?)'
      '|(?:हां |जी |ठीक है )?(?:हां|जी|ठीक है|ओके|यस|जारी रखो|जारी रखें|कंटिन्यू$_doHi?|भेजो|भेज दो|भेजें|भेज दीजिए|सेंड$_doHi?)'
      '|avunu|sare|konasaginchu|pampu|pampinchu|pampandi|haan|haa|han|ji haan|theek hai|thik hai|jaari rakho|jari rakho|bhejo|bhej do|(?:send|continue)$_doRom'
      r')$');
  static final _no = RegExp('^(?:'
      '(?:వద్దు |కాదు )?(?:వద్దు|కాదు|పంపకు|పంపవద్దు|పంపొద్దు|పంపకండి|రద్దు$_doTe?|క్యాన్సిల్$_doTe?|కాన్సిల్$_doTe?|ఆపు|ఆపండి|ఆగు|స్టాప్)'
      '|(?:नहीं |ना )?(?:नहीं|नही|ना|मत भेजो|मत भेजना|रद्द$_doHi?|कैंसिल$_doHi?|कैंसल$_doHi?|रुको|रुकिए|रहने दो|बंद करो|स्टॉप)'
      '|vaddu|kaadu|pampaku|pampoddu|aapu|aagu|nahi|nahin|mat bhejo|ruko|rehne do|cancel$_doRom'
      r')$');
  static final _stop = RegExp('^(?:ఆపు|ఆపండి|ఆపేయ్|ఆపేయి|స్టాప్$_doTe?|बंद करो|बंद कर दो|बस करो|स्टॉप$_doHi?|aapu|aapey|band karo|bas karo|stop$_doRom)\$');
  static final _pause = RegExp('^(?:ఆగు|ఆగండి|కాసేపు ఆగు|ఒక్క నిమిషం|ఒక నిమిషం|పాజ్$_doTe?|रुको|रुकिए|रुक जाओ|एक मिनट|ठहरो|पॉज$_doHi?|aagu|okka nimisham|ruko|ruk jao|ek minute|pause$_doRom)\$');
  static final _resume = RegExp('^(?:కొనసాగించు|కొనసాగించండి|కంటిన్యూ$_doTe?|మళ్ళీ మొదలు పెట్టు|जारी रखो|जारी रखें|कंटिन्यू$_doHi?|फिर से शुरू करो|konasaginchu|jaari rakho|jari rakho|(?:continue|resume)$_doRom)\$');
  static final _clear = RegExp('^(?:రద్దు$_doTe?|క్యాన్సిల్$_doTe?|కాన్సిల్$_doTe?|వద్దు|తప్పు|అది కాదు|रद्द$_doHi?|कैंसिल$_doHi?|कैंसल$_doHi?|गलत|रहने दो|vaddu|rehne do|(?:cancel|clear)$_doRom)\$');
  static final _sleep = RegExp('^(?:నిద్రపో|పడుకో|వినడం ఆపు|ఇక చాలు|स्लीप|सो जाओ|सुनना बंद करो|nidrapo|paduko|so jao|sunna band karo)\$');

  static bool matches(Control c, String text) => switch (c) {
    Control.yes => _yes,
    Control.no => _no,
    Control.stop => _stop,
    Control.pause => _pause,
    Control.resume => _resume,
    Control.clear => _clear,
    Control.sleep => _sleep,
  }.hasMatch(plainPhrase(text));
}

/// "Speak in Telugu", "switch to Hindi", "తెలుగులో మాట్లాడు", "हिंदी में बात करो": the language to change to.
AppLang? languageRequest(String text) {
  final t = plainPhrase(text);
  const names = r'(english|telugu|hindi|automatic|any language)';
  final m = RegExp('^(?:(?:can you |could you )?(?:speak|talk|reply|answer|respond|listen)(?: to me| with me)? in|(?:switch|change)(?: the| my)?(?: language)?(?: to| into)|(?:set )?(?:the )?language(?: to)?) $names(?: language| mode)?\$').firstMatch(t) ??
      RegExp('^$names ?(?:lo|me|mein|main) (?:matladu|maatladu|matlaadu|matladandi|maatlaadu|cheppu|baat karo|baat kijiye|bolo|boliye|bol|jawab do)\$').firstMatch(t);
  if (m != null) {
    return switch (m[1]) { 'english' => AppLang.en, 'telugu' => AppLang.te, 'hindi' => AppLang.hi, _ => AppLang.auto };
  }
  const te = r'(తెలుగు|హిందీ|హింది|ఇంగ్లీష్|ఇంగ్లీషు|ఆంగ్లం)';
  const hi = r'(तेलुगु|तेलुगू|हिंदी|हिन्दी|इंग्लिश|अंग्रेजी)';
  final n = RegExp('^$te ?లో (?:మాట్లాడు|మాట్లాడండి|చెప్పు|చెప్పండి|సమాధానం ఇవ్వు)\$').firstMatch(t) ??
      RegExp('^$hi (?:में|मे) (?:बात करो|बात कीजिए|बोलो|बोलिए|जवाब दो)\$').firstMatch(t);
  if (n == null) return null;
  final w = n[1]!;
  if (w.startsWith('తెలు') || w.startsWith('तेलु')) return AppLang.te;
  if (w.startsWith('హిం') || w.startsWith('हि')) return AppLang.hi;
  return AppLang.en;
}

String languageChangedText(AppLang l) => switch (l) {
  AppLang.te => 'సరే, ఇకపై తెలుగులో మాట్లాడతాను.',
  AppLang.hi => 'ठीक है, अब से मैं हिंदी में बात करूँगी।',
  AppLang.en => 'Okay, I will speak English from now on.',
  AppLang.auto => 'Okay, I will answer in the language you use.',
};

/// Everyday phone commands in Telugu, Hindi or a mix with English, turned into the English command the phone
/// engine knows. Only sure matches: anything else returns null and goes to the AI translator as before.
/// Search words are kept exactly as they were said.
class IndicCommands {
  static const _apps = {
    'యూట్యూబ్': 'YouTube', 'यूट्यूब': 'YouTube', 'यूट्यूब्': 'YouTube',
    'వాట్సాప్': 'WhatsApp', 'వాట్సప్': 'WhatsApp', 'వాట్సాప్ప్': 'WhatsApp', 'व्हाट्सएप': 'WhatsApp', 'व्हाट्सऐप': 'WhatsApp', 'वॉट्सऐप': 'WhatsApp', 'वाट्सएप': 'WhatsApp', 'व्हाट्सअप': 'WhatsApp',
    'ఇన్స్టాగ్రామ్': 'Instagram', 'ఇన్‌స్టాగ్రామ్': 'Instagram', 'ఇన్స్టా': 'Instagram', 'इंस्टाग्राम': 'Instagram', 'इंस्टा': 'Instagram',
    'స్పాటిఫై': 'Spotify', 'स्पॉटिफाई': 'Spotify', 'स्पॉटिफाइ': 'Spotify',
    'జీమెయిల్': 'Gmail', 'जीमेल': 'Gmail',
    'క్రోమ్': 'Chrome', 'क्रोम': 'Chrome',
    'గూగుల్': 'Google', 'गूगल': 'Google',
    'గూగుల్ మ్యాప్స్': 'Google Maps', 'మ్యాప్స్': 'Google Maps', 'गूगल मैप्स': 'Google Maps', 'गूगल मैप': 'Google Maps', 'मैप्स': 'Google Maps', 'मैप': 'Google Maps',
    'కెమెరా': 'Camera', 'कैमरा': 'Camera',
    'సెట్టింగ్స్': 'Settings', 'सेटिंग्स': 'Settings', 'सेटिंग': 'Settings',
    'క్యాలెండర్': 'Calendar', 'కాలెండర్': 'Calendar', 'कैलेंडर': 'Calendar',
    'క్యాలిక్యులేటర్': 'Calculator', 'కాలిక్యులేటర్': 'Calculator', 'कैलकुलेटर': 'Calculator',
    'క్లాక్': 'Clock', 'క్లాక్ యాప్': 'Clock', 'क्लॉक': 'Clock',
    'ప్లే స్టోర్': 'Play Store', 'ప్లేస్టోర్': 'Play Store', 'प्ले स्टोर': 'Play Store', 'प्लेस्टोर': 'Play Store',
    'అమెజాన్': 'Amazon', 'अमेजन': 'Amazon', 'अमेजॉन': 'Amazon',
    'ఫ్లిప్కార్ట్': 'Flipkart', 'फ्लिपकार्ट': 'Flipkart',
    'స్విగ్గీ': 'Swiggy', 'స్విగ్గి': 'Swiggy', 'स्विगी': 'Swiggy',
    'జొమాటో': 'Zomato', 'జోమాటో': 'Zomato', 'जोमैटो': 'Zomato', 'जोमाटो': 'Zomato',
    'బ్లింకిట్': 'Blinkit', 'ब्लिंकिट': 'Blinkit',
    'లింక్డ్ఇన్': 'LinkedIn', 'లింక్డిన్': 'LinkedIn', 'लिंक्डइन': 'LinkedIn',
    'చాట్ జీపీటీ': 'ChatGPT', 'చాట్జీపీటీ': 'ChatGPT', 'चैट जीपीटी': 'ChatGPT', 'चैटजीपीटी': 'ChatGPT',
  };

  static final _script = RegExp(r'[\u0900-\u097F\u0C00-\u0C7F]');

  /// The English app name, or null when a Telugu/Hindi word is not an app we know.
  static String? _app(String s) {
    final w = s.replaceFirst(RegExp(r' (?:యాప్|యాప్ని|ని|ను|ऐप|एप|को|app|ni|nu|ko)$'), '').trim();
    final known = _apps[w];
    if (known != null) return known;
    if (w.isEmpty || _script.hasMatch(w) || w.split(' ').length > 3) return null;
    return w;
  }

  static final _fixed = <(RegExp, String)>[
    (RegExp(r'^(?:వెనక్కి|వెనుకకు|వెనక్కు) (?:వెళ్ళు|వెళ్లు|వెళ్ళండి|వెళ్లండి|పో)$|^(?:पीछे|वापस) (?:जाओ|जाइए|चलो)$|^(?:venakki|venakku) (?:vellu|po)$|^(?:peeche|piche|wapas) (?:jao|chalo)$'), 'go back'),
    (RegExp(r'^(?:హోమ్|హోం)(?: స్క్రీన్)? ?(?:కి|కు) (?:వెళ్ళు|వెళ్లు|పో)$|^होम(?: स्क्रीन)?(?: पर)? (?:जाओ|जाइए|चलो)$|^home ?(?:ki|ku|pe|par) (?:vellu|po|jao|chalo)$'), 'go home'),
    (RegExp('^(?:కిందకి|కిందికి|కిందకు|క్రిందికి)(?: (?:స్క్రోల్$_doTe?|జరుపు|వెళ్ళు|వెళ్లు))\$|^(?:స్క్రోల్ డౌన్|स्क्रॉल डाउन)(?:$_doTe|$_doHi)?\$|^नीचे (?:स्क्रॉल$_doHi?|जाओ|करो)\$|^(?:kindaki|kindiki|neeche|niche) (?:scroll$_doRom?|vellu|jao|karo)\$'), 'scroll down'),
    (RegExp('^(?:పైకి)(?: (?:స్క్రోల్$_doTe?|జరుపు|వెళ్ళు|వెళ్లు))\$|^(?:స్క్రోల్ అప్|स्क्रॉल अप)(?:$_doTe|$_doHi)?\$|^ऊपर (?:स्क्रॉल$_doHi?|जाओ|करो)\$|^(?:paiki|upar|oopar) (?:scroll$_doRom?|vellu|jao|karo)\$'), 'scroll up'),
    (RegExp(r'^(?:నా )?నోటిఫికేషన్(?:లు|స్)?(?: ని)? (?:చదువు|చదవండి|చెప్పు)$|^(?:मेरे |मेरी )?नोटिफिकेशन(?:्स)? (?:पढ़ो|पढो|सुनाओ|बताओ)$|^(?:naa )?notifications? (?:chaduvu|cheppu|padho|sunao|batao)$'), 'read my notifications'),
    (RegExp(r'^(?:బ్యాటరీ|బాటరీ) (?:ఎంత|ఎంత ఉంది|ఎంతుంది|శాతం ఎంత)$|^बैटरी (?:कितनी है|कितनी|कितना है|कितनी बची है)$|^battery (?:entha|entha undi|enta|kitni hai|kitna hai)$'), 'battery'),
    (RegExp('^(?:ఒక )?సెల్ఫీ (?:తీయి|తియ్|తీయ్|తీయండి|తీసుకో)\$|^(?:एक )?सेल्फी (?:लो|खींचो|ले लो|लीजिए)\$|^(?:oka |ek )?selfie (?:teeyi|teey|tiyyi|lo|kheencho|le lo)\$'), 'take a selfie'),
    (RegExp('^(?:ఒక )?(?:ఫోటో|ఫొటో) (?:తీయి|తియ్|తీయ్|తీయండి)\$|^(?:एक )?फोटो (?:लो|खींचो|ले लो|खींचिए)\$|^(?:oka |ek )?photo (?:teeyi|teey|tiyyi|kheencho|khicho|le lo)\$'), 'take a photo'),
    (RegExp('^(?:ఇక్కడ )?(?:క్లిక్$_doTe?|నొక్కు|నొక్కండి)\$|^(?:यहां )?(?:क्लिक$_doHi?|दबाओ|दबाइए)\$|^(?:ikkada |yahan )?(?:click$_doRom|nokku|dabao)\$'), 'click'),
    (RegExp('^గ్రిడ్ (?:చూపించు|చూపు|ఓపెన్$_doTe)\$|^ग्रिड (?:दिखाओ|दिखाइए|ओपन$_doHi)\$|^grid (?:chupinchu|dikhao)\$'), 'show grid'),
  ];

  static const _dirs = {
    'పైకి': 'up', 'పై': 'up', 'కిందకి': 'down', 'కిందికి': 'down', 'క్రిందికి': 'down', 'కిందకు': 'down',
    'ఎడమకి': 'left', 'ఎడమకు': 'left', 'ఎడమ వైపు': 'left', 'ఎడమ వైపుకి': 'left', 'ఎడమవైపుకి': 'left', 'ఎడమవైపు': 'left', 'లెఫ్ట్': 'left',
    'కుడికి': 'right', 'కుడి వైపు': 'right', 'కుడి వైపుకి': 'right', 'కుడివైపుకి': 'right', 'కుడివైపు': 'right', 'రైట్': 'right',
    'మధ్యకి': 'center', 'మధ్యలోకి': 'center', 'మధ్యలో': 'center',
    'ऊपर': 'up', 'नीचे': 'down', 'बाएं': 'left', 'बायें': 'left', 'बाईं ओर': 'left', 'बाएं तरफ': 'left', 'लेफ्ट': 'left',
    'दाएं': 'right', 'दायें': 'right', 'दाईं ओर': 'right', 'दाएं तरफ': 'right', 'राइट': 'right', 'बीच में': 'center',
    'paiki': 'up', 'kindaki': 'down', 'kindiki': 'down', 'edamaki': 'left', 'kudiki': 'right', 'madhyaki': 'center', 'madhyaloki': 'center',
    'upar': 'up', 'oopar': 'up', 'neeche': 'down', 'niche': 'down', 'baayen': 'left', 'bayen': 'left', 'daayen': 'right', 'dayen': 'right', 'beech mein': 'center',
    'up': 'up', 'down': 'down', 'left': 'left', 'right': 'right',
  };
  static const _bit = r'(కొంచెం|కాస్త|కొద్దిగా|थोड़ा|थोडा|थोड़ा सा|थोडा सा|koncham|kastha|thoda|thoda sa)';
  static final _cursorRe = RegExp('^(?:కర్సర్|బాణం|कर्सर|तीर|cursor)(?: ని| ను| को| ni| ko)? (?:$_bit )?(${(_dirs.keys.toList()..sort((a, b) => b.length - a.length)).join('|')})(?: $_bit)?'
      '(?: (?:జరుపు|జరపండి|తీసుకెళ్ళు|తీసుకెళ్లు|పెట్టు|మూవ్$_doTe?|ले जाओ|करो|लाओ|रखो|मूव$_doHi?|jarupu|pettu|le jao|karo|chey|move$_doRom?))?\$');

  static const _switches = {
    'బ్లూటూత్': 'bluetooth', 'ब्लूटूथ': 'bluetooth', 'bluetooth': 'bluetooth',
    'వైఫై': 'wifi', 'వై ఫై': 'wifi', 'वाईफाई': 'wifi', 'वाई फाई': 'wifi', 'वाइफाइ': 'wifi', 'wifi': 'wifi', 'wi-fi': 'wifi',
    'ఫ్లాష్లైట్': 'flashlight', 'ఫ్లాష్ లైట్': 'flashlight', 'టార్చ్': 'flashlight', 'टॉर्च': 'flashlight', 'फ्लैशलाइट': 'flashlight', 'torch': 'flashlight', 'flashlight': 'flashlight',
    'హాట్స్పాట్': 'hotspot', 'हॉटस्पॉट': 'hotspot', 'hotspot': 'hotspot',
  };
  static final _switchRe = RegExp('^(.+?)(?: ని| ను| को| ko| ni)? (ఆన్|ఆఫ్|ऑन|ऑफ|on|off)(?:$_doTe|$_doHi|$_doRom)\$');
  static final _switchHi = RegExp(r'^(.+?) (चालू|बंद|chalu|band) (?:करो|कर दो|कीजिए|karo|kar do|kijiye)$');

  static final _openRe = RegExp('^(.+?) (?:(?:ఓపెన్$_doTe|తెరువు|తెరవండి|తెరవు)|(?:ओपन$_doHi|खोलो|खोल दो|खोलिए|खोलें)|(?:open$_doRom|teruvu|kholo|khol do|kholiye))\$');
  static final _searchRe = RegExp('^(.+?) ?(?:లో|में|मे|पर| lo| mein| me| par| pe) (.+?)(?: కోసం| ని| को| ko| kosam)? (?:వెతుకు|వెతకండి|వెతికిపెట్టు|సెర్చ్$_doTe|ढूंढो|ढूंढो|खोजो|ढूंढिए|सर्च$_doHi|vethuku|vetuku|dhundo|dhoondo|khojo|search$_doRom)\$');
  static final _playRe = RegExp('^(.+?) ?(?:లో|में|मे|पर| lo| mein| me| par| pe) (.+?)(?: ని| को| ko)? (?:ప్లే$_doTe|పెట్టు|పెట్టండి|वजाओ|बजाओ|चलाओ|लगाओ|प्ले$_doHi|pettu|bajao|chalao|lagao|play$_doRom)\$');

  static String? toEnglish(String spoken) {
    final t = plainPhrase(spoken);
    // Two steps in one sentence need the planner.
    if (t.isEmpty || RegExp(r'(?:^| )(?:మరియు|తర్వాత|ఆపై|और|फिर|उसके बाद|and|then|tarvata|phir)(?: |$)').hasMatch(t)) return null;
    final cur = _cursorRe.firstMatch(t);
    if (cur != null) {
      final dir = _dirs[cur[2]];
      if (dir == 'center') return 'move the cursor to the center';
      if (dir != null) return 'move the cursor $dir${(cur[1] ?? cur[3]) != null ? ' a bit' : ''}';
    }
    for (final (re, cmd) in _fixed) {
      if (re.hasMatch(t)) return cmd;
    }
    final sw = _switchRe.firstMatch(t) ?? _switchHi.firstMatch(t);
    if (sw != null) {
      final what = _switches[sw[1]!.trim()];
      final on = const {'ఆన్', 'ऑन', 'on', 'चालू', 'chalu'}.contains(sw[2]);
      if (what != null) return 'turn ${on ? 'on' : 'off'} $what';
    }
    final p = _playRe.firstMatch(t);
    if (p != null) {
      final app = _app(p[1]!.trim());
      if (app == 'YouTube' || app == 'Spotify' || app == 'youtube' || app == 'spotify') return 'play ${p[2]} on ${app!.toLowerCase()}';
    }
    final s = _searchRe.firstMatch(t);
    if (s != null) {
      final app = _app(s[1]!.trim());
      if (app != null) return 'search ${s[2]} on ${app.toLowerCase()}';
    }
    final o = _openRe.firstMatch(t);
    if (o != null) {
      final app = _app(o[1]!.trim());
      if (app != null) return 'open $app';
    }
    return null;
  }
}
