import '../../core/agent/web_targets.dart';
import '../../core/execution/tool.dart';
import '../../core/providers/ai_provider.dart' show DataClass;
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import '../../core/security/privacy_shield.dart';
import 'native_gateway.dart';

/// Payment and banking screens are never read out to an AI, whatever tool asks.
Future<ToolResult?> protectedScreenBlock(NativeGateway n) async {
  final o = await n.execute('accessibility-control', 'observe', {});
  if (!o.ok) return null;
  final labels = [
    for (final line in (o.data['elements'] ?? '').split('\n')) line.split(' | ').length > 1 ? line.split(' | ')[1] : '',
  ];
  final why = ProtectedScreen.check(o.data['package'] ?? '', labels);
  if (why == null) return null;
  return ToolResult.failure(
    'protected_screen',
    '$why Orbive does not read payment screens to the AI. Please do this step yourself, then tell me to continue.',
  );
}

Future<ToolResult> _call(
  NativeGateway n,
  String skill,
  String action,
  Map<String, String> params, {
  Map<String, dynamic> Function(Map<String, String>)? map,
}) async {
  final r = await n.execute(skill, action, params);
  if (!r.ok)
    return ToolResult.failure(
      r.errorCode ?? 'native_error',
      r.message ?? 'failed',
    );
  return ToolResult.success(
    map != null ? map(r.data) : Map<String, dynamic>.from(r.data),
  );
}

/// UI actions right after launching an app can race the new window; retry briefly.
/// Labels that mean "this cannot be undone or sends something": always ask the user.
final _destructive = RegExp(
  r'\b(delete|remove|trash|erase|discard|clear all|uninstall|factory reset|format|send|post|publish|share|pay|buy|purchase|order|checkout|transfer|confirm|sign out|log out|unfollow|block|submit)\b',
  caseSensitive: false,
);

Sensitivity _clickRisk(Map<String, dynamic> a) =>
    _destructive.hasMatch('${a['label'] ?? ''}')
    ? Sensitivity.high
    : Sensitivity.low;

/// Glide the on-screen pointer to [label] first, so the user sees what is about to be tapped.
Future<void> _pointAt(NativeGateway n, String label) async {
  final b = await n.execute('accessibility-control', 'find_bounds', {
    'label': label,
  });
  if (!b.ok) return;
  final l = int.tryParse(b.data['left'] ?? ''),
      t = int.tryParse(b.data['top'] ?? '');
  final r = int.tryParse(b.data['right'] ?? ''),
      bt = int.tryParse(b.data['bottom'] ?? '');
  if (l == null || t == null || r == null || bt == null) return;
  final m = await n.execute('system', 'pointer_move', {
    'x': '${(l + r) ~/ 2}',
    'y': '${(t + bt) ~/ 2}',
    'ms': '550',
    'note': label,
  });
  if (m.ok) await Future<void>.delayed(const Duration(milliseconds: 650));
}

/// The pointer visits the keyboard keys for the text, so you can watch it "type".
/// Purely visual: the text is entered through the accessibility service afterwards.
Future<void> _pointerTypes(NativeGateway n, String text) async {
  try {
    final p = await n.execute('accessibility-control', 'keyboard_path', {
      'text': text,
    });
    if (!p.ok) return;
    final pts = (p.data['points'] ?? '').split(';').where((s) => s.isNotEmpty);
    for (final s in pts) {
      final f = s.split(',');
      if (f.length < 3) continue;
      await n.execute('system', 'pointer_move', {
        'x': f[0],
        'y': f[1],
        'ms': '110',
        'note': f[2],
      });
      await Future<void>.delayed(const Duration(milliseconds: 140));
    }
  } catch (_) {
    // visual only; never block typing
  }
}

/// A gesture is injected asynchronously by Android; wait for it to finish before the next step.
Future<ToolResult> _afterGesture(NativeGateway n, ToolResult r, int ms) async {
  if (r.ok) await Future<void>.delayed(Duration(milliseconds: ms + 350));
  return _withScreen(n, r);
}

/// Attach the screen as it looks after an action, so the agent does not spend a step on observing.
Future<ToolResult> _withScreen(NativeGateway n, ToolResult r) async {
  if (!r.ok) return r;
  try {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final o = await n.execute('accessibility-control', 'observe', {});
    if (!o.ok) return r;
    return ToolResult.success({
      ...r.data,
      'screen_after': 'epoch ${o.data['epoch']}, app ${o.data['package']}',
      'epoch': o.data['epoch'],
      'elements': o.data['elements'],
    });
  } catch (_) {
    return r;
  }
}

