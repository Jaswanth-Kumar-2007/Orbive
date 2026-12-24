import 'dart:async';

import '../../core/execution/tool.dart';
import '../../core/providers/ai_provider.dart' show DataClass;
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import '../android_bridge/native_gateway.dart';
import '../compat/compat.dart';
import '../reflex/device_profile.dart';
import 'app_map.dart';
import 'playbook_runner.dart';

Map<String, dynamic> _schema(
  Map<String, dynamic> props, [
  List<String> req = const [],
]) => {'type': 'object', 'properties': props, 'required': req};

/// Reads the screen of each known app ONCE (no taps) and remembers where its named buttons are.
class AppMapScanner {
  AppMapScanner(this.n, this.store);
  final NativeGateway n;
  final AppMapStore store;

  /// key -> (found, total, installed)
  Future<Map<String, (int, int, bool)>> scanAll({
    void Function(String status)? progress,
  }) async {
    await store.ensureLoaded();
    final out = <String, (int, int, bool)>{};
    for (final m in store.maps) {
      progress?.call('Scanning ${m.label}…');
      var opened = false;
      for (final p in m.packages) {
        final r = await n.execute('phone-control', 'open_application', {
          'package_name': p,
        });
        if (r.ok) {
          opened = true;
          break;
        }
      }
      if (!opened) {
        out[m.key] = (0, m.anchors.length, false);
        continue;
      }
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      out[m.key] = (await learnCurrent(m), m.anchors.length, true);
    }
    await n.execute('accessibility-control', 'press', {'key': 'home'});
    await store.save();
    return out;
  }

  /// Match the current screen against [m]'s anchors and remember where they are.
  Future<int> learnCurrent(AppMap m) async {
    final o = await n.execute('accessibility-control', 'observe', {});
    if (!o.ok) return 0;
    if ((o.data['screen'] ?? '').isNotEmpty) store.screenSize = o.data['screen']!;
    final obs = ScreenObs.parse(o.data);
    if (!m.packages.contains(obs.package)) return 0;
    var found = 0;
    final seen = <String, dynamic>{};
    for (final a in m.anchors.values) {
      final r = store.resolve(a, obs);
      if (r?.el != null && r!.score >= 0.85) {
        // The cursor visibly goes to each main control as it is recorded. Nothing is tapped.
        await n.execute('system', 'pointer_move', {'fx': '${r.el!.fx}', 'fy': '${r.el!.fy}', 'ms': '420', 'note': a.name});
        await Future<void>.delayed(const Duration(milliseconds: 480));
        store.learn(m, a, r.el!);
        seen[a.name] = [r.el!.fx, r.el!.fy];
        found++;
      }
    }
    // Controls the map does not name yet: the text boxes (search bars) and the bars at the top and bottom
    // of the screen. Positions and short labels only, kept on this phone, so a missing anchor can still be found.
    final main = <Map<String, dynamic>>[];
    for (final e in obs.els) {
      if (e.label.isEmpty || e.label.length > 30) continue;
      final edit = e.flags.contains('edit');
      final bar = e.tappable && (e.fy < 0.14 || e.fy > 0.9);
      if ((edit || bar) && main.length < 24) main.add({'label': e.label, 'fx': e.fx, 'fy': e.fy, if (edit) 'edit': true});
    }
    await DeviceProfile.learn('apps', {m.key: {'anchors': seen, 'main': main}});
    await store.save(screen: store.screenSize);
    return found;
  }
}

