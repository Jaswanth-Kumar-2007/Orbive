/// Pure helpers for turning names into web targets. No I/O - easy to test.

const browserPackages = <String, String>{
  'chrome': 'com.android.chrome',
  'google chrome': 'com.android.chrome',
  'firefox': 'org.mozilla.firefox',
  'edge': 'com.microsoft.emmx',
  'brave': 'com.brave.browser',
  'opera': 'com.opera.browser',
};

/// Browser names that mean "use whatever the default is".
const defaultBrowserWords = {
  'browser',
  'web',
  'the web',
  'internet',
  'the internet',
  'default browser',
};

const _sites = <String, String>{
  'instagram': 'https://www.instagram.com',
  'facebook': 'https://www.facebook.com',
  'twitter': 'https://x.com',
  'x': 'https://x.com',
  'youtube': 'https://www.youtube.com',
  'gmail': 'https://mail.google.com',
  'google': 'https://www.google.com',
  'maps': 'https://www.google.com/maps',
  'google maps': 'https://www.google.com/maps',
  'linkedin': 'https://www.linkedin.com',
  'reddit': 'https://www.reddit.com',
  'github': 'https://github.com',
  'whatsapp': 'https://web.whatsapp.com',
  'telegram': 'https://web.telegram.org',
  'amazon': 'https://www.amazon.in',
  'flipkart': 'https://www.flipkart.com',
  'netflix': 'https://www.netflix.com',
  'spotify': 'https://open.spotify.com',
  'snapchat': 'https://www.snapchat.com',
  'pinterest': 'https://www.pinterest.com',
  'wikipedia': 'https://www.wikipedia.org',
  'chatgpt': 'https://chatgpt.com',
  'gemini': 'https://gemini.google.com',
  'claude': 'https://claude.ai',
  'drive': 'https://drive.google.com',
  'google drive': 'https://drive.google.com',
  'leetcode': 'https://leetcode.com',
};

String _clean(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// True for things like "example.com" or "https://foo.org/x".
bool looksLikeUrlOrDomain(String s) {
  final t = s.trim();
  if (t.contains(' ')) return false;
  return RegExp(
    r'^(https?://)?[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$',
    caseSensitive: false,
  ).hasMatch(t);
}

/// Known site name or domain -> https URL; null when unknown.
String? resolveSite(String name) {
  final n = _clean(name);
  if (_sites.containsKey(n)) return _sites[n];
  if (looksLikeUrlOrDomain(n)) return n.startsWith('http') ? n : 'https://$n';
  return null;
}

/// Package for a browser word; null means "default browser".
String? browserPackageFor(String word) => browserPackages[_clean(word)];

String searchUrl(String query, {String engine = 'google'}) {
  final q = Uri.encodeQueryComponent(query.trim());
  switch (_clean(engine)) {
    case 'youtube':
      return 'https://www.youtube.com/results?search_query=$q';
    case 'maps':
    case 'google maps':
      return 'https://www.google.com/maps/search/?api=1&query=$q';
    case 'duckduckgo':
      return 'https://duckduckgo.com/?q=$q';
    default:
      return 'https://www.google.com/search?q=$q';
  }
}

const settingsPages = {
  'wifi',
  'bluetooth',
  'location',
  'display',
  'sound',
  'battery',
  'apps',
  'accessibility',
  'nfc',
  'airplane',
  'data',
  'date',
  'language',
  'storage',
  'main',
  'network',
  'hotspot',
  'security',
  'privacy',
  'vpn',
  'keyboard',
  'developer',
  'about',
  'notifications',
  'dnd',
  'default apps',
  'accounts',
  'cast',
  'print',
  'usage',
  'home',
  'memory',
  'all apps',
};

/// Spoken word -> settings page id.
String? settingsPageFor(String word) {
  final w = _clean(word).replaceAll('wi-fi', 'wifi');
  const alias = {
    'airplane mode': 'airplane',
    'flight mode': 'airplane',
    'mobile data': 'data',
    'brightness': 'display',
    'volume': 'sound',
    'sounds': 'sound',
    'ringtone': 'sound',
    'screen': 'display',
    'wallpaper': 'home',
    'launcher': 'home',
    'app': 'apps',
    'applications': 'apps',
    'general': 'main',
    'settings': 'main',
    'network & internet': 'network',
    'internet': 'network',
    'mobile network': 'network',
    'sim': 'network',
    'tethering': 'hotspot',
    'hot spot': 'hotspot',
    'wifi hotspot': 'hotspot',
    'lock screen': 'security',
    'password': 'security',
    'fingerprint': 'security',
    'face unlock': 'security',
    'permissions': 'privacy',
    'permission': 'privacy',
    'permission manager': 'privacy',
    'virtual private network': 'vpn',
    'keyboards': 'keyboard',
    'input': 'keyboard',
    'typing': 'keyboard',
    'developer options': 'developer',
    'developer mode': 'developer',
    'usb debugging': 'developer',
    'about phone': 'about',
    'device info': 'about',
    'phone info': 'about',
    'notification': 'notifications',
    'do not disturb': 'dnd',
    'silent mode': 'dnd',
    'default app': 'default apps',
    'default': 'default apps',
    'sync': 'accounts',
    'account': 'accounts',
    'google account': 'accounts',
    'screen cast': 'cast',
    'screen mirroring': 'cast',
    'printing': 'print',
    'screen time': 'usage',
    'app usage': 'usage',
    'ram': 'memory',
    'all applications': 'all apps',
    'time': 'date',
    'time zone': 'date',
    'date and time': 'date',
    'languages': 'language',
  };
  final p = alias[w] ?? w;
  return settingsPages.contains(p) ? p : null;
}