double? _frac(Object? v) {
  final d = double.tryParse('$v');
  return d == null || d < 0 || d > 1 ? null : d;
}

Future<ToolResult> _retryUi(Future<ToolResult> Function() run) async {
  ToolResult r = await run();
  for (
    var i = 0;
    i < 6 &&
        !r.ok &&
        const {
          'no_input_field',
          'no_window',
          'not_found',
        }.contains(r.errorCode);
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    r = await run();
  }
  return r;
}

Map<String, dynamic> _schema(
  Map<String, Map<String, dynamic>> props, [
  List<String> required = const [],
]) => {
  'type': 'object',
  'properties': props,
  if (required.isNotEmpty) 'required': required,
};

/// Registers browser, settings, device-info, communication, calendar and
/// accessibility tools. Each maps onto one allowlisted native action.
void registerDeviceTools(ToolRegistry r, NativeGateway n) {
  r.register(
    ToolDefinition(
      id: 'url_open',
      description:
          'Open a web page (http/https). Optionally in a specific browser: chrome, firefox, edge, brave, opera. Use this when an app is not installed or the user asks for a website / "in Chrome".',
      parameters: _schema(
        {
          'url': {
            'type': 'string',
            'description': 'Full https URL, e.g. https://www.instagram.com',
          },
          'browser': {
            'type': 'string',
            'description':
                'Optional: chrome, firefox, edge, brave, opera. Omit for the default browser.',
          },
        },
        ['url'],
      ),
      handler: (a) => _call(n, 'phone-control', 'open_url', {
        'url': '${a['url']}',
        if (a['browser'] != null)
          'browser': browserPackageFor('${a['browser']}') ?? '',
      }),
    ),
  );

  r.register(
    ToolDefinition(
      id: 'web_search',
      description:
          'Open a Google, YouTube or Maps search page in the browser. Use ONLY when the user wants a web page; to search or act inside an installed app, use app_open and the ui_* tools. It does not read results back.',
      parameters: _schema(
        {
          'query': {'type': 'string'},
          'engine': {
            'type': 'string',
            'description': 'google (default), youtube, or maps',
          },
          'browser': {
            'type': 'string',
            'description': 'Optional browser, e.g. chrome',
          },
        },
        ['query'],
      ),
      handler: (a) => _call(n, 'phone-control', 'open_url', {
        'url': searchUrl('${a['query']}', engine: '${a['engine'] ?? 'google'}'),
        if (a['browser'] != null)
          'browser': browserPackageFor('${a['browser']}') ?? '',
      }),
    ),
  );

  r.register(
    ToolDefinition(
      id: 'settings_open',
      description:
          'Open an Android settings screen. Apps cannot silently toggle Wi-Fi/Bluetooth; this opens the screen so the user can.',
      parameters: _schema(
        {
          'page': {
            'type': 'string',
            'description': 'One of: ${settingsPages.join(', ')}',
          },
        },
        ['page'],
      ),
      handler: (a) {
        final p = settingsPageFor('${a['page']}');
        if (p == null)
          return Future.value(
            ToolResult.failure(
              'unknown_page',
              'Unknown settings page "${a['page']}".',
            ),
          );
        return _call(n, 'phone-control', 'open_settings', {'page': p});
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'device_info',
      description:
          'Read device model, Android version, battery level and charging state, free storage and network type.',
      parameters: _schema({}),
      handler: (_) => _call(
        n,
        'phone-control',
        'device_info',
        {},
        map: (d) => {
          'model': d['model'],
          'android': d['android'],
          'battery_percent': int.tryParse(d['battery_percent'] ?? ''),
          'charging': d['charging'] == 'true',
          'storage_free_gb': d['storage_free_gb'],
          'storage_total_gb': d['storage_total_gb'],
          'network': d['network'],
        },
      ),
    ),
  );

  r.register(
    ToolDefinition(
      id: 'phone_dial',
      description:
          'Open the phone dialer with a number filled in. The user presses the call button themselves.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'number': {'type': 'string'},
        },
        ['number'],
      ),
      handler: (a) =>
          _call(n, 'phone-control', 'dial', {'number': '${a['number']}'}),
    ),
  );

  r.register(
    ToolDefinition(
      id: 'whatsapp_prepare',
      description:
          'Prepare a WhatsApp message with the text filled in. With a phone number (international format) it opens that chat; without one the user picks the contact. The user must tap Send - this never sends.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'text': {'type': 'string'},
          'phone': {
            'type': 'string',
            'description':
                'Optional, digits with country code, e.g. 919876543210',
          },
        },
        ['text'],
      ),
      handler: (a) {
        final digits = '${a['phone'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
        if (digits.length >= 8) {
          return _call(n, 'phone-control', 'open_url', {
            'url':
                'https://wa.me/$digits?text=${Uri.encodeQueryComponent('${a['text']}')}',
            'browser': 'com.whatsapp',
          });
        }
        return _call(n, 'phone-control', 'share_text', {
          'text': '${a['text']}',
          'package_name': 'com.whatsapp',
        });
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'calendar_create_event',
      description:
          'Open the calendar app with a new event filled in. The user taps Save. Start is local time in ISO 8601, e.g. 2026-12-24T15:00.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'title': {'type': 'string'},
          'start': {
            'type': 'string',
            'description': 'ISO 8601 local date-time',
          },
          'duration_minutes': {'type': 'integer', 'description': 'Default 60'},
          'location': {'type': 'string'},
          'description': {'type': 'string'},
        },
        ['title', 'start'],
      ),
      handler: (a) {
        final start = DateTime.tryParse('${a['start']}');
        if (start == null)
          return Future.value(
            ToolResult.failure(
              'invalid_time',
              'Start must be ISO 8601, e.g. 2026-12-24T15:00.',
            ),
          );
        final mins = (a['duration_minutes'] is num)
            ? (a['duration_minutes'] as num).toInt().clamp(1, 1440)
            : 60;
        return _call(n, 'phone-control', 'calendar_insert', {
          'title': '${a['title']}',
          'begin_ms': '${start.millisecondsSinceEpoch}',
          'end_ms':
              '${start.add(Duration(minutes: mins)).millisecondsSinceEpoch}',
          if (a['location'] != null) 'location': '${a['location']}',
          if (a['description'] != null) 'description': '${a['description']}',
        });
      },
    ),
  );

  // ---- Accessibility (user must enable the service in system settings) ----
  r.register(
    ToolDefinition(
      id: 'ui_type',
      description:
          'Type text into the focused (or first) text field on screen, e.g. a search box. Does not press enter. Refuses password fields.',
      parameters: _schema(
        {
          'text': {'type': 'string'},
          'append': {
            'type': 'boolean',
            'description': 'Append instead of replacing',
          },
        },
        ['text'],
      ),
      handler: (a) async {
        await _pointerTypes(n, '${a['text']}');
        return _retryUi(
          () => _call(n, 'accessibility-control', 'type_text', {
            'text': '${a['text']}',
            if (a['append'] == true) 'append': 'true',
          }),
        );
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_submit',
      description:
          'Press the keyboard action key (search/send/go) on the current text field. This can send messages or run searches.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: (a) =>
          '${a['purpose']}' == 'search' ? Sensitivity.low : Sensitivity.medium,
      parameters: _schema({
        'purpose': {
          'type': 'string',
          'enum': ['search', 'other'],
          'description':
              'search = running a search box. Anything else (send, post, go) asks the user.',
        },
      }),
      handler: (_) =>
          _retryUi(() => _call(n, 'accessibility-control', 'submit', {})),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_click',
      dataClass: DataClass.screen,
      description:
          'Tap a button or item on screen by its visible text or description. A pointer glides to it first. Buttons that delete, send, pay or confirm always ask the user.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: _clickRisk,
      parameters: _schema(
        {
          'label': {'type': 'string'},
        },
        ['label'],
      ),
      handler: (a) async {
        await _pointAt(n, '${a['label']}');
        final r = await _retryUi(
          () => _call(n, 'accessibility-control', 'click_text', {
            'label': '${a['label']}',
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return _withScreen(n, r);
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_tap_at',
      dataClass: DataClass.screen,
      description:
          'Tap (or long-press) a point on the screen given as fractions of the screen, x from the left and y from the top, both 0 to 1. Use for icons, video progress bars, camera shutters and anything without a text label. "label" says what you are tapping (shown to the user). A pointer glides there first.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: _clickRisk,
      parameters: _schema(
        {
          'x': {'type': 'number', 'description': '0 (left) to 1 (right)'},
          'y': {'type': 'number', 'description': '0 (top) to 1 (bottom)'},
          'label': {
            'type': 'string',
            'description': 'What is being tapped, e.g. "Shutter button"',
          },
          'hold': {'type': 'boolean', 'description': 'Long press'},
        },
        ['x', 'y', 'label'],
      ),
      handler: (a) async {
        final x = _frac(a['x']), y = _frac(a['y']);
        if (x == null || y == null) {
          return const ToolResult.failure(
            'invalid_arguments',
            'x and y must be between 0 and 1.',
          );
        }
        await n.execute('system', 'pointer_move', {
          'fx': '$x',
          'fy': '$y',
          'ms': '600',
          'note': '${a['label']}',
        });
        await Future<void>.delayed(const Duration(milliseconds: 700));
        return _afterGesture(
          n,
          await _call(n, 'accessibility-control', 'tap', {
            'fx': '$x',
            'fy': '$y',
            if (a['hold'] == true) 'hold': 'true',
          }),
          a['hold'] == true ? 800 : 90,
        );
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_swipe',
      dataClass: DataClass.screen,
      description:
          'Swipe or drag from one screen point to another (fractions 0 to 1). Use it to scroll lists, flip pages, or drag a video progress handle. "label" says what you are doing.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: _clickRisk,
      parameters: _schema(
        {
          'x1': {'type': 'number'},
          'y1': {'type': 'number'},
          'x2': {'type': 'number'},
          'y2': {'type': 'number'},
          'seconds': {
            'type': 'number',
            'description': 'Duration, 0.1 to 3 (default 0.5)',
          },
          'label': {'type': 'string'},
        },
        ['x1', 'y1', 'x2', 'y2', 'label'],
      ),
      handler: (a) async {
        final x1 = _frac(a['x1']),
            y1 = _frac(a['y1']),
            x2 = _frac(a['x2']),
            y2 = _frac(a['y2']);
        if (x1 == null || y1 == null || x2 == null || y2 == null) {
          return const ToolResult.failure(
            'invalid_arguments',
            'All coordinates must be between 0 and 1.',
          );
        }
        final ms =
            (((double.tryParse('${a['seconds'] ?? 0.5}') ?? 0.5).clamp(
                      0.1,
                      3.0,
                    )) *
                    1000)
                .round();
        await n.execute('system', 'pointer_move', {
          'fx': '$x1',
          'fy': '$y1',
          'ms': '500',
          'note': '${a['label']}',
        });
        await Future<void>.delayed(const Duration(milliseconds: 600));
        // The pointer travels with the finger.
        await n.execute('system', 'pointer_move', {
          'fx': '$x2',
          'fy': '$y2',
          'ms': '$ms',
          'note': '${a['label']}',
        });
        return _afterGesture(
          n,
          await _call(n, 'accessibility-control', 'swipe', {
            'fx1': '$x1',
            'fy1': '$y1',
            'fx2': '$x2',
            'fy2': '$y2',
            'ms': '$ms',
          }),
          ms,
        );
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_press',
      description: 'Press a system key: back, home, recents or notifications.',
      parameters: _schema(
        {
          'key': {
            'type': 'string',
            'description': 'back | home | recents | notifications',
          },
        },
        ['key'],
      ),
      handler: (a) =>
          _call(n, 'accessibility-control', 'press', {'key': '${a['key']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_scroll',
      dataClass: DataClass.screen,
      description: 'Scroll the current screen up or down.',
      parameters: _schema(
        {
          'direction': {'type': 'string', 'description': 'up | down'},
        },
        ['direction'],
      ),
      handler: (a) async => _withScreen(
        n,
        await _call(n, 'accessibility-control', 'scroll', {
          'direction': '${a['direction']}',
        }),
      ),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_observe',
      description:
          'Look at the current screen as a list of numbered elements: "e3 | label | role | actions | centre x,y (0-1)". Includes icons without text. Take a fresh observation before tapping, and again after every screen change. Prefer this to ui_read. The text is sent to the AI provider.',
      dataClass: DataClass.screen,
      parameters: _schema({}),
      handler: (_) async {
        final r = await _retryUi(() => _call(n, 'accessibility-control', 'observe', {}));
        if (!r.ok) return r;
        final lines = '${r.data['elements'] ?? ''}'.split('\n');
        final why = ProtectedScreen.check('${r.data['package'] ?? ''}', [for (final l in lines) l.split(' | ').length > 1 ? l.split(' | ')[1] : '']);
        return why == null
            ? r
            : ToolResult.failure('protected_screen', '$why Orbive does not read payment screens to the AI. Please do this step yourself, then tell me to continue.');
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_tap_element',
      dataClass: DataClass.screen,
      description:
          'Tap an element by the id from the latest ui_observe (also works for icons and unlabeled buttons). Fails if the screen changed since the observation: then observe again. "label" says what you are tapping; use the element\'s own label. Buttons that delete, send, post, pay or confirm always ask the user.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: _clickRisk,
      parameters: _schema(
        {
          'id': {'type': 'string', 'description': 'Element id such as e7'},
          'epoch': {
            'type': 'string',
            'description': 'The epoch number from the same ui_observe',
          },
          'label': {'type': 'string'},
          'hold': {'type': 'boolean', 'description': 'Long press'},
        },
        ['id', 'epoch', 'label'],
      ),
      handler: (a) async {
        final params = {'id': '${a['id']}', 'epoch': '${a['epoch']}'};
        final b = await n.execute(
          'accessibility-control',
          'element_bounds',
          params,
        );
        if (!b.ok) {
          return ToolResult.failure(
            b.errorCode ?? 'native_error',
            b.message ?? 'failed',
          );
        }
        final own = b.data['label'] ?? '';
        if (_destructive.hasMatch(own) &&
            !_destructive.hasMatch('${a['label']}')) {
          return ToolResult.failure(
            'label_mismatch',
            'That element is "$own". Call again with label "$own" so the user is asked first.',
          );
        }
        final l = int.tryParse(b.data['left'] ?? ''),
            t = int.tryParse(b.data['top'] ?? '');
        final rr = int.tryParse(b.data['right'] ?? ''),
            bt = int.tryParse(b.data['bottom'] ?? '');
        if (l != null && t != null && rr != null && bt != null) {
          await n.execute('system', 'pointer_move', {
            'x': '${(l + rr) ~/ 2}',
            'y': '${(t + bt) ~/ 2}',
            'ms': '600',
            'note': '${a['label']}',
          });
          await Future<void>.delayed(const Duration(milliseconds: 700));
        }
        return _afterGesture(
          n,
          await _call(n, 'accessibility-control', 'tap_element', {
            ...params,
            if (a['hold'] == true) 'hold': 'true',
          }),
          a['hold'] == true ? 800 : 90,
        );
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_seek',
      dataClass: DataClass.screen,
      description:
          'Drag a video or slider handle to a position on its progress bar: fraction 0 = start, 0.5 = middle, 1 = end (e.g. minute 5 of a 10 minute video = 0.5). The player controls must be visible (tap the video once first). A pointer glides along. Check the time afterwards.',
      sensitivity: Sensitivity.low,
      parameters: _schema(
        {
          'fraction': {'type': 'number', 'description': '0 to 1'},
          'label': {'type': 'string', 'description': 'e.g. "Video timeline"'},
        },
        ['fraction'],
      ),
      handler: (a) async {
        final f = _frac(a['fraction']);
        if (f == null) {
          return const ToolResult.failure(
            'invalid_arguments',
            'fraction must be between 0 and 1.',
          );
        }
        final p = await n.execute('accessibility-control', 'seek_plan', {
          'fraction': '$f',
        });
        if (!p.ok) {
          return ToolResult.failure(
            p.errorCode ?? 'native_error',
            p.message ?? 'failed',
          );
        }
        final note = '${a['label'] ?? 'Seek'}';
        await n.execute('system', 'pointer_move', {
          'x': p.data['x1'] ?? '0',
          'y': p.data['y1'] ?? '0',
          'ms': '500',
          'note': note,
        });
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await n.execute('system', 'pointer_move', {
          'x': p.data['x2'] ?? '0',
          'y': p.data['y2'] ?? '0',
          'ms': '700',
          'note': note,
        });
        final sameSpot =
            p.data['x1'] == p.data['x2'] && p.data['y1'] == p.data['y2'];
        return _afterGesture(
          n,
          sameSpot
              ? await _call(n, 'accessibility-control', 'tap', {
                  'x': p.data['x2'] ?? '0',
                  'y': p.data['y2'] ?? '0',
                })
              : await _call(n, 'accessibility-control', 'swipe', {
                  'x1': p.data['x1'] ?? '0',
                  'y1': p.data['y1'] ?? '0',
                  'x2': p.data['x2'] ?? '0',
                  'y2': p.data['y2'] ?? '0',
                  'ms': '700',
                }),
          sameSpot ? 90 : 700,
        );
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'ui_read',
      description:
          'Read the visible text on the current screen (password fields excluded). The text is sent to the AI provider.',
      // The privacy gate (DataClass.screen per provider) is the consent. A dialog here would
      // pull Orbive to the front and make the agent read its own dialog instead of the app.
      sensitivity: Sensitivity.low,
      dataClass: DataClass.screen,
      parameters: _schema({}),
      handler: (_) async =>
          await protectedScreenBlock(n) ??
          await _retryUi(() => _call(n, 'accessibility-control', 'read_screen', {})),
    ),
  );
}