void registerAppTools(
  ToolRegistry r,
  NativeGateway n,
  AppMapStore store,
  PlaybookRunner runner,
) {
  unawaited(store.ensureLoaded());

  r.register(
    ToolDefinition(
      id: 'app_compat',
      description:
          'Ask how Orbive can work with an app on this phone: whether it is installed, the best method (official link, saved app map, Accessibility, screenshot), what always needs the user, and limits. Use before automating an unfamiliar app.',
      parameters: _schema({
        'app': {'type': 'string', 'description': 'e.g. Instagram'},
      }),
      handler: (a) async {
        final reg = await AppRegistry.load();
        final e = reg.find('${a['app'] ?? ''}');
        if (e == null) {
          return ToolResult.failure('unknown_app', 'Orbive has no compatibility notes for that app. Try the ui_* tools and say what happens.');
        }
        final have = await CompatReader(n).installed();
        final pkg = e.packages.where(have.containsKey).toList();
        return ToolResult.success({
          'app': e.name,
          'installed': pkg.isNotEmpty,
          if (pkg.isNotEmpty) 'package': pkg.first,
          if (pkg.isEmpty) 'install_page': 'market://details?id=${e.packages.first}',
          if (pkg.isEmpty) 'advice': 'Not installed. Tell the user and offer to open its official install page; never install silently.',
          'methods_in_order': [for (final m in e.methods) AppRegistry.methodText[m] ?? m],
          'always_ask_user_before': e.sensitive,
          if (e.officialApi.isNotEmpty) 'official_api': e.officialApi,
          if (e.notes.isNotEmpty) 'notes': e.notes,
          'if_blocked': 'Say what was blocked, let the user take over, and never claim it worked.',
        });
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'app_actions',
      description:
          'List the ready-made actions for a popular app (YouTube, Chrome, WhatsApp, Camera, Instagram, Spotify, Gmail) with their arguments. Call it when unsure what app_do can do. Without "app" it lists every app.',
      parameters: _schema({
        'app': {'type': 'string', 'description': 'e.g. youtube'},
      }),
      handler: (a) async {
        await store.ensureLoaded();
        final q = '${a['app'] ?? ''}'.trim();
        final maps = q.isEmpty
            ? store.maps.toList()
            : [if (store.find(q) != null) store.find(q)!];
        if (maps.isEmpty) {
          return ToolResult.failure(
            'unknown_app',
            'No ready-made actions for "$q". Use the ui_* tools.',
          );
        }
        return ToolResult.success({
          'apps': [
            for (final m in maps)
              {
                'app': m.key,
                'actions': [
                  for (final x in m.actions.values)
                    '${x.name}${x.args.isEmpty ? '' : '(${x.args.join(', ')})'}: ${x.description}${x.risk == 'high' ? ' [asks the user first]' : ''}',
                ],
              },
          ],
        });
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'app_do',
      description:
          'Run a ready-made, verified action in a popular app WITHOUT looking at the screen: it knows where the buttons are (search, skip ad, shutter, timeline...), moves the pointer and taps. PREFER THIS to ui_* tools whenever app_actions lists a matching action, e.g. app=youtube action=search_and_play query="lofi"; app=youtube action=skip_ad; app=youtube action=seek fraction=0.5; app=spotify action=play query="song name"; app=camera action=selfie; app=whatsapp action=draft_message contact="Name" text="hi". Actions that send or post always ask the user. If it fails, read the error and fall back to ui_observe + ui_tap_element.',
      sensitivity: Sensitivity.medium,
      sensitivityFor: (a) =>
          switch (store.riskOf('${a['app']}', '${a['action']}')) {
            'high' => Sensitivity.high,
            'medium' => Sensitivity.medium,
            _ => Sensitivity.low,
          },
      dataClass: DataClass.screen,
      timeout: const Duration(seconds: 100),
      parameters: _schema(
        {
          'app': {
            'type': 'string',
            'description':
                'App key from app_actions, e.g. youtube, whatsapp, spotify, gmail, maps, calendar, drive, clock, outlook',
          },
          'action': {'type': 'string', 'description': 'Action name from app_actions'},
          'query': {'type': 'string', 'description': 'Search text / song / video'},
          'contact': {'type': 'string', 'description': 'Contact name (WhatsApp)'},
          'text': {'type': 'string', 'description': 'Message text'},
          'index': {
            'type': 'integer',
            'description': 'Which result, 1 = first real result',
          },
          'nth': {
            'type': 'integer',
            'description': 'When several chats/contacts share the name (two "Amma"), which one: 1 = first, 2 = second.',
          },
          'fraction': {
            'type': 'number',
            'description': 'Timeline position 0..1 (0.5 = middle)',
          },
        },
        ['app', 'action'],
      ),
      handler: (a) async {
        await store.ensureLoaded();
        final m = store.find('${a['app']}');
        if (m == null) {
          return ToolResult.failure(
            'unknown_app',
            'No ready-made actions for "${a['app']}". Use app_actions or the ui_* tools.',
          );
        }
        final args = <String, dynamic>{
          for (final k in ['query', 'contact', 'text', 'index', 'fraction', 'nth'])
            if (a[k] != null) k: a[k],
        };
        args.putIfAbsent('index', () => 1);
        final res = await runner.run(m, '${a['action']}', args);
        if (res.ok) {
          return ToolResult.success({
            'done': '${m.label} ${a['action']}',
            'steps': res.log.join('; '),
            ...res.data,
          });
        }
        return ToolResult.failure(
          res.code ?? 'failed',
          '${res.message} (${res.log.join('; ')})',
        );
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'app_scan',
      description:
          'Tour the installed apps that have a map: open each one, move the pointer to its main controls (search bar, tabs, buttons) and remember where they are on this phone. Nothing is tapped or typed. Takes a minute or two.',
      parameters: _schema({}),
      timeout: const Duration(minutes: 6),
      handler: (_) async {
        final res = await AppMapScanner(n, store).scanAll();
        final done = res.entries.where((e) => e.value.$3).toList();
        return ToolResult.success({
          'scanned': [for (final e in done) '${e.key}: ${e.value.$1}/${e.value.$2} controls'],
          'not_installed': [for (final e in res.entries.where((e) => !e.value.$3)) e.key],
        });
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'app_map_find',
      description:
          'Look up, from the stored app map (no screen read), which named button in which app matches a description, e.g. "skip the ad" or "open watch history".',
      parameters: _schema(
        {
          'query': {'type': 'string'},
        },
        ['query'],
      ),
      handler: (a) async {
        await store.ensureLoaded();
        final hits = store.search('${a['query']}');
        return ToolResult.success({
          'matches': [
            for (final h in hits.where((x) => x.$3 > 0.15))
              '${h.$1}.${h.$2} (${(h.$3 * 100).round()}%)',
          ],
        });
      },
    ),
  );

  r.register(
    ToolDefinition(
      id: 'app_map_learn',
      description:
          'Remember where the known buttons of the app currently on screen are (positions only, no screen text is stored). Run it after opening an app that behaves differently.',
      parameters: _schema({}),
      handler: (_) async {
        await store.ensureLoaded();
        final rs = await n.execute('accessibility-control', 'read_screen', {});
        final pkg = rs.data['package'] ?? '';
        AppMap? m;
        for (final x in store.maps) {
          if (x.packages.contains(pkg)) m = x;
        }
        if (m == null) {
          return const ToolResult.failure(
            'unknown_app',
            'The app on screen has no stored map.',
          );
        }
        final c = await AppMapScanner(n, store).learnCurrent(m);
        return ToolResult.success({'app': m.key, 'learned': c});
      },
    ),
  );
}
