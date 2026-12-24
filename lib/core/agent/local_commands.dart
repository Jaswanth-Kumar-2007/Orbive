import 'command_brain.dart';
import 'dart:async';

import '../../services/reflex/reflex.dart';
import '../../skills/registry/skill_registry.dart';
import '../execution/tool.dart';
import '../security/tool_guard.dart';
import '../security/tool_registry.dart';
import 'agent_engine.dart';
import 'web_targets.dart';

/// Deterministic commands handled by the app itself - no AI, no network, no
/// API key. They use the same allowlist and confirmation rules as the AI: a
/// command only runs if an enabled skill exposes the tool it needs.
class LocalCommandRunner {
  LocalCommandRunner({
    required this.tools,
    required this.skills,
    ConfirmHandler? confirm,
    ToolGuard? guard,
    this.source = 'local',
    this.appInfo,
    this.runAutomation,
  }) : _confirm = confirm,
       guard = guard ?? ToolGuard();
  final ToolGuard guard;
  final String source;

  /// Answers "show my tasks/automations" from app state (no AI, no tool).
  final Future<String> Function(String topic)? appInfo;
  final Future<bool> Function(String name)? runAutomation;
  final ToolRegistry tools;
  final SkillRegistry skills;
  final ConfirmHandler? _confirm;

  static const _browserWords =
      r'(chrome|google chrome|firefox|edge|brave|opera|browser|web|the web|internet|default browser)';
  static const _engines = r'(youtube|google|maps|google maps)';
  static const _pages =
      r'(wi-?fi|bluetooth|location|display|screen|brightness|sounds?|volume|ringtone|battery|nfc|airplane(?: mode)?|flight mode|accessibility|storage|language|languages|date and time|date|time zone|time|mobile data|apps?|applications|all apps|all applications|network(?: & internet)?|internet|mobile network|sim|hot\s*spot|wifi hotspot|tethering|security|lock screen|password|fingerprint|face unlock|privacy|permissions?|permission manager|vpn|keyboards?|typing|developer(?: options| mode)?|usb debugging|about phone|device info|phone info|notifications?|do not disturb|silent mode|default apps?|accounts?|google account|sync|cast|screen cast|screen mirroring|print(?:ing)?|screen time|app usage|usage|home|wallpaper|launcher|memory|ram|general|main)';


  // ---- reflexes: instant phone control, no AI ---------------------------------
  static const _toggleWords =
      r'(bluetooth|wi-?fi|wifi|flash\s*light|torch|airplane(?:\s+mode)?|flight\s+mode|mobile\s+data|data|hot\s*spot|auto-?\s*rotate|rotation|do\s+not\s+disturb|dnd|location|gps|nfc|battery\s+saver)';
  static const _ord =
      r'(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last|1st|2nd|3rd|4th|5th|6th|7th|8th|9th|10th)';
  static const _ordMap = {
    '1st': 'first', '2nd': 'second', '3rd': 'third', '4th': 'fourth', '5th': 'fifth',
    '6th': 'sixth', '7th': 'seventh', '8th': 'eighth', '9th': 'ninth', '10th': 'tenth',
  };
  static const _numWords = {'one': 1, 'once': 1, 'two': 2, 'twice': 2, 'three': 3, 'four': 4, 'five': 5};

  static String _tile(String w) {
    final s = w.toLowerCase().replaceAll(RegExp(r'[\s-]+'), '');
    if (s.startsWith('wifi')) return 'wifi';
    if (s.contains('flash') || s == 'torch') return 'flashlight';
    if (s.contains('airplane') || s.contains('flight')) return 'airplane';
    if (s == 'data' || s.contains('mobiledata')) return 'data';
    if (s.contains('hotspot')) return 'hotspot';
    if (s.contains('rotat')) return 'rotate';
    if (s.contains('disturb') || s == 'dnd') return 'dnd';
    if (s == 'gps' || s == 'location') return 'location';
    if (s.contains('battery')) return 'battery saver';
    return s;
  }

