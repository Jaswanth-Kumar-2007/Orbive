import '../../core/execution/tool.dart';
import '../../core/providers/ai_provider.dart' show DataClass;
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import '../android_bridge/native_gateway.dart';
import 'reflex.dart';

Map<String, dynamic> _schema(Map<String, dynamic> props, [List<String> req = const []]) =>
    {'type': 'object', 'properties': props, 'required': req};

int? _int(Object? v) => v == null ? null : int.tryParse('$v');

void registerReflexTools(ToolRegistry r, NativeGateway n) {
  final x = Reflex(n);

  r.register(ToolDefinition(
    id: 'reflex_volume',
    description:
        'Change the phone volume directly (the Settings app does not open). action: up, down, max, min, mute, unmute, set (level 0-100). level for up/down = number of steps. stream: music (default), ring, call, alarm. During a call it changes the call volume.',
    sensitivity: Sensitivity.low,
    parameters: _schema({
      'action': {'type': 'string', 'enum': ['up', 'down', 'max', 'min', 'mute', 'unmute', 'set']},
      'level': {'type': 'integer'},
      'stream': {'type': 'string'},
    }, ['action']),
    handler: (a) => x.volume('${a['action']}', level: _int(a['level']), stream: a['stream'] as String?),
  ));

  r.register(ToolDefinition(
    id: 'reflex_ringer',
    description: 'Switch the phone ringer mode: vibrate (no sound, buzz), silent (needs Do Not Disturb access, else vibrate), normal (ring).',
    sensitivity: Sensitivity.low,
    parameters: _schema({'mode': {'type': 'string', 'enum': ['vibrate', 'silent', 'normal']}}, ['mode']),
    handler: (a) => x.ringer('${a['mode']}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_open_app',
    description:
        'Open an installed app and confirm it is in front. If the phone blocks the direct launch, goes Home and taps the app icon with the on-screen arrow. package_name from app_list, label is its name.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({'package_name': {'type': 'string'}, 'label': {'type': 'string'}}, ['package_name', 'label']),
    timeout: const Duration(seconds: 90),
    handler: (a) => x.openApp('${a['package_name']}', '${a['label']}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_click',
    description:
        'Tap something on the current screen by its name (a button, a video title, a result, a tab). Uses the screen structure first and reads the screen (OCR) when the name is only in an image. Skips ads and refuses destructive words.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({'text': {'type': 'string'}, 'hold': {'type': 'boolean'}}, ['text']),
    timeout: const Duration(seconds: 45),
    handler: (a) => x.clickText('${a['text']}', hold: a['hold'] == true),
  ));

  r.register(ToolDefinition(
    id: 'reflex_search',
    description:
        'Use the search of the app that is in front: finds its search control, opens it and types the query (if any) and runs it. Works in any app.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({'query': {'type': 'string'}}),
    timeout: const Duration(seconds: 45),
    handler: (a) => x.search('${a['query'] ?? ''}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_recents',
    description:
        'Recent apps, done the way THIS phone does it. action: open | clear_all (close every app) | close_app (swipe one app away; give app). It learns the phone\'s recents layout and where "clear all" is.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({
      'action': {'type': 'string', 'enum': ['open', 'clear_all', 'close_app']},
      'app': {'type': 'string'},
    }, ['action']),
    timeout: const Duration(seconds: 75),
    handler: (a) => x.recents('${a['action']}', app: a['app'] as String?),
  ));

  r.register(ToolDefinition(
    id: 'reflex_last_app',
    description: 'Switch back to the app that was in front before the current one.',
    sensitivity: Sensitivity.low,
    parameters: _schema({}),
    timeout: const Duration(seconds: 30),
    handler: (_) => x.lastApp(),
  ));

  r.register(ToolDefinition(
    id: 'reflex_scan_phone',
    description:
        'Learn how this phone behaves (brand skin, gesture or button navigation, recents layout, where Clear all is) and remember it. Returns what it learned.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({}),
    timeout: const Duration(seconds: 40),
    handler: (_) => x.scanPhone(),
  ));

  r.register(ToolDefinition(
    id: 'reflex_cursor',
    description:
        'Drive the on-screen cursor. action: move (direction up/down/left/right, amount small/normal/big, times), goto (spot: top, bottom, left, right, center, top left, ... with small nudges like "bottom centre slightly right"; or target: the name of a control on screen, e.g. target="Skills", to put the cursor on it without tapping), click, long_press, double_tap (act where the cursor is), next (jump to the neighbouring control in a direction), snap (nearest control), back (previous place), grid (direction on/off: numbered boxes 1-50), cell (times = box number), glide (keep moving in a direction until stopped), where.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({
      'action': {'type': 'string', 'enum': ['move', 'goto', 'click', 'long_press', 'double_tap', 'next', 'snap', 'back', 'grid', 'cell', 'glide', 'where']},
      'direction': {'type': 'string', 'description': 'up, down, left, right, or two of them ("up left"); on/off for grid'},
      'amount': {'type': 'string', 'enum': ['tiny', 'small', 'normal', 'big']},
      'percent': {'type': 'number', 'description': 'Exact distance to move, percent of the screen'},
      'x': {'type': 'number', 'description': 'goto: percent across'},
      'y': {'type': 'number', 'description': 'goto: percent down'},
      'times': {'type': 'integer'},
      'spot': {'type': 'string'},
      'target': {'type': 'string'},
    }, ['action']),
    handler: (a) => x.cursor('${a['action']}',
        target: a['target'] as String?,
        percent: (a['percent'] as num?)?.toDouble(), x: (a['x'] as num?)?.toDouble(), y: (a['y'] as num?)?.toDouble(),
        direction: a['direction'] as String?, amount: '${a['amount'] ?? 'normal'}', times: _int(a['times']) ?? 1, spot: a['spot'] as String?),
  ));

  r.register(ToolDefinition(
    id: 'reflex_call',
    description:
        'Answer or decline an incoming call: presses the on-screen button, or slides up (answer) / down (decline) like a finger would, then falls back to the phone system. action: answer | decline.',
    sensitivity: Sensitivity.low,
    parameters: _schema({'action': {'type': 'string', 'enum': ['answer', 'decline']}}, ['action']),
    handler: (a) => x.call('${a['action']}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_nav',
    description: 'Open or close the navigation drawer (side menu) of the app in front: action open taps its menu button (or pulls it from the left edge), close taps its close button or swipes it shut.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({'action': {'type': 'string', 'enum': ['open', 'close']}}, ['action']),
    handler: (a) => x.nav('${a['action']}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_popup',
    description:
        'Handle the pop-over (heads-up) notification that drops from the top: action dismiss swipes it away to the right (checks one is showing first), open taps it, close presses the X of a floating popup or ad sheet.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({'action': {'type': 'string', 'enum': ['dismiss', 'open', 'close']}}, ['action']),
    handler: (a) => x.popup('${a['action']}'),
  ));

  r.register(ToolDefinition(
    id: 'reflex_scroll',
    description:
        'Scroll the current screen with a real swipe. direction up/down/left/right. amount: small, one (about one item), page (default), big. times 1-12. at: "middle" scrolls the centre of the screen, "cursor" scrolls where the pointer is. style "short" is a quick flick for Shorts/Reels pagers (next/previous clip). auto=true keeps scrolling: with style=short and no `every` it moves to the next clip when each one finishes and flicks past ads; otherwise every `every` seconds (default 8). It runs until stop=true, the app changes, or 20 minutes pass.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({
      'direction': {'type': 'string', 'enum': ['up', 'down', 'left', 'right']},
      'amount': {'type': 'string', 'enum': ['small', 'one', 'page', 'big']},
      'times': {'type': 'integer'},
      'at': {'type': 'string', 'enum': ['middle', 'cursor']},
      'style': {'type': 'string', 'enum': ['normal', 'short']},
      'auto': {'type': 'boolean'},
      'every': {'type': 'integer'},
      'stop': {'type': 'boolean'},
    }, []),
    handler: (a) async {
      if (a['stop'] == true) {
        x.stopAutoScroll();
        return const ToolResult.success({'status': 'stopped'});
      }
      final dir = '${a['direction'] ?? 'down'}';
      final at = a['at'] as String?;
      final style = '${a['style'] ?? 'normal'}';
      if (a['auto'] == true) return x.autoScroll(dir, seconds: _int(a['every']) ?? (style == 'short' ? 0 : 8), at: at, style: style);
      return x.scroll(dir, amount: '${a['amount'] ?? 'page'}', times: _int(a['times']) ?? 1, at: at, style: style);
    },
  ));

  r.register(ToolDefinition(
    id: 'reflex_select',
    description:
        'Select something on screen by POSITION, no reading needed. which: first..tenth, last or a number (reading order); edge: rightmost, leftmost, topmost, bottommost; kind: video | button | any; near + dir: the item below/above/left/right of a label that is on screen (e.g. near="Bluetooth" dir=below). row + col: the app in that row (from the top) and column (from the left) of the home screen grid, e.g. row=6 col=1; goes Home first. hold=true long-presses.',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({
      'which': {'type': 'string'},
      'edge': {'type': 'string', 'enum': ['rightmost', 'leftmost', 'topmost', 'bottommost']},
      'kind': {'type': 'string', 'enum': ['video', 'button', 'row', 'any']},
      'near': {'type': 'string'},
      'dir': {'type': 'string', 'enum': ['below', 'above', 'left', 'right', 'next']},
      'hold': {'type': 'boolean'},
      'row': {'type': 'integer'},
      'col': {'type': 'integer'},
    }),
    handler: (a) => x.select(
      row: _int(a['row']),
      col: _int(a['col']),
      which: a['which'] as String?,
      edge: a['edge'] as String?,
      kind: a['kind'] as String?,
      near: a['near'] as String?,
      dir: a['dir'] as String?,
      hold: a['hold'] == true,
    ),
  ));

  r.register(ToolDefinition(
    id: 'reflex_toggle',
    description:
        'Turn a Quick Settings switch on/off by pulling down the panel and tapping its tile: bluetooth, wifi, flashlight, airplane, data, hotspot, rotate, dnd, location, nfc. state: on | off | long_press (long-press opens that setting\'s page, e.g. to connect a Bluetooth device).',
    sensitivity: Sensitivity.low,
    dataClass: DataClass.screen,
    parameters: _schema({
      'target': {'type': 'string'},
      'state': {'type': 'string', 'enum': ['on', 'off', 'long_press']},
    }, ['target', 'state']),
    handler: (a) => x.toggle('${a['target']}', '${a['state']}'),
  ));
}