  late final List<(RegExp, Stream<AgentEvent> Function(RegExpMatch))> _reflexRules = [
    // volume
    (
      RegExp(
        r'^(?:please\s+)?(?:(?:turn|put|make|bring|take)\s+(?:the\s+)?(?:volume|sound|music|it)\s+(up|down)|(increase|raise|decrease|lower|reduce|boost|drop)\s+(?:the\s+|my\s+)?(?:volume|sound)|(?:the\s+)?volume\s+(up|down|increase|decrease|raise|lower|reduce))(?:\s+(?:by\s+)?(\d{1,2}|a\s+(?:bit|little|lot)|one|two|three))?(?:\s+(?:steps?|levels?|notches?))?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) {
        final up = (m[1] ?? m[2] ?? m[3] ?? '').toLowerCase();
        final dir = (up == 'up' || up == 'increase' || up == 'raise' || up == 'boost') ? 'up' : 'down';
        final q = (m[4] ?? '').toLowerCase();
        final steps = int.tryParse(q) ?? _numWords[q] ?? (q.contains('lot') ? 5 : (q.isEmpty ? 2 : 1));
        return _simple('reflex_volume', {'action': dir, 'level': steps}, 'Volume ${dir == 'up' ? 'increased' : 'lowered'}.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:put|set|switch|turn|keep|change)\s+(?:the\s+|my\s+)?(?:phone\s+|ringer\s+)?(?:on|to|in|into)\s+|go\s+(?:to|on|into)\s+|turn\s+on\s+)?(?:the\s+)?(vibrate|vibration|vibrating|silent|silence|ring|ringing|normal|sound)(?:\s+mode)?(?:\s+on)?\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase();
        final mode = w.startsWith('vib') ? 'vibrate' : w.startsWith('sil') ? 'silent' : 'normal';
        return _simple('reflex_ringer', {'mode': mode}, mode == 'vibrate' ? 'Vibrate mode on.' : mode == 'silent' ? 'Silent mode on.' : 'Ringer back on.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:make\s+(?:it|this|that)\s+|a\s+(?:bit|little)\s+)?(louder|quieter|softer|lower)\s*[.!]?$', caseSensitive: false),
      (m) {
        final up = m[1]!.toLowerCase() == 'louder';
        return _simple('reflex_volume', {'action': up ? 'up' : 'down', 'level': 2}, up ? 'Louder.' : 'Quieter.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:set|put)\s+(?:the\s+)?volume\s+(?:to|at)\s+(\d{1,3})\s*(?:%|percent)?|volume\s+(\d{1,3})\s*(?:%|percent)?)\s*[.!]?$', caseSensitive: false),
      (m) {
        final v = int.parse(m[1] ?? m[2]!).clamp(0, 100);
        return _simple('reflex_volume', {'action': 'set', 'level': v}, 'Volume set to $v%.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:max(?:imum)?|full)\s+volume|volume\s+(?:max(?:imum)?|full)|(?:turn|set)\s+(?:the\s+)?volume\s+(?:to\s+)?(?:max(?:imum)?|full))\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_volume', {'action': 'max'}, 'Volume at maximum.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(mute|unmute)(?:\s+(?:the\s+)?(?:phone|sound|volume|music))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_volume', {'action': m[1]!.toLowerCase()}, m[1]!.toLowerCase() == 'mute' ? 'Muted.' : 'Unmuted.'),
    ),
    // recent apps, done the way this phone does it
    (
      RegExp(r'^(?:please\s+)?(?:clear|close|remove|kill|swipe\s+away)\s+(?:all|every|everything)(?:\s+(?:the\s+)?(?:apps?|recents?|recent\s+apps?|tasks?))?(?:\s+(?:from|in)\s+(?:the\s+)?recents?(?:\s+apps?)?)?\s*[.!]?$|^(?:please\s+)?clear\s+(?:the\s+)?recents?(?:\s+apps?)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_recents', {'action': 'clear_all'}, 'Closed all recent apps.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:remove|close|clear|kill|swipe\s+away|dismiss|end)\s+(?:the\s+)?(.+?)\s+(?:from|in|on)\s+(?:the\s+)?(?:recents?|recent\s+apps?|app\s+switcher|multitask(?:ing)?)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_recents', {'action': 'close_app', 'app': m[1]!.trim()}, 'Closed ${m[1]!.trim()}.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:open|show|go\s+to|bring\s+up)\s+(?:the\s+)?)?(?:recents?|recent\s+apps?|app\s+switcher|multitask(?:ing)?)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_recents', {'action': 'open'}, 'Recent apps.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:open|go\s+(?:back\s+)?to|switch\s+(?:back\s+)?to|back\s+to|return\s+to)\s+(?:the\s+|my\s+)?)?(?:last|previous|prior)\s+(?:used\s+|opened\s+)?(?:app|application)\s*[.!]?$|^(?:please\s+)?(?:switch\s+back|go\s+back\s+to\s+(?:the\s+)?(?:last|previous)\s+one)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_last_app', const {}, 'Back to the last app.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:scan|learn|analy[sz]e|study)\s+(?:this\s+|my\s+)?(?:phone|device|mobile)(?:\s+settings)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_scan_phone', const {}, 'Scanned this phone.'),
    ),
    // "search" / "search for X" inside the app in front (falls back to a web search)
    (
      RegExp(r'^(?:please\s+)?(?:search|find)(?:\s+for)?(?:\s+(?!(?:a\s+)?contacts?\s)(?!.*\s+on\s+\S+\s*$)(.+?))?\s*[.!]?$', caseSensitive: false),
      (m) => _searchHere((m[1] ?? '').trim()),
    ),
    // the cursor itself, by voice
    (
      RegExp(r'^(?:please\s+)?(show|open|display|turn\s+on|hide|close|remove|turn\s+off)\s+(?:the\s+|a\s+)?(?:grid|numbers|boxes)\s*[.!]?$', caseSensitive: false),
      (m) {
        final off = RegExp('hide|close|remove|off', caseSensitive: false).hasMatch(m[1]!);
        return _simple('reflex_cursor', {'action': 'grid', 'direction': off ? 'off' : 'on'}, off ? 'Grid hidden.' : 'Say a box number.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|bring|take|put)\s+)?(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+|on\s+)?(?:the\s+)?(?:box|cell|grid|square|number)\s+(?:number\s+)?(\d{1,2})\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'cell', 'times': int.parse(m[1]!)}, 'Moved to box ${m[1]}.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:put|move|bring|take)\s+(?:the\s+cursor|cursor|it)\s+back\s*[.!]?$|^(?:please\s+)?(?:undo\s+(?:the\s+)?(?:cursor|move)|cursor\s+back|(?:previous|last)\s+(?:position|place|spot))\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'back'}, 'Moved the cursor back.'),
    ),
    (
      RegExp(r"^(?:please\s+)?(?:where\s+is\s+(?:the\s+|my\s+)?(?:cursor|pointer)|what(?:'s|\s+is)\s+(?:under|at|near)\s+(?:the\s+|my\s+)?(?:cursor|pointer))\s*[?.!]?$", caseSensitive: false),
      (m) => _flow((c) async {
        final r = await c.call('reflex_cursor', {'action': 'where'});
        c.finish(r, r.ok ? 'The cursor is near "${r.data['near']}", ${r.data['across_percent']}% across and ${r.data['down_percent']}% down.' : '');
      }),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:snap|(?:(?:move|go|jump|snap)\s+(?:the\s+cursor\s+)?(?:to\s+)?)?(?:the\s+)?(?:nearest|closest)(?:\s+(?:button|item|control|icon|one))?)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'snap'}, 'On the nearest button.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|jump|bring|put)\s+)?(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+)?(?:the\s+)?(?:(next|previous|prev)\s+(?:item|button|control|icon|option)|(?:item|button|control|icon|option)\s+(?:to\s+the\s+|on\s+the\s+)?(below|above|left|right))\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = (m[1] ?? m[2])!.toLowerCase();
        final d = switch (w) { 'previous' || 'prev' || 'above' => 'up', 'left' => 'left', 'right' => 'right', _ => 'down' };
        return _simple('reflex_cursor', {'action': 'next', 'direction': d}, 'Moved the cursor.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:keep\s+(?:moving|going)|glide|slowly\s+(?:move|go)|(?:move|go)\s+slowly)\s+(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+the\s+)?(up|down|left|right)\s*[.!]?$|^(?:please\s+)?move\s+(?:the\s+)?(?:cursor|pointer|it)\s+slowly\s+(?:to\s+the\s+)?(up|down|left|right)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'glide', 'direction': (m[1] ?? m[2])!.toLowerCase()}, 'Moving. Say stop.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:stop|freeze)\s+(?:the\s+cursor|cursor|moving|there|here)\s*[.!]?$', caseSensitive: false),
      (m) => _flow((c) async {
        Reflex.cancelAuto();
        c.say('Stopped.');
      }),
    ),
    // exact: "cursor to 30 by 70", "move left 10 percent", "move right 3 steps", "nudge up", "up and left a bit"
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|bring|put|take|set)\s+)?(?:the\s+)?(?:cursor|pointer|it)\s+(?:to|at)\s+(\d{1,3})\s*(?:%|percent)?\s*(?:across\s+)?(?:by|and|x|,|comma)\s*(\d{1,3})\s*(?:%|percent)?(?:\s+down)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'goto', 'x': int.parse(m[1]!), 'y': int.parse(m[2]!)}, 'Moved the cursor.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|nudge|shift|push|slide)\s+)(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+the\s+)?(up|down|left|right)\s+(?:by\s+)?(?:(\d{1,2})\s*(?:%|percent)|(\d|one|two|three|four|five)\s+(?:steps?|points?|notch(?:es)?))\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {
        'action': 'move', 'direction': m[1]!.toLowerCase(),
        if (m[2] != null) 'percent': int.parse(m[2]!) else ...{'amount': 'small', 'times': int.tryParse(m[3]!) ?? _numWords[m[3]!.toLowerCase()] ?? 1},
      }, 'Moved the cursor ${m[1]!.toLowerCase()}.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:nudge\s+(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+the\s+)?(up|down|left|right)|(?:(?:move|go|shift)\s+)?(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+the\s+)?(?:a\s+)?(?:tiny|very\s+little|hair)(?:\s+bit)?\s+(?:to\s+the\s+)?(up|down|left|right)|(?:(?:move|go|shift)\s+)?(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(?:to\s+the\s+)?(up|down|left|right)\s+(?:a\s+)?(?:tiny|very\s+little|hair|touch)(?:\s+bit)?)\s*[.!]?$', caseSensitive: false),
      (m) {
        final d = (m[1] ?? m[2] ?? m[3])!.toLowerCase();
        return _simple('reflex_cursor', {'action': 'move', 'direction': d, 'amount': 'tiny'}, 'Moved the cursor $d a touch.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|shift|slide|push)\s+)?(?:(?:the\s+)?(?:cursor|pointer|it)\s+)?(up|down)(?:wards?)?\s+(?:and\s+)?(?:to\s+the\s+)?(left|right)(?:\s+(a\s+bit|a\s+little|slightly|a\s+lot|more))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = (m[3] ?? '').toLowerCase();
        return _simple('reflex_cursor', {
          'action': 'move', 'direction': '${m[1]} ${m[2]}'.toLowerCase(),
          'amount': w.contains('lot') ? 'big' : (w.isEmpty || w == 'more') ? 'normal' : 'small',
        }, 'Moved the cursor.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|go|bring|take|send|slide|drag|nudge|push|shift|point|aim|hover|jump|set)\s+)?(?:(?:the\s+|my\s+)?(?:cursor|mouse|pointer|arrow)|it|that)?\s*(?:to\s+the\s+|towards?\s+the\s+|to\s+|towards?\s+)?(?:(?<lead>a\s+bit|a\s+little|little|slightly|slight|bit)\s+(?:to\s+the\s+|towards?\s+the\s+)?)?(?<dir>up|down|left|right|top|bottom)(?:\s*ward[s]?)?(?:\s+(?<amt>a\s+bit|a\s+little|little|slightly|bit|more|a\s+lot|lot|far|much|little\s+more|bit\s+more|further))?(?:\s+(?<times>\d+|one|two|three|four|five)\s+times?)?\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = '${m.namedGroup('lead') ?? ''} ${m.namedGroup('amt') ?? ''}'.toLowerCase();
        final amount = w.contains('bit') || w.contains('little') || w.contains('slight') ? 'small' : (w.contains('lot') || w.contains('far') || w.contains('much') || w.contains('further') ? 'big' : 'normal');
        final ts = m.namedGroup('times');
        final t = ts == null ? 1 : (int.tryParse(ts) ?? _numWords[ts.toLowerCase()] ?? 1);
        var dir = m.namedGroup('dir')!.toLowerCase();
        dir = dir == 'top' ? 'up' : dir == 'bottom' ? 'down' : dir;
        return _simple('reflex_cursor', {'action': 'move', 'direction': dir, 'amount': amount, 'times': t}, 'Moved the cursor $dir.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:go|move|bring|send|put|place|take(?:\s+me)?)\s+(?:to\s+)?(?:the\s+)?)?((?:top|bottom|upper|lower)\s*[- ]?\s*(?:left|right|centre|center|central|middle|sentral|centre?l)|(?:left|right|centre|center|central|middle|sentral)\s*[- ]?\s*(?:top|bottom|upper|lower))(?:\s+(?:of\s+the\s+screen|part|corner|side|area|edge))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'goto', 'spot': m[1]!.trim().replaceAll('sentral', 'central')}, 'Moved the cursor.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:move|bring|send|put|place|point|aim|hover|navigate|jump|set|slide|go)\s+)?(?:(?:the\s+|my\s+)?(?:cursor|mouse|pointer|arrow|it)\s+)?(?:(?:to|at|in|on|over|onto)\s+)?(?:the\s+)?(?=(?:[a-z-]+\s+){0,8}?(?:top|bottom|upper|lower|left|right|center|centre|central|middle)\b)((?:(?:top|bottom|upper|lower|left|right|center|centre|central|middle|slightly|slight|little|a\s+bit|bit|and|to|the|more)(?:\s+|-)?){1,9}?)(?:\s+(?:of\s+the\s+screen|part|corner|side|area|edge))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'goto', 'spot': m[1]!.trim()}, 'Moved the cursor.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:(?:the\s+)?cursor\s+)?(?:move|bring|send|put|place|point|aim|hover|navigate|jump|go)\s+(?:the\s+|my\s+)?(?:(?:cursor|mouse|pointer|arrow)\s+)?(?:to|on|onto|over|at)\s+(?:the\s+)?(?![a-z0-9-]+\.[a-z]{2,}\b)([a-z0-9][a-z0-9 &.\x27-]{1,30}?)(?:\s+(?:tab|button|icon|option|menu|link|field|bar))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final t = m[1]!.trim();
        if (RegExp(r'^(?:left|right|up|down|top|bottom|center|centre|middle)$', caseSensitive: false).hasMatch(t)) {
          return _simple('reflex_cursor', {'action': 'goto', 'spot': t}, 'Moved the cursor.');
        }
        return _simple('reflex_cursor', {'action': 'goto', 'target': t}, 'Moved the cursor to $t.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(click|tap|press|touch|select)(?:\s+(?:here|there|it|this|that|now|on\s+it|on\s+this|on\s+that|on\s+here))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'click'}, 'Clicked.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:long\s*(?:press|click|tap)|press\s+and\s+hold|hold(?:\s+down)?)(?:\s+(?:here|there|it|this|that))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'long_press'}, 'Long pressed.'),
    ),
    (
      RegExp(r'^(?:please\s+)?double\s*(?:-\s*)?(?:click|tap|press)(?:\s+(?:here|there|it|this|that))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_cursor', {'action': 'double_tap'}, 'Double tapped.'),
    ),
    // calls
    (
      RegExp(r'^(?:please\s+)?(?:answer|lift|pick\s*up|accept|attend|receive)(?:\s+(?:the|this|that|my))?(?:\s+(?:incoming|phone))?(?:\s+call|\s+it)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_call', {'action': 'answer'}, 'Answered the call.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:decline|reject|cut|end|hang\s*up|disconnect|ignore)(?:\s+(?:the|this|that|my))?(?:\s+(?:incoming|phone))?(?:\s+call|\s+it)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_call', {'action': 'decline'}, 'Declined the call.'),
    ),
    // pop-over (heads-up) notification: look first, then swipe it right
    (
      RegExp(r'^(?:please\s+)?(?:swipe(?:\s+away)?|swipe\s+right|dismiss|clear|close|remove|hide|delete)\s+(?:the\s+|this\s+|that\s+)?(?:(?:pop\s*-?\s*over|heads?\s*-?\s*up|floating|top|new|incoming)\s+)?(?:notification|alert|banner)\s*[.!]?$|^(?:please\s+)?(?:swipe(?:\s+away)?|dismiss|clear|remove|hide)\s+(?:the\s+|this\s+)?(?:pop\s*-?\s*over|heads?\s*-?\s*up)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_popup', {'action': 'dismiss'}, 'Swiped the notification away.'),
    ),
    // floating popups and ad sheets: press their X
    (
      RegExp(r'^(?:please\s+)?(?:close|dismiss|remove|hide|cancel|exit|press\s+x\s+on|click\s+x\s+on)\s+(?:the\s+|this\s+|that\s+)?(?:(?:ad|advert(?:isement)?|truecaller|caller\s*id|floating|hover|overlay|popup|pop-up|pop\s+up|sheet|bubble|window|dialog)\s*)+(?:popup|pop-up|pop\s+up|card|sheet|window|dialog|overlay|banner|bubble)?\s*[.!]?$|^(?:please\s+)?(?:close|dismiss)\s+(?:it|this|that)\s*[.!]?$|^(?:please\s+)?(?:click|tap|press)\s+(?:on\s+)?(?:the\s+)?(?:x|close)(?:\s+(?:button|icon|mark))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_popup', {'action': 'close'}, 'Closed it.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:open|tap|show)\s+(?:the\s+|this\s+)?(?:pop\s*-?\s*over|pop\s*-?\s*up|heads?\s*-?\s*up)\s*(?:notification|alert|banner)?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_popup', {'action': 'open'}, 'Opened the notification.'),
    ),
    // scrolling
    (
      RegExp(r'^(?:please\s+)?(?:scan|learn|map|tour)\s+(?:all\s+)?(?:my\s+|the\s+)?apps?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('app_scan', {}, 'Touring your apps and remembering where their buttons are.'),
    ),
    // home-screen grid and the notification shade
    (
      RegExp(r'^(?:please\s+)?(?:open|tap|click|launch|select|press)\s+(?:the\s+)?(?:app\s+(?:in|at|on)\s+)?(?:(?:row|line)\s+(\w+)\s*(?:,|and)?\s*(?:column|col|number)?\s*(\w+)?|(\w+)\s+(?:row|line)\s*(?:,|and)?\s*(\w+)?\s*(?:app|icon|column|one)?)(?:\s+(?:on|of|in)\s+(?:the\s+)?(?:home\s*screen|home|launcher|screen))?\s*[.!]?$', caseSensitive: false),
      (m) {
        int? num(String? w) {
          if (w == null) return null;
          final k = w.toLowerCase();
          const o = {'first': 1, 'second': 2, 'third': 3, 'fourth': 4, 'fifth': 5, 'sixth': 6, 'seventh': 7, 'eighth': 8, 'ninth': 9, 'tenth': 10, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10};
          return o[k] ?? int.tryParse(k.replaceAll(RegExp(r'(st|nd|rd|th)$'), ''));
        }
        final r = num(m[1] ?? m[3]);
        final c = num(m[2] ?? m[4]) ?? 1;
        if (r == null) return _simple('reflex_select', {'row': 1, 'col': c}, 'Opened the app.');
        return _simple('reflex_select', {'row': r, 'col': c}, 'Opened the app in row $r, column $c.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:open|show|pull\s+down|swipe\s+down|drop\s+down|bring\s+down|get)\s+(?:the\s+|my\s+)?(?:notification|notifications|status)\s*(?:bar|panel|shade|tray|drawer|centre|center)\s*[.!]?$|^(?:please\s+)?(?:pull|swipe|drop)\s+down\s+(?:the\s+)?notifications?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('ui_press', {'key': 'notifications'}, 'Opened the notification bar.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:open|show|pull\s+down)\s+(?:the\s+)?(?:quick\s+settings|control\s+(?:centre|center|panel))\s*[.!]?$', caseSensitive: false),
      (m) => _simple('ui_press', {'key': 'quick_settings'}, 'Opened quick settings.'),
    ),
    // scrolling: auto, stop, middle/cursor, short-video pagers
    (
      RegExp(r'^(?:please\s+)?(?:stop|cancel|end|pause)\s+(?:the\s+)?(?:auto\s*-?\s*)?(?:scroll(?:ing)?|swiping)\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_scroll', {'stop': true}, 'Stopped scrolling.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:start\s+|begin\s+|keep\s+)?(?:auto\s*-?\s*scroll(?:ing)?|scroll\s+automatically|keep\s+scrolling)(?:\s+(up|down))?(?:\s+(?:the\s+)?(shorts?|reels?))?(?:\s+(?:every|after|each)\s+(\d{1,3})\s*(?:seconds?|secs?|s))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final short = m[2] != null;
        final every = int.tryParse(m[3] ?? '') ?? (short ? 0 : 6);
        return _simple('reflex_scroll', {'direction': (m[1] ?? 'down').toLowerCase(), 'auto': true, 'every': every, if (short) 'style': 'short'}, every == 0 ? 'Auto scrolling: next short when each one ends, ads skipped. Say stop scrolling to end it.' : 'Auto scrolling every $every seconds. Say stop scrolling to end it.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:scroll|swipe)\s+(?:the\s+)?(shorts?|reels?)(?:\s+(up|down))?\s*[.!]?$|^(?:please\s+)?(next|previous)\s+(?:short|reel)\s*[.!]?$', caseSensitive: false),
      (m) {
        final dir = (m[2] ?? (m[3] == 'previous' ? 'up' : 'down')).toLowerCase();
        return _simple('reflex_scroll', {'direction': dir, 'style': 'short'}, dir == 'up' ? 'Previous short.' : 'Next short.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:scroll|swipe)\s+(up|down|left|right)\s+(?:in|at|on|from)\s+(?:the\s+)?(middle|centre|center|cursor|pointer|here|arrow)(?:\s+of\s+the\s+screen)?\s*[.!]?$|^(?:please\s+)?(?:scroll|swipe)\s+(?:in|at|on|from)\s+(?:the\s+)?(middle|centre|center|cursor|pointer|here)(?:\s+(up|down|left|right))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final dir = (m[1] ?? m[4] ?? 'down').toLowerCase();
        final where = (m[2] ?? m[3] ?? 'middle').toLowerCase();
        final at = RegExp('middle|cent').hasMatch(where) ? 'middle' : 'cursor';
        return _simple('reflex_scroll', {'direction': dir, 'at': at}, 'Scrolled $dir.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:scroll|swipe|go|move)\s+(up|down|left|right)(?:\s+(a\s+bit|a\s+little|slightly|one|once|two|twice|three|four|five|a\s+page|a\s+lot|more|(\d{1,2})\s*(?:times|pages)?))?(?:\s+(?:times|pages|screens?))?\s*[.!]?$', caseSensitive: false),
      (m) => _scrollFlow(m[1]!.toLowerCase(), (m[2] ?? '').toLowerCase()),
    ),
    (
      RegExp(r'^(?:please\s+)?(up|down|left|right)\s+(one|once|1|two|twice|three|four|five|a\s+bit|a\s+little|slightly)\s*[.!]?$', caseSensitive: false),
      (m) => _scrollFlow(m[1]!.toLowerCase(), (m[2] ?? '').toLowerCase()),
    ),
    (
      RegExp(r'^(?:please\s+)?(page\s+down|page\s+up|next\s+page|previous\s+page)\s*[.!]?$', caseSensitive: false),
      (m) {
        final d = m[1]!.toLowerCase();
        return _scrollFlow(d.contains('up') || d.contains('previous') ? 'up' : 'down', 'page');
      },
    ),
    // select by position
    (
      RegExp('^(?:please\\s+)?(?:select|tap|click|open|press|choose|pick|go\\s+to)\\s+(?:on\\s+)?(?:the\\s+)?(top|topmost|first|second|third|fourth|fifth|sixth|last|1st|2nd|3rd|4th|5th|6th)\\s+(contact|chat|conversation|message|thread|email|mail)s?(?:\\s+(?:in|on|from)\\s+[a-z ]+)?\\s*[.!]?\$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase();
        final which = (w == 'top' || w == 'topmost') ? 'first' : (_ordMap[w] ?? w);
        return _selectFlow({'which': which, 'kind': 'row'}, 'Opened the $which ${m[2]!.toLowerCase()}.');
      },
    ),
    (
      RegExp('^(?:please\\s+)?(?:select|tap|click|open|press|choose|play|pick)\\s+(?:on\\s+)?(?:the\\s+)?$_ord\\s*(?:one|item|result|video|button|option|link|song)?\\s*[.!]?\$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase();
        final video = RegExp(r'video', caseSensitive: false).hasMatch(m[0]!);
        return _selectFlow({'which': _ordMap[w] ?? w, if (video) 'kind': 'video'}, 'Selected the $w one.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:select|tap|click|open|press|choose|pick)\s+(?:on\s+)?(?:the\s+)?(right\s*-?\s*most|left\s*-?\s*most|top\s*-?\s*most|bottom\s*-?\s*most|top|bottom|lowest|highest)\s*(?:one|item|result|video|button|option|link)?\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
        final edge = switch (w) {
          'rightmost' => 'rightmost',
          'leftmost' => 'leftmost',
          'top' || 'topmost' || 'highest' => 'topmost',
          _ => 'bottommost',
        };
        return _selectFlow({'edge': edge}, 'Selected the $w one.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:select|tap|click|open|press|choose|pick)\s+(?:on\s+)?(?:the\s+)?(?:one|item|option|button|thing)?\s*(below|under|beneath|above|over|(?:to\s+the\s+)?right\s+of|(?:to\s+the\s+)?left\s+of|next\s+to)\s+(?:the\s+)?(.+?)\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase();
        final dir = w.contains('right')
            ? 'right'
            : w.contains('left')
            ? 'left'
            : (w == 'above' || w == 'over')
            ? 'above'
            : w.startsWith('next')
            ? 'next'
            : 'below';
        return _selectFlow({'near': m[2]!.trim(), 'dir': dir}, 'Selected the one $w ${m[2]!.trim()}.');
      },
    ),
    // Quick Settings switches
    (
      RegExp('^(?:please\\s+)?(?:turn|switch|toggle|put|set)\\s+(on|off)\\s+(?:the\\s+)?$_toggleWords\\s*[.!]?\$', caseSensitive: false),
      (m) => _toggleFlow(_tile(m[2]!), m[1]!.toLowerCase()),
    ),
    (
      RegExp('^(?:please\\s+)?(?:turn|switch|toggle|set)\\s+(?:the\\s+)?$_toggleWords\\s+(on|off)\\s*[.!]?\$', caseSensitive: false),
      (m) => _toggleFlow(_tile(m[1]!), m[2]!.toLowerCase()),
    ),
    (
      RegExp('^(?:please\\s+)?(enable|disable|activate|deactivate)\\s+(?:the\\s+)?$_toggleWords\\s*[.!]?\$', caseSensitive: false),
      (m) => _toggleFlow(_tile(m[2]!), (m[1]!.toLowerCase().startsWith('en') || m[1]!.toLowerCase() == 'activate') ? 'on' : 'off'),
    ),
    (
      RegExp('^(?:please\\s+)?(?:connect(?:\\s+to)?|pair|long\\s*press|hold)\\s+(?:the\\s+|a\\s+|my\\s+)?$_toggleWords(?:\\s+(?:device|devices|headphones?|earbuds?|speaker))?\\s*[.!]?\$', caseSensitive: false),
      (m) => _toggleFlow(_tile(m[1]!), 'long_press'),
    ),
  ];

  Stream<AgentEvent> _scrollFlow(String dir, String q) {
    final digits = RegExp(r'\d+').firstMatch(q);
    var amount = 'page';
    var times = 1;
    if (q.contains('bit') || q.contains('little') || q.contains('slight')) {
      amount = 'small';
    } else if (q.contains('lot')) {
      amount = 'big';
    } else if (digits != null) {
      times = int.parse(digits[0]!); // "scroll down 3 times": three pages
    } else if (_numWords.containsKey(q) || q == '1') {
      amount = 'one'; // "down one": about one item
      times = _numWords[q] ?? 1;
    }
    return _simple('reflex_scroll', {'direction': dir, 'amount': amount, 'times': times}, 'Scrolled $dir.');
  }

  Stream<AgentEvent> _selectFlow(Map<String, dynamic> args, String okText) => _flow((c) async {
    final r = await c.call('reflex_select', args);
    if (r.ok) return c.say('$okText (${r.data['tapped']})');
    c.finish(r, '');
  });

  Stream<AgentEvent> _toggleFlow(String target, String state) => _flow((c) async {
    final r = await c.call('reflex_toggle', {'target': target, 'state': state});
    if (!r.ok &&
        const {'accessibility_disabled', 'tool_not_allowed', 'capability_revoked'}.contains(r.errorCode)) {
      // Without Accessibility, Android will not let an app flip a switch: open the page instead.
      final page = settingsPageFor(target);
      if (page != null) {
        final o = await c.call('settings_open', {'page': page});
        return c.finish(
          o,
          'Android doesn\'t let apps toggle this silently - I opened the $page settings so you can switch it.',
        );
      }
    }
    if (!r.ok) return c.finish(r, '');
    c.say(state == 'long_press' ? 'Opened the $target settings so you can pick a device.' : '${r.data['result']}.');
  });

  /// "answer the call and increase the volume", "open youtube then scroll down": every part after
  /// the first must be a reflex; the chain stops at the first failure.
  Stream<AgentEvent>? _chain(String t) {
    final parts = t.split(RegExp(r'\s*(?:,\s*|\band\s+then\b|\bthen\b|\band\b)\s+', caseSensitive: false)).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.length < 2 || parts.length > 4) return null;
    for (var i = 1; i < parts.length; i++) {
      if (RegExp(r'^(?:please\s+)?(?:search|find)\b', caseSensitive: false).hasMatch(parts[i])) return null; // handled with its app
      if (!_reflexRules.any((r) => r.$1.hasMatch(parts[i]))) return null;
    }
    final steps = <Stream<AgentEvent> Function()>[];
    for (var i = 0; i < parts.length; i++) {
      final p = parts[i];
      (RegExp, Stream<AgentEvent> Function(RegExpMatch))? hit;
      for (final r in [..._reflexRules, if (i == 0) ..._rules]) {
        if (r.$1.hasMatch(p)) {
          hit = r;
          break;
        }
      }
      if (hit == null) return null;
      final h = hit;
      steps.add(() => h.$2(h.$1.firstMatch(p)!));
    }
    final ctl = StreamController<AgentEvent>();
    () async {
      for (final s in steps) {
        var failed = false;
        await for (final e in s()) {
          ctl.add(e);
          if (e is AgentFailed) failed = true;
        }
        if (failed) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      await ctl.close();
    }();
    return ctl.stream;
  }

  late final List<(RegExp, Stream<AgentEvent> Function(RegExpMatch))> _rules = [
    // Named apps first: "search resume in drive" is not a web search.
    ..._namedApps,
    // Popular-app actions from the stored app map: no AI, no screen reading.
    (
      RegExp(
        r'^(?:please\s+)?(?:play|watch)\s+(.+?)\s+on\s+youtube\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _app('youtube', 'search_and_play', {'query': m[1]!}, 'Playing "${m[1]}" on YouTube.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:search|find|look\s*up)\s+(?:for\s+)?(.+?)\s+on\s+youtube\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _app(
        'youtube',
        'search',
        {'query': m[1]!},
        'Searched YouTube for "${m[1]}".',
        fallback: ('web_search', {'query': m[1]!, 'engine': 'youtube'}),
      ),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:seek|drag|move|jump|go|skip|scrub)\s+(?:the\s+)?(?:video\s+)?(?:timeline\s+|progress\s*bar\s+|slider\s+)?(?:to|at)\s+(?:the\s+)?(middle|half|halfway|start|beginning|end|\d{1,3}\s*%)\s*(?:of\s+the\s+video)?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) {
        final w = m[1]!.toLowerCase().replaceAll(' ', '');
        final f = switch (w) {
          'middle' || 'half' || 'halfway' => 0.5,
          'start' || 'beginning' => 0.02,
          'end' => 0.97,
          _ => ((int.tryParse(w.replaceAll('%', '')) ?? 50).clamp(0, 100)) / 100.0,
        };
        return _app('youtube', 'seek', {'fraction': f}, 'Moved the timeline to $w.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?(?:open|go\s+to|show|play|switch\s+to)\s+(?:the\s+)?(?:youtube\s+)?(shorts|subscriptions|watch\s+history)(?:\s+(?:tab|page|on\s+youtube|in\s+youtube))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final w = m[1]!.toLowerCase();
        final a = w.startsWith('short') ? 'shorts' : w.startsWith('sub') ? 'subscriptions' : 'history';
        return _app('youtube', a, {}, 'Opened YouTube $a.');
      },
    ),
    (
      RegExp(r'^(?:please\s+)?skip\s+(?:the\s+)?ads?\s*[.!]?$', caseSensitive: false),
      (m) => _app('youtube', 'skip_ad', {}, 'Skipped the ad (if one could be skipped).'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:play|put on)\s+(.+?)\s+(?:on|in|using)\s+spotify\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _app('spotify', 'play', {'query': m[1]!}, 'Playing "${m[1]}" on Spotify.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:take|click|capture)\s+(?:a\s+)?selfie\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _app('camera', 'selfie', {}, 'Took a selfie.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:take|click|capture)\s+(?:a\s+)?(?:photo|picture|pic)\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _app('camera', 'take_photo', {}, 'Took a photo.'),
    ),
    // "show my tasks", "list automations"
    (
      RegExp(
        r'^(?:please\s+)?(?:show|list|what are|what\x27s)\s+(?:me\s+)?(?:my\s+|the\s+)?(tasks|task queue|automations|scheduled actions)\s*[?.!]?$',
        caseSensitive: false,
      ),
      (m) => _flow((c) async {
        final f = appInfo;
        if (f == null) return c.say('Not available here.');
        c.say(
          await f(
            m[1]!.toLowerCase().contains('task') ? 'tasks' : 'automations',
          ),
        );
      }),
    ),
    // "swipe up", "scroll the page down by swiping"
    (
      RegExp(
        r'^(?:please\s+)?swipe\s+(up|down|left|right)\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) {
        final d = m[1]!.toLowerCase();
        final (x1, y1, x2, y2) = switch (d) {
          'up' => (0.5, 0.7, 0.5, 0.3),
          'down' => (0.5, 0.3, 0.5, 0.7),
          'left' => (0.8, 0.5, 0.2, 0.5),
          _ => (0.2, 0.5, 0.8, 0.5),
        };
        return _simple('ui_swipe', {
          'x1': x1,
          'y1': y1,
          'x2': x2,
          'y2': y2,
          'label': 'Swipe $d',
        }, 'Swiped $d.');
      },
    ),
    // "tap at 0.5,0.4"
    (
      RegExp(
        r'^(?:please\s+)?tap\s+at\s+([\d.]+)\s*,\s*([\d.]+)\s*$',
        caseSensitive: false,
      ),
      (m) => _simple('ui_tap_at', {
        'x': double.tryParse(m[1]!) ?? -1,
        'y': double.tryParse(m[2]!) ?? -1,
        'label': 'Tap',
      }, 'Tapped.'),
    ),
    // "highlight region 0.1,0.2,0.6,0.3" / "highlight the search button"
    (
      RegExp(
        r'^(?:please\s+)?highlight\s+region\s+([\d.,\s]+)$',
        caseSensitive: false,
      ),
      (m) => _simple('screen_highlight', {
        'region': m[1]!,
        'note': 'Here',
      }, 'Highlighted that area.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:highlight|point (?:to|at))\s+(?:the\s+)?(.+?)\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _simple('screen_highlight', {
        'target': m[1]!,
        'note': m[1]!,
      }, 'Highlighted "${m[1]}".'),
    ),
    // "run automation morning summary"
    (
      RegExp(
        r'^(?:please\s+)?(?:run|start)\s+(?:the\s+)?automation\s+(.+?)\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _flow((c) async {
        final f = runAutomation;
        if (f == null) return c.say('Not available here.');
        c.say(
          await f(m[1]!)
              ? 'Queued "${m[1]}" as a task.'
              : 'No automation named "${m[1]}". Say "show automations".',
        );
      }),
    ),
    // "open instagram in chrome", "go to github on firefox"
    (
      RegExp(
        '^(?:please\\s+)?(?:open|launch|start|go to|visit)\\s+(.+?)\\s+(?:in|on|with|using)\\s+$_browserWords\\s*[.!]?\$',
        caseSensitive: false,
      ),
      (m) => _web(m[1]!, browser: m[2]!),
    ),
    // "open youtube and search for lofi"
    (
      RegExp(
        '^(?:please\\s+)?(?:open|launch)\\s+$_engines\\s+(?:and|then)\\s+(?:search|look)(?: for| up)?\\s+(.+?)\\s*[.!]?\$',
        caseSensitive: false,
      ),
      (m) => _search(m[2]!, m[1]!),
    ),
    // navigation drawer
    (
      RegExp(r'^(?:please\s+)?(?:open|show|pull\s+out|reveal)\s+(?:the\s+)?(?:navigation|nav)(?:\s+(?:drawer|menu|bar|panel))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_nav', {'action': 'open'}, 'Opened the navigation menu.'),
    ),
    (
      RegExp(r'^(?:please\s+)?(?:close|hide|dismiss|shut)\s+(?:the\s+)?(?:navigation|nav)(?:\s+(?:drawer|menu|bar|panel))?\s*[.!]?$', caseSensitive: false),
      (m) => _simple('reflex_nav', {'action': 'close'}, 'Closed the navigation menu.'),
    ),
    // WhatsApp: "write a message to Amma in WhatsApp saying I will be late"
    (
      RegExp(r'^(?:please\s+)?(?<verb>write|compose|draft|type|send|text|message)\s+(?:a\s+|an\s+)?(?:whatsapp\s+)?(?:message|msg|text)?\s*(?:(?:to\s+)?(?<who>.+?)\s+)?(?:in|on|via|using)\s+whats\s*app(?:\s+to\s+(?<who2>.+?))?(?:\s+(?:saying|that\s+says|that|says|:)\s*(?<txt>.+))?\s*[.!]?$', caseSensitive: false),
      (m) {
        final verb = m.namedGroup('verb')!.toLowerCase();
        final who = (m.namedGroup('who2') ?? m.namedGroup('who') ?? '').replaceAll(RegExp(r'^(?:to|a|the)\s+', caseSensitive: false), '').trim();
        final txt = (m.namedGroup('txt') ?? '').trim();
        final send = verb == 'send' || verb == 'text' || verb == 'message';
        if (who.isEmpty || RegExp(r'^(?:message|msg|text)$', caseSensitive: false).hasMatch(who) || txt.isEmpty) {
          return _flow((c) async {
            final r = await c.call('app_do', {'app': 'whatsapp', 'action': 'open'});
            c.finish(r, 'Opened WhatsApp. Say who it is for and what to write, for example: write a message to Amma in WhatsApp saying I will be late.');
          });
        }
        final (name, nth) = _splitOrdinal(who);
        return _app('whatsapp', send ? 'send_message' : 'draft_message', {'contact': name, 'text': txt, if (nth != null) 'nth': nth},
            send ? 'Sent the WhatsApp message to $name.' : 'Typed the message to $name in WhatsApp. It is not sent yet.');
      },
    ),
    // "open orbit and type hello [and press enter]" - open app, then type into it
    (
      RegExp(
        r'^(?:please\s+)?(?:open|launch)\s+(.+?)\s+(?:and|then)\s+(?:type|write|enter|search(?: for)?)\s+(.+?)(\s+and\s+(?:press\s+)?(?:enter|search|send|submit|go))?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _openAndType(
        m[1]!.trim(),
        m[2]!.trim(),
        submit:
            m[3] != null ||
            RegExp(r'\b(?:and|then)\s+search').hasMatch(m[0]!.toLowerCase()),
      ),
    ),
    // "search for cats on youtube", "google flutter", "look up x"
    (
      RegExp(
        '^(?:please\\s+)?(?:search|look up|google)(?: for)?\\s+(?!(?:a\\s+)?contacts?\\s)(?!.*\\s(?:on|in)\\s+(?:the\\s+)?(?:amazon|flip\\s*kart|discord|twitter|swiggy|zomato|blink\\s*it|spotify|instagram|insta|linked\\s*in|git\\s*hub|play\\s*store|google\\s+photos|albums?|gallery|phone|messages)(?:\\s+app)?\\s*[.!]?\$)(.+?)(?:\\s+(?:on|in)\\s+$_engines)?\\s*[.!]?\$',
        caseSensitive: false,
      ),
      (m) => _search(m[1]!, m[2] ?? 'google'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?watch\s+(.+?)(?:\s+on youtube)?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _search(m[1]!, 'youtube'),
    ),
    // settings
    (
      RegExp(
        '^(?:please\\s+)?(?:open\\s+)?$_pages\\s+settings?\\s*[.!]?\$',
        caseSensitive: false,
      ),
      (m) => _settings(m[1]!),
    ),
    (
      RegExp(
        '^(?:please\\s+)?(?:turn|switch|toggle)\\s+(?:on|off)\\s+(?:the\\s+)?$_pages\\s*[.!]?\$',
        caseSensitive: false,
      ),
      (m) => _settings(m[1]!, toggle: true),
    ),
    // device info
    (
      RegExp(
        r'^(?:what(?:.s| is) (?:my )?)?(?:battery|phone info|device info|storage|how much battery.*)\s*\??$',
        caseSensitive: false,
      ),
      (_) => _deviceInfo(),
    ),
    // notifications (read locally, nothing is sent to any AI)
    (
      RegExp(
        r'^(?:please\s+)?(?:read|show|check|list|what(?:.s| are))\s+(?:me\s+)?(?:my\s+|the\s+)?(?:new\s+|latest\s+|recent\s+)?notifications?\s*\??$',
        caseSensitive: false,
      ),
      (_) => _notifications(),
    ),
    // call
    (
      RegExp(
        r'^(?:please\s+)?(?:call|dial|phone)\s+(\+?[0-9][0-9 ()+-]{2,})\s*$',
        caseSensitive: false,
      ),
      (m) => _simple('phone_dial', {
        'number': m[1]!.trim(),
      }, 'Dialer opened - press call to ring.'),
    ),
    // phone UI actions (need the Accessibility service)
    (
      RegExp(
        r'^(?:please\s+)?(?:press\s+|go\s+)?(back|home|recents)\s*(?:button|key)?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _simple('ui_press', {'key': m[1]!.toLowerCase()}, 'Done.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?scroll\s+(up|down)\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) =>
          _simple('ui_scroll', {'direction': m[1]!.toLowerCase()}, 'Scrolled.'),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:read|what.s on)\s+(?:the\s+|my\s+)?screen\s*\??$',
        caseSensitive: false,
      ),
      (_) => _readScreen(),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:type|write|enter)\s+(.+?)(\s+and\s+(?:press\s+)?(?:enter|search|send|submit|go))?\s*$',
        caseSensitive: false,
      ),
      (m) => _type(m[1]!, submit: m[2] != null),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:click|tap|press|select)\s+(?:on\s+)?(.+?)\s*$',
        caseSensitive: false,
      ),
      (m) => _simple('reflex_click', {'text': m[1]!}, 'Tapped "${m[1]}".'),
    ),
    // open an app (last: most general)
    (
      RegExp(
        r'^(?:please\s+)?(?:open|launch|start|run)\s+(?:the\s+)?(.+?)(?:\s+(?:app|application))?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _openApp(m[1]!.trim()),
    ),
    (
      RegExp(
        r'^(?:please\s+)?(?:find|locate)\s+(?:the\s+|my\s+)?(.+?)(?:\s+(?:app|application))?\s*[.!]?$',
        caseSensitive: false,
      ),
      (m) => _findApps(m[1]!.trim()),
    ),
  ];

  /// Returns null when [text] is not a local command (caller falls back to AI).
  static const _ordWords = {'first': 1, 'second': 2, 'third': 3, 'fourth': 4, 'fifth': 5, '1st': 1, '2nd': 2, '3rd': 3, '4th': 4, '5th': 5, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5};

  /// "second amma" / "amma 2" / "2nd amma" -> ("amma", 2).
  static (String, int?) _splitOrdinal(String who) {
    final w = who.trim();
    final a = RegExp(r'^(?:the\s+)?(first|second|third|fourth|fifth|1st|2nd|3rd|4th|5th)\s+(.+)$', caseSensitive: false).firstMatch(w);
    if (a != null) return (a[2]!.trim(), _ordWords[a[1]!.toLowerCase()]);
    final b = RegExp(r'^(.+?)\s+(?:number\s+|no\.?\s+|#)?(one|two|too|three|four|five|[1-5])$', caseSensitive: false).firstMatch(w);
    if (b != null) return (b[1]!.trim(), int.tryParse(b[2]!) ?? (b[2]!.toLowerCase() == 'too' ? 2 : _ordWords[b[2]!.toLowerCase()]));
    return (w, null);
  }

  /// A request that stopped because two chats had the same name; "second" or "second amma" finishes it.
  static ({String app, String action, Map<String, dynamic> args, DateTime at})? _pendingChoice;

  Stream<AgentEvent>? _answerChoice(String t) {
    final p = _pendingChoice;
    if (p == null || DateTime.now().difference(p.at).inMinutes >= 2) return null;
    // Speech gives "Second, Amma.", "2nd amma", "amma two", "number two", "the second one", "second chat"...
    final c = t.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    const num = r'(first|second|third|fourth|fifth|1st|2nd|3rd|4th|5th|one|two|too|three|four|five|[1-5])';
    final m = RegExp(r'^(?:please )?(?:(?:select|choose|pick|take|open|go with|use|i want|i meant|i mean|want) )?(?:the )?(?:(?:number|option|no) )?' + num + r'(?: one| chat| contact| result)?(?: [a-z ]{1,24})?$').firstMatch(c) ??
        (c.contains('${p.args['contact'] ?? ''}'.toLowerCase().trim().padRight(1, '~')) ? RegExp(r'^(?:[a-z ]{1,24}) (?:number |no |option )?' + num + r'$').firstMatch(c) : null);
    if (m == null) return null;
    final nth = int.tryParse(m[1]!) ?? (m[1] == 'too' ? 2 : _ordWords[m[1]!]);
    if (nth == null) return null;
    _pendingChoice = null;
    return _app(p.app, '${p.action}_pick', {...p.args, 'nth': nth}, 'Done.');
  }

  Stream<AgentEvent>? tryRun(String text) {
    final t = text.trim();
    final choice = _answerChoice(t);
    if (choice != null) return choice;
    // With the numbered boxes on screen, a bare number is a box.
    final box = Reflex.gridOn ? RegExp(r'^(\d{1,2})[.!]?$').firstMatch(t) : null;
    if (box != null) return _simple('reflex_cursor', {'action': 'cell', 'times': int.parse(box[1]!)}, 'Moved to box ${box[1]}.');
    // "search X in <a mapped app>" before the search box of whatever is in front.
    if (RegExp(r'^(?:please\s+)?(?:search|find|look)\b.*\b(?:on|in)\b', caseSensitive: false).hasMatch(t) &&
        !RegExp(r'\b(?:and|then)\b', caseSensitive: false).hasMatch(t)) {
      for (final (re, run) in _namedApps) {
        final m = re.firstMatch(t);
        if (m != null) return run(m);
      }
    }
    for (final (re, run) in _reflexRules) {
      final m = re.firstMatch(t);
      if (m != null) return run(m);
    }
    final chained = _chain(t);
    if (chained != null) return chained;
    // Multi-step or long requests need the AI (and its planner), not a shortcut.
    if (RegExp(
          r'\b(and then|then|after that|afterwards|and remind|and also)\b',
          caseSensitive: false,
        ).hasMatch(t) ||
        t.split(RegExp(r'\s+')).length > 16) {
      return null;
    }
    for (final (re, run) in _rules) {
      final m = re.firstMatch(t);
      if (m != null) return run(m);
    }
    return null;
  }

  /// Carries out a plan made by [CommandBrain], in order, through the same guard and approvals as any
  /// other command. Stops at the first step that fails; [PlanFailed] says whether looking at the screen
  /// could still help.
  Stream<AgentEvent> runPlan(BrainPlan plan, CancelToken cancel) async* {
    final done = <String>[];
    final told = <String>[];
    for (final s in plan.steps) {
      await cancel.waitIfPaused();
      if (cancel.isCancelled) {
        yield const AgentCancelled();
        return;
      }
      final cmd = s.command;
      final run = cmd == null ? _app(s.app!, s.action!, s.args, '') : tryRun(cmd);
      if (run == null) {
        yield PlanFailed('I could not do "$cmd".', done, s.label, canHelp: true);
        return;
      }
      String? failed, code;
      await for (final e in run) {
        switch (e) {
          case AgentFailed():
            failed = e.message;
          case AgentFinal():
            // Answers the user asked for (battery, notifications) are kept; "Opened X." is not.
            if (cmd != null && RegExp(r'^(read|battery|show|what|find|locate)', caseSensitive: false).hasMatch(cmd)) told.add(e.text);
          case ToolFinished():
            if (!e.result.ok) code = e.result.errorCode;
            yield e;
          default:
            yield e;
        }
      }
      if (failed != null) {
        const final_ = {'user_declined', 'accessibility_disabled', 'protected_screen', 'ambiguous', 'not_installed', 'tool_not_allowed', 'capability_revoked'};
        yield PlanFailed(failed, done, s.label, canHelp: !s.sends && !final_.contains(code));
        return;
      }
      done.add(s.label);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    yield AgentFinal(told.isNotEmpty ? told.join('\n') : (plan.say.isEmpty ? 'Done.' : plan.say));
  }

  // ---- plumbing ------------------------------------------------------------

  Stream<AgentEvent> _flow(Future<void> Function(_Ctx c) body) {
    final ctl = StreamController<AgentEvent>();
    () async {
      try {
        await body(_Ctx(this, ctl));
      } catch (e) {
        ctl.add(AgentFailed('Unexpected error: $e'));
      } finally {
        await ctl.close();
      }
    }();
    return ctl.stream;
  }

  Future<ToolResult> _run(
    String id,
    Map<String, dynamic> args,
    StreamController<AgentEvent> out,
  ) async {
    final tool = tools.lookup(id);
    if (tool == null || !skills.activeToolIds.contains(id)) {
      return ToolResult.failure(
        'tool_not_allowed',
        'This needs the skill that provides "$id", which is disabled or missing.',
      );
    }
    out.add(ToolStarted(id, args));
    final res = await guard.run(tool, args, source: source, confirm: _confirm);
    out.add(ToolFinished(id, res));
    return res;
  }

  // ---- flows ---------------------------------------------------------------

  Stream<AgentEvent> _app(
    String app,
    String action,
    Map<String, dynamic> args,
    String okText, {
    (String, Map<String, dynamic>)? fallback,
  }) => _flow((c) async {
    final r = await c.call('app_do', {'app': app, 'action': action, ...args});
    if (!r.ok && r.errorCode == 'ambiguous') {
      _pendingChoice = (app: app, action: action, args: Map<String, dynamic>.from(args), at: DateTime.now());
    }
    if (!r.ok && fallback != null && r.errorCode != 'user_declined') {
      // The app map could not do it (e.g. Accessibility is off): do the simple version.
      final f = await c.call(fallback.$1, fallback.$2);
      c.finish(f, 'Opened the search on the web instead.');
      return;
    }
    c.finish(r, okText);
  });

  Stream<AgentEvent> _simple(
    String tool,
    Map<String, dynamic> args,
    String okText,
  ) => _flow((c) async {
    final r = await c.call(tool, args);
    c.finish(r, okText);
  });

  Stream<AgentEvent> _search(String query, String engine) => _flow((c) async {
    final r = await c.call('web_search', {
      'query': query,
      'engine': engine.toLowerCase(),
    });
    c.finish(
      r,
      'Searching ${engine.toLowerCase() == 'google' ? 'Google' : engine} for "$query".',
    );
  });

  Stream<AgentEvent> _web(String name, {required String browser}) => _flow((
    c,
  ) async {
    final site = resolveSite(name);
    final isDefault = defaultBrowserWords.contains(browser.toLowerCase());
    final args = <String, dynamic>{
      if (!isDefault) 'browser': browser.toLowerCase(),
    };
    if (site == null) {
      // Unknown name: search for it instead of guessing a domain.
      final r = await c.call('web_search', {'query': name, ...args});
      c.finish(
        r,
        'I don\'t know a site called "$name", so I searched Google for it${isDefault ? '' : ' in $browser'}.',
      );
      return;
    }
    final r = await c.call('url_open', {'url': site, ...args});
    final fellBack = r.data['browser_fallback'] == 'true';
    c.finish(
      r,
      'Opened ${Uri.parse(site).host}${isDefault
          ? ''
          : fellBack
          ? ' ($browser isn\'t installed, used your default browser)'
          : ' in $browser'}.',
    );
  });

  Stream<AgentEvent> _settings(String word, {bool toggle = false}) => _flow((
    c,
  ) async {
    final page = settingsPageFor(word);
    if (page == null)
      return c.fail('I don\'t know a settings page called "$word".');
    final r = await c.call('settings_open', {'page': page});
    c.finish(
      r,
      toggle
          ? 'Android doesn\'t let apps toggle this silently - I opened the $page settings so you can switch it.'
          : 'Opened $page settings.',
    );
  });

  Stream<AgentEvent> _deviceInfo() => _flow((c) async {
    final r = await c.call('device_info', {});
    if (!r.ok) return c.finish(r, '');
    final d = r.data;
    c.say(
      'Battery ${d['battery_percent']}%${d['charging'] == true ? ' (charging)' : ''} · ${d['storage_free_gb']} GB free of ${d['storage_total_gb']} GB · ${d['network']} · ${d['model']} · Android ${d['android']}',
    );
  });

  Stream<AgentEvent> _notifications() => _flow((c) async {
    final r = await c.call('notifications_read', {'limit': 10});
    if (!r.ok) return c.finish(r, '');
    final list = (r.data['notifications'] as List? ?? const []);
    if (list.isEmpty) {
      return c.say(
        'No notifications captured yet. (Orbive only sees notifications that arrive after Notification access is on.)',
      );
    }
    c.say(
      [
        for (final n in list.take(10))
          '- ${n['app']}: ${[n['title'], n['text']].where((e) => '$e'.isNotEmpty).join(' - ')}',
      ].join('\n'),
    );
  });

  Stream<AgentEvent> _readScreen() => _flow((c) async {
    final r = await c.call('ui_read', {});
    if (!r.ok) return c.finish(r, '');
    final text = '${r.data['text'] ?? ''}'.trim();
    c.say(text.isEmpty ? 'Nothing readable on screen.' : text);
  });

  Stream<AgentEvent> _type(String text, {required bool submit}) =>
      _flow((c) async {
        final r = await c.call('ui_type', {'text': text});
        if (!r.ok) return c.finish(r, '');
        if (!submit) return c.say('Typed it.');
        final s = await c.call('ui_submit', {});
        c.finish(s, 'Typed it and pressed enter.');
      });

  /// Opens an installed app, waits for it, types text, optionally presses the action key.
  Stream<AgentEvent> _openAndType(
    String app,
    String text, {
    required bool submit,
  }) => _flow((c) async {
    final list = await c.call('app_list', {'query': app});
    if (!list.ok) return c.finish(list, '');
    final apps = _apps(list);
    final lower = app.toLowerCase();
    final exact = apps
        .where((a) => (a['label'] as String).toLowerCase() == lower)
        .toList();
    final pick = exact.length == 1
        ? exact.first
        : (apps.length == 1 ? apps.first : null);
    if (pick == null)
      return c.say(
        apps.isEmpty
            ? 'No installed app matches "$app".'
            : 'Several apps match "$app": ${apps.map((a) => a['label']).join(', ')}.',
      );
    final open = await _launch(c, pick);
    if (!open.ok) return c.finish(open, '');
    await Future<void>.delayed(
      const Duration(milliseconds: 1500),
    ); // let the app draw
    final typed = await c.call('ui_type', {'text': text});
    if (!typed.ok) return c.finish(typed, '');
    if (!submit) return c.say('Opened ${pick['label']} and typed "$text".');
    final s = await c.call('ui_submit', {});
    c.finish(s, 'Opened ${pick['label']}, typed "$text" and pressed enter.');
  });

  Stream<AgentEvent> _findApps(String name) => _flow((c) async {
    final r = await c.call('app_list', {'query': name});
    if (!r.ok) return c.finish(r, '');
    final apps = _apps(r);
    c.say(
      apps.isEmpty
          ? 'No installed app matches "$name".'
          : 'Found: ${apps.map((a) => '${a['label']} (${a['package']})').join(', ')}',
    );
  });

  Stream<AgentEvent> _searchHere(String q) => _flow((c) async {
    final r = await c.call('reflex_search', {'query': q});
    if (r.ok) return c.finish(r, q.isEmpty ? 'Opened the search.' : 'Searched for "$q".');
    const useWeb = {'orbive_in_front', 'no_search_box', 'accessibility_disabled', 'tool_not_allowed', 'capability_revoked'};
    if (q.isNotEmpty && useWeb.contains(r.errorCode)) {
      final w = await c.call('web_search', {'query': q, 'engine': 'google'});
      return c.finish(w, 'Searched the web for "$q".');
    }
    c.finish(r, '');
  });

  late final _namedApps = _appRules();

  /// Voice routes for the main apps. Each app's map (appmaps/*.json) holds the real actions; these
  /// only turn a sentence into `app_do app=... action=...`.
  List<(RegExp, Stream<AgentEvent> Function(RegExpMatch))> _appRules() {
    const apps = {
      'playstore': r'(?:play\s*store|google\s+play|app\s+store)',
      'linkedin': r'(?:linked\s*in)',
      'github': r'(?:git\s*hub)',
      'swiggy': r'(?:swiggy)',
      'zomato': r'(?:zomato|zo\s*mato|so\s*mato)',
      'amazon': r'(?:amazon)',
      'flipkart': r'(?:flipkart|flip\s*kart)',
      'discord': r'(?:discord)',
      'x': r'(?:twitter|x\s+app)',
      'photos': r'(?:google\s+photos)',
      'albums': r'(?:albums?|gallery)',
      'blinkit': r'(?:blink\s*it|grofers)',
      'spotify': r'(?:spotify)',
      'instagram': r'(?:instagram|insta)',
      'messages': r'(?:messages|sms|google\s+messages)',
      'phone': r'(?:phone|dialer|contacts)',
      'gmail': r'(?:gmail)',
      'maps': r'(?:google\s+maps?|maps)',
      'calendar': r'(?:google\s+calend[ae]r|calend[ae]r)',
      'drive': r'(?:google\s+drive|drive)',
      'sheets': r'(?:google\s+sheets|sheets)',
      'files': r'(?:files\s+by\s+google|google\s+files|files|file\s+manager)',
      'clock': r'(?:clock)',
      'classroom': r'(?:google\s+classroom|class\s*room)',
      'outlook': r'(?:outlook|out\s+look)',
      'vivomusic': r'(?:vivo\s+music|music\s+(?:player|app))',
      'strava': r'(?:strava)',
      'substack': r'(?:sub\s*stack)',
    };
    // Maps with no search action.
    const noSearch = {'clock', 'classroom', 'strava', 'substack'};
    const nav = {
      'playstore': {'apps': 'apps', 'games': 'games'},
      'linkedin': {'home': 'home', 'feed': 'home', 'network': 'network', 'my network': 'network', 'notifications': 'notifications', 'jobs': 'jobs', 'messages': 'messages', 'messaging': 'messages'},
      'github': {'home': 'home', 'notifications': 'notifications', 'profile': 'profile', 'explore': 'explore'},
      'zomato': {'delivery': 'delivery', 'dining': 'dining', 'dining out': 'dining', 'cart': 'cart', 'orders': 'orders', 'past orders': 'orders', 'order history': 'orders'},
      'swiggy': {'food': 'food', 'instamart': 'instamart', 'dineout': 'dineout', 'cart': 'cart', 'orders': 'orders', 'past orders': 'orders'},
      'blinkit': {'cart': 'cart', 'categories': 'categories', 'orders': 'orders', 'past orders': 'orders'},
      'spotify': {'home': 'home', 'library': 'library', 'your library': 'library'},
      'instagram': {'home': 'home', 'feed': 'home', 'profile': 'profile', 'reels': 'reels', 'messages': 'messages'},
      'messages': {'new chat': 'new_chat', 'new conversation': 'new_chat'},
      'amazon': {'cart': 'cart', 'orders': 'orders', 'my orders': 'orders'},
      'flipkart': {'cart': 'cart', 'orders': 'orders', 'my orders': 'orders'},
      'discord': {'notifications': 'notifications', 'messages': 'messages', 'dms': 'messages'},
      'x': {'home': 'home', 'notifications': 'notifications', 'messages': 'messages'},
      'photos': {'albums': 'albums', 'collections': 'albums', 'photos': 'photos'},
      'albums': {'albums': 'albums', 'photos': 'photos'},
      'phone': {'recents': 'recents', 'call log': 'recents', 'recent calls': 'recents', 'contacts': 'contacts', 'keypad': 'keypad', 'dialpad': 'keypad', 'favorites': 'favorites', 'favourites': 'favorites'},
      'gmail': {'inbox': 'open_inbox', 'compose': 'compose', 'new mail': 'compose', 'new email': 'compose'},
      'maps': {'explore': 'explore', 'saved': 'saved', 'saved places': 'saved'},
      'calendar': {'today': 'today', 'tasks': 'tasks'},
      'drive': {'home': 'home', 'starred': 'starred', 'starred files': 'starred', 'shared': 'shared', 'shared files': 'shared', 'files': 'files', 'my drive': 'files'},
      'sheets': {'home': 'open'},
      'files': {'home': 'open'},
      'clock': {'alarm': 'alarms', 'alarms': 'alarms', 'world clock': 'world_clock', 'stopwatch': 'stopwatch', 'timer': 'timer'},
      'classroom': {'to do': 'todo', 'to-do': 'todo', 'to do list': 'todo', 'to-do list': 'todo', 'todo list': 'todo', 'assignments': 'todo'},
      'outlook': {'inbox': 'inbox', 'mail': 'inbox', 'calendar': 'calendar', 'notifications': 'notifications'},
      'vivomusic': {'songs': 'songs', 'artists': 'artists', 'albums': 'albums'},
      'strava': {'home': 'home', 'maps': 'maps', 'groups': 'groups', 'activities': 'you', 'profile': 'you'},
      'substack': {'home': 'home', 'reading list': 'read', 'podcasts': 'podcasts', 'activity': 'activity'},
    };
    final out = <(RegExp, Stream<AgentEvent> Function(RegExpMatch))>[];
    apps.forEach((key, names) {
      // "search X on swiggy", "find X in play store"
      if (!noSearch.contains(key)) out.add((
        RegExp('^(?:please\\s+)?(?:search|find|look\\s*up)\\s+(?:for\\s+)?(.+?)\\s+(?:on|in)\\s+(?:the\\s+)?$names(?:\\s+app)?\\s*[.!]?\$', caseSensitive: false),
        (m) => key == 'maps' ? _simple('maps_search', {'query': m[1]!}, 'Showing "${m[1]}" on the map.') : _app(key, 'search', {'query': m[1]!}, 'Searched ${key == 'playstore' ? 'the Play Store' : key} for "${m[1]}".'),
      ));
      // "open notifications in linkedin", "show my cart on blinkit", "go to library in spotify"
      final words = nav[key]!.keys.map((w) => w.replaceAll(' ', r'\s+')).join('|');
      out.add((
        RegExp('^(?:please\\s+)?(?:open|show|go\\s+to|take\\s+me\\s+to|check)\\s+(?:my\\s+|the\\s+)?($words)\\s+(?:in|on|of)\\s+(?:the\\s+)?$names(?:\\s+app)?\\s*[.!]?\$', caseSensitive: false),
        (m) {
          final w = m[1]!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
          return _app(key, nav[key]![w] ?? w, {}, 'Opened $w.');
        },
      ));
    });
    // "select the second result on zomato", "open the 3rd restaurant in swiggy" (never orders)
    const ordn = {'first': 1, 'second': 2, 'third': 3, 'fourth': 4, 'fifth': 5, '1st': 1, '2nd': 2, '3rd': 3, '4th': 4, '5th': 5};
    apps.forEach((key, names) {
      if (!const ['zomato', 'swiggy', 'blinkit', 'playstore', 'linkedin', 'github', 'amazon', 'flipkart'].contains(key)) return;
      out.add((
        RegExp('^(?:please\\s+)?(?:search\\s+(?:for\\s+)?(.+?)\\s+(?:on|in)\\s+(?:the\\s+)?$names\\s+(?:and\\s+)?(?:then\\s+)?)?(?:select|open|pick|choose|tap)\\s+(?:the\\s+)?(first|second|third|fourth|fifth|1st|2nd|3rd|4th|5th)\\s+(?:result|restaurant|one|item|dish|product|app|option)(?:\\s+(?:on|in)\\s+(?:the\\s+)?$names)?\\s*[.!]?\$', caseSensitive: false),
        (m) => (m[1] ?? '').isEmpty
            ? _simple('reflex_select', {'which': const {1: 'first', 2: 'second', 3: 'third', 4: 'fourth', 5: 'fifth'}[ordn[m[2]!.toLowerCase()] ?? 1]}, 'Selected it.')
            : _app(key, 'select_result', {'query': m[1]!, 'index': ordn[m[2]!.toLowerCase()] ?? 1}, 'Opened result ${m[2]} for "${m[1]}".'),
      ));
    });
    out.addAll([
      (
        RegExp(r'^(?:please\s+)?(?:(?:get|show|give)\s+(?:me\s+)?)?(?:the\s+)?(?:directions?|route|way)\s+to\s+(.+?)(?:\s+(?:on|in)\s+(?:google\s+)?maps)?\s*[.!]?$', caseSensitive: false),
        (m) => _simple('maps_directions', {'destination': m[1]!}, 'Directions to ${m[1]}.'),
      ),
      (
        RegExp('^(?:please\\s+)?(?:install|get|download)\\s+(.+?)\\s+(?:from|on|in)\\s+(?:the\\s+)?${apps['playstore']}\\s*[.!]?\$', caseSensitive: false),
        (m) => _app('playstore', 'install', {'query': m[1]!}, 'Started the install of "${m[1]}".'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:ask|tell)\s+chat\s*gpt\s+(?:to\s+|about\s+|that\s+)?(.+?)\s*[.!]?$', caseSensitive: false),
        (m) => _app('chatgpt', 'ask', {'query': m[1]!}, 'Asked ChatGPT.'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:like|heart)\s+(?:this|the|current)\s+(?:song|track)\s*[.!]?$', caseSensitive: false),
        (m) => _app('spotify', 'like', {}, 'Liked the song.'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:like|heart)\s+(?:this|the)\s+(?:post|reel|photo|picture)\s*[.!]?$', caseSensitive: false),
        (m) => _app('instagram', 'like', {}, 'Liked it.'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:next\s+reel|next\s+short)\s*[.!]?$', caseSensitive: false),
        (m) => _app('instagram', 'next_reel', {}, 'Next reel.'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:shuffle)(?:\s+(?:on|my\s+music|the\s+music))?\s*[.!]?$', caseSensitive: false),
        (m) => _app('spotify', 'shuffle', {}, 'Toggled shuffle.'),
      ),
      (
        RegExp(r'^(?:please\s+)?(?:search|find)\s+(?:for\s+)?(?:a\s+)?contact\s+(.+?)\s*[.!]?$', caseSensitive: false),
        (m) => _app('phone', 'open_contact', {'query': m[1]!}, 'Found "${m[1]}" in your contacts.'),
      ),
    ]);
    return out;
  }

  /// Open with the arrow and a check that it really came to the front; plain launch if the
  /// reflex engine is unavailable (for example Accessibility is off).
  Future<ToolResult> _launch(_Ctx c, Map<String, dynamic> pick) async {
    final r = await c.call('reflex_open_app', {'package_name': pick['package'], 'label': pick["label"]});
    if (r.ok) return r;
    const unavailable = {'accessibility_disabled', 'tool_not_allowed', 'capability_revoked'};
    if (unavailable.contains(r.errorCode)) {
      return c.call('app_open', {'package_name': pick['package']});
    }
    return r;
  }

  /// Edit distance, for app names the recogniser spelled wrongly ("charge gpt" for "ChatGPT").
  static int _dist(String a, String b) {
    if (a == b) return 0;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce((x, y) => x < y ? x : y);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// The one installed app whose name is clearly the closest to what was heard, or null.
  Future<Map<String, dynamic>?> _closestApp(_Ctx c, String heard) async {
    final all = await c.call('app_list', {'query': '', 'limit': 500});
    if (!all.ok) return null;
    final q = _squash(heard);
    if (q.length < 4) return null;
    Map<String, dynamic>? best;
    var bd = 99, second = 99;
    for (final a in _apps(all)) {
      final l = _squash(a['label'] as String);
      if (l.isEmpty) continue;
      final d = _dist(q, l);
      if (d < bd) {
        second = bd;
        bd = d;
        best = a;
      } else if (d < second) {
        second = d;
      }
    }
    final limit = (q.length / 4).floor().clamp(1, 3);
    return best != null && bd <= limit && second > bd ? best : null;
  }

  /// "you tube", "what's app": spaces and punctuation do not matter when matching app names.
  static String _squash(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  Stream<AgentEvent> _openApp(String name) => _flow((c) async {
    // "open example.com" is a website, not an app.
    if (looksLikeUrlOrDomain(name)) {
      final r = await c.call('url_open', {'url': resolveSite(name)!});
      return c.finish(r, 'Opened $name.');
    }
    var list = await c.call('app_list', {'query': name});
    if (!list.ok) return c.finish(list, '');
    var apps = _apps(list);
    if (apps.isEmpty && _squash(name) != name.toLowerCase()) {
      list = await c.call('app_list', {'query': _squash(name)});
      if (list.ok) apps = _apps(list);
    }
    final lower = name.toLowerCase();
    Map<String, dynamic>? pick;
    final exact = apps
        .where((a) => _squash(a['label'] as String) == _squash(name))
        .toList();
    if (exact.length == 1) {
      pick = exact.first;
    } else if (apps.length == 1) {
      pick = apps.first;
    } else {
      final starts = apps
          .where((a) => (a['label'] as String).toLowerCase().startsWith(lower))
          .toList();
      if (starts.length == 1) pick = starts.first;
    }
    if (pick != null) {
      final r = await _launch(c, pick);
      return c.finish(r, 'Opened ${pick['label']}.');
    }
    if (apps.length > 1) {
      return c.say(
        'Several apps match "$name": ${apps.map((a) => a['label']).join(', ')}. Say which one.',
      );
    }
    // Not installed: fall back to the website when we know it.
    final site = resolveSite(name);
    if (site != null) {
      final r = await c.call('url_open', {'url': site});
      return c.finish(
        r,
        '$name isn\'t installed on this phone, so I opened ${Uri.parse(site).host} in your browser.',
      );
    }
    // A misheard app name ("charge gpt")? Pick the closest installed app when it is clearly closest.
    final near = await _closestApp(c, name);
    if (near != null) {
      final r = await _launch(c, near);
      return c.finish(r, 'Opened ${near['label']}.');
    }
    // Not an app: maybe it is something on the screen ("open <video title>").
    final onScreen = await c.call('reflex_click', {'text': name});
    if (onScreen.ok) return c.finish(onScreen, 'Opened "$name".');
    c.say(
      'I couldn\'t find an app or anything on screen called "$name". Try "search $name" to look it up on the web.',
    );
  });

  List<Map<String, dynamic>> _apps(ToolResult r) =>
      ((r.data['apps'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
}

/// A planned step did not work.
class PlanFailed extends AgentFailed {
  const PlanFailed(super.message, this.done, this.step, {required this.canHelp});
  final List<String> done;
  final String step;
  final bool canHelp;
}

class _Ctx {
  _Ctx(this._r, this._out);
  final LocalCommandRunner _r;
  final StreamController<AgentEvent> _out;

  Future<ToolResult> call(String id, Map<String, dynamic> args) =>
      _r._run(id, args, _out);
  void say(String t) => _out.add(AgentFinal(t));
  void fail(String t) => _out.add(AgentFailed(t));

  /// Success text, or a precise failure message (with a hint when the
  /// Accessibility service is the missing piece).
  void finish(ToolResult r, String okText) {
    if (r.ok) {
      if (okText.isNotEmpty) say(okText);
      return;
    }
    switch (r.errorCode) {
      case 'accessibility_disabled':
        fail(
          'Turn on Orbive in Android Settings > Accessibility first (Orbive > Settings tab has a button).',
        );
      case 'user_declined':
        fail('Cancelled - you declined that action.');
      default:
        fail('${r.message ?? r.errorCode}');
    }
  }
}
