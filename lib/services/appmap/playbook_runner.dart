import 'dart:async';

import '../android_bridge/native_gateway.dart';
import 'app_map.dart';

class PlaybookResult {
  PlaybookResult.ok(this.log, [this.data = const {}]) : code = null, message = null;
  PlaybookResult.fail(this.code, this.message, this.log, [this.data = const {}]);
  final String? code, message;
  final List<String> log;
  final Map<String, dynamic> data;
  bool get ok => code == null;
}

/// The safety layer between a scripted action and the phone. It runs independently of any AI:
/// even if the AI that asked for the action crashes or misbehaves, a step is only executed if
///  - the app on screen is the app the action is for (or a system dialog),
///  - the thing about to be tapped is not an install/buy/send/delete style control, unless the
///    step is explicitly marked and the user already confirmed the whole action,
///  - the action stays inside a step budget and a time budget.
/// On any violation it stops, presses Back at most twice to leave the wrong screen, and reports.
class Verifier {
  Verifier(this.allowedPackages, {required this.deadline});
  final Set<String> allowedPackages;
  final DateTime deadline;
  int steps = 0;
  static const maxSteps = 60;

  static const _system = {
    'com.android.systemui',
    'com.google.android.permissioncontroller',
    'com.android.permissioncontroller',
    'com.android.intentresolver',
    'com.google.android.inputmethod.latin',
  };

  static final _blocked = RegExp(
    r'\b(install|download|update|buy|purchase|pay|subscribe|upgrade|get premium|try free|sign in|log in|login|sign up|delete|remove|erase|send|post|publish|share|confirm|transfer|order|checkout|unfollow|block|report)\b',
    caseSensitive: false,
  );

  String? checkBudget() {
    if (++steps > maxSteps) return 'Too many steps.';
    if (DateTime.now().isAfter(deadline)) return 'Took too long.';
    return null;
  }

  bool packageOk(String pkg) =>
      pkg.isEmpty || allowedPackages.contains(pkg) || _system.contains(pkg);

  /// Null if tapping a control with [label] is allowed.
  String? checkTap(String label, {required bool allowRisky}) {
    if (!allowRisky && _blocked.hasMatch(label)) {
      return 'Refused to tap "$label": it looks like an install, purchase, send or delete control.';
    }
    return null;
  }
}

class PlaybookRunner {
  PlaybookRunner(this.n, this.store);
  final NativeGateway n;
  final AppMapStore store;

  static Future<void> _pause(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<PlaybookResult> run(
    AppMap app,
    String actionName,
    Map<String, dynamic> args,
  ) async {
    await store.ensureLoaded();
    final action = app.actions[actionName];
    final log = <String>[];
    if (action == null) {
      return PlaybookResult.fail(
        'unknown_action',
        '${app.label} has no action "$actionName". Available: ${app.actions.keys.join(', ')}.',
        log,
      );
    }
    for (final a in action.args) {
      final v = args[a];
      if (v == null || '$v'.trim().isEmpty) {
        return PlaybookResult.fail(
          'invalid_arguments',
          'Action "$actionName" needs "$a".',
          log,
        );
      }
    }
    final v = Verifier(
      {...app.packages},
      deadline: DateTime.now().add(const Duration(seconds: 90)),
    );
    final data = <String, dynamic>{};
    var screenSeen = '';
    try {
      for (final step in action.steps) {
        final over = v.checkBudget();
        if (over != null) return _stop(app, v, 'budget', over, log, data);
        final op = '${step['op']}';
        final err = await _exec(app, op, step, args, v, log, data);
        if (err != null) {
          final optional = step['optional'] == true;
          if (optional) {
            log.add('$op skipped: ${err.$2}');
            continue;
          }
          return _stop(app, v, err.$1, err.$2, log, data);
        }
        // After every step: still in the right app?
        final pkg = await _foreground();
        if (pkg != null && pkg != screenSeen) screenSeen = pkg;
        if (pkg != null && !v.packageOk(pkg)) {
          return _stop(
            app,
            v,
            'verifier_blocked',
            'Left ${app.label} unexpectedly (now in $pkg).',
            log,
            data,
          );
        }
      }
    } catch (e) {
      return _stop(app, v, 'runner_error', 'Stopped safely: $e', log, data);
    }
    await store.save();
    return PlaybookResult.ok(log, data);
  }

  Future<PlaybookResult> _stop(
    AppMap app,
    Verifier v,
    String code,
    String msg,
    List<String> log,
    Map<String, dynamic> data,
  ) async {
    log.add('stopped: $msg');
    // Get out of a wrong screen without doing anything else.
    if (code == 'verifier_blocked' || code == 'blocked_control') {
      for (var i = 0; i < 2; i++) {
        final pkg = await _foreground();
        if (pkg == null || v.packageOk(pkg)) break;
        await n.execute('accessibility-control', 'press', {'key': 'back'});
        await _pause(600);
      }
    }
    await store.save();
    return PlaybookResult.fail(code, msg, log, data);
  }

  Future<String?> _foreground() async {
    final s = await n.execute('accessibility-control', 'read_screen', {});
    return s.ok ? s.data['package'] : null;
  }

  Future<ScreenObs?> _observe() async {
    final o = await n.execute('accessibility-control', 'observe', {});
    if (!o.ok) return null;
    if (store.screenSize.isEmpty && (o.data['screen'] ?? '').isNotEmpty) {
      store.screenSize = o.data['screen']!;
    }
    return ScreenObs.parse(o.data);
  }

  /// Returns null on success, or (code, message).
  Future<(String, String)?> _exec(
    AppMap app,
    String op,
    Map<String, dynamic> step,
    Map<String, dynamic> args,
    Verifier v,
    List<String> log,
    Map<String, dynamic> data,
  ) async {
    switch (op) {
      case 'open':
        {
          var opened = false;
          for (final p in app.packages) {
            final r = await n.execute('phone-control', 'open_application', {
              'package_name': p,
            });
            if (r.ok) {
              opened = true;
              v.allowedPackages.add(p);
              break;
            }
          }
          if (!opened) {
            return ('not_installed', '${app.label} is not installed.');
          }
          for (var i = 0; i < 12; i++) {
            await _pause(700);
            final pkg = await _foreground();
            if (pkg != null && app.packages.contains(pkg)) {
              log.add('opened ${app.label}');
              await _pause(500);
              return null;
            }
          }
          return ('open_failed', '${app.label} did not come to the front.');
        }
      case 'open_dialer':
        {
          // The system dialer, on its keypad page, with nothing typed.
          final r = await n.execute('phone-control', 'open_dialer', {});
          if (!r.ok) return (r.errorCode ?? 'open_failed', r.message ?? 'Could not open the dialer.');
          for (var i = 0; i < 12; i++) {
            await _pause(600);
            final pkg = await _foreground();
            if (pkg != null && app.packages.contains(pkg)) {
              v.allowedPackages.add(pkg);
              await _pause(700);
              return null;
            }
          }
          return ('open_failed', '${app.label} did not come to the front.');
        }
      case 'wait':
        await _pause(((step['ms'] as num?) ?? 800).toInt());
        return null;
      case 'back':
      case 'home':
        await n.execute('accessibility-control', 'press', {'key': op});
        await _pause(600);
        log.add(op);
        return null;
      case 'scroll':
        {
          final r = await n.execute('accessibility-control', 'scroll', {
            'direction': '${step['dir'] ?? 'down'}',
          });
          await _pause(700);
          return r.ok ? null : ('scroll_failed', r.message ?? 'Could not scroll.');
        }
      case 'expect':
        {
          final obs = await _observe();
          if (obs == null) return ('no_screen', 'Could not read the screen.');
          final a = app.anchors['${step['anchor']}'];
          if (a != null && store.resolve(a, obs) == null) {
            return ('expectation_failed', 'Expected "${a.name}" on screen.');
          }
          return null;
        }
      case 'click':
      case 'click_if':
        {
          final a = app.anchors['${step['anchor']}'];
          if (a == null) return ('bad_playbook', 'Unknown anchor ${step['anchor']}.');
          final timeout = op == 'click_if'
              ? ((step['timeout'] as num?) ?? 6000).toInt()
              : ((step['timeout'] as num?) ?? 4000).toInt();
          final end = DateTime.now().add(Duration(milliseconds: timeout));
          AnchorMatch? m;
          ScreenObs? obs;
          while (true) {
            obs = await _observe();
            if (obs != null) {
              if (!v.packageOk(obs.package)) {
                return ('verifier_blocked', 'Not in ${app.label} (in ${obs.package}).');
              }
              m = store.resolve(a, obs);
              if (m != null) break;
            }
            if (DateTime.now().isAfter(end)) break;
            await _pause(700);
          }
          if (m == null || obs == null) {
            if (op == 'click_if') return null; // not there: fine (e.g. no ad to skip)
            return ('anchor_not_found', 'Could not find "${a.name}" in ${app.label}.');
          }
          final label = m.el?.label ?? a.name;
          final bad = v.checkTap(label, allowRisky: step['allow'] == true);
          if (bad != null) return ('blocked_control', bad);
          final e = m.el;
          if (e != null) {
            await _glide(e.fx, e.fy, label);
            final r = await n.execute('accessibility-control', 'tap_element', {
              'id': e.id,
              'epoch': obs.epoch,
            });
            if (!r.ok) return (r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
            if (m.score >= 0.85) store.learn(app, a, e);
            log.add('tapped ${a.name} (${m.how}: "$label")');
          } else {
            await _glide(m.fx!, m.fy!, a.name);
            final r = await n.execute('accessibility-control', 'tap', {
              'fx': '${m.fx}',
              'fy': '${m.fy}',
            });
            if (!r.ok) return (r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
            log.add('tapped ${a.name} (by remembered position)');
          }
          await _pause(((step['wait'] as num?) ?? 900).toInt());
          return null;
        }
      case 'reach':
        {
          // Get to a screen where [anchor] is really visible (by its label), pressing Back up to
          // N times. Prevents tapping a remembered position on the wrong screen.
          final a = app.anchors['${step['anchor']}'];
          if (a == null) return ('bad_playbook', 'Unknown anchor ${step['anchor']}.');
          final tries = ((step['max_back'] as num?) ?? 4).toInt();
          for (var i = 0; i <= tries; i++) {
            final obs = await _observe();
            if (obs != null) {
              if (!v.packageOk(obs.package)) {
                return ('verifier_blocked', 'Not in ${app.label} (in ${obs.package}).');
              }
              final m = store.resolve(a, obs);
              if (m != null && m.el != null) return null;
            }
            if (i == tries) break;
            await n.execute('accessibility-control', 'press', {'key': 'back'});
            await _pause(900);
          }
          return ('anchor_not_found', 'Could not get to a screen showing "${a.name}".');
        }
      case 'ocr_click_if':
        {
          // The button is drawn but not exposed to Accessibility (ad overlays often are): read the screen
          // and tap the text. Never typing; only a short word inside a region of the screen.
          final want = '${step['text'] ?? ''}'.toLowerCase();
          final reg = [for (final x in (step['region'] as List? ?? [0.3, 0.03, 1.0, 0.8])) (x as num).toDouble()];
          final end = DateTime.now().add(Duration(milliseconds: ((step['timeout'] as num?) ?? 8000).toInt()));
          while (DateTime.now().isBefore(end)) {
            final st = await n.execute('accessibility-control', 'ocr_start', {});
            if (!st.ok) return null;
            for (var i = 0; i < 30; i++) {
              await _pause(150);
              final r = await n.execute('accessibility-control', 'ocr_result', {});
              if (!r.ok) return null;
              if (r.data['state'] != 'done') continue;
              for (final line in (r.data['lines'] ?? '').split('\n')) {
                final parts = line.split(' | ');
                if (parts.length < 2) continue;
                final text = parts.sublist(0, parts.length - 1).join(' | ').trim().toLowerCase();
                final pos = parts.last.trim().split(',');
                final fx = double.tryParse(pos.first), fy = double.tryParse(pos.last);
                if (fx == null || fy == null) continue;
                if (fx < reg[0] || fy < reg[1] || fx > reg[2] || fy > reg[3]) continue;
                if (!RegExp('^(?:$want)(?:\\s+ads?)?\\W*\$').hasMatch(text)) continue;
                await _glide(fx, fy, 'Skip');
                final t = await n.execute('accessibility-control', 'tap', {'fx': '$fx', 'fy': '$fy'});
                if (!t.ok) return (t.errorCode ?? 'tap_failed', t.message ?? 'Tap failed.');
                log.add('tapped "$text" (read from the screen)');
                await _pause(900);
                return null;
              }
              break;
            }
            if (step['once'] == true) return null;
            await _pause(900);
          }
          return null;
        }
      case 'click_label':
        {
          final want = '${args[step['arg']] ?? step['text'] ?? ''}'.trim().toLowerCase();
          if (want.isEmpty) return ('invalid_arguments', 'Nothing to look for.');
          final top = ((step['top'] as num?) ?? 0.15).toDouble();
          for (var attempt = 0; attempt < 3; attempt++) {
            final obs = await _observe();
            if (obs == null) return ('no_screen', 'Could not read the screen.');
            if (!v.packageOk(obs.package)) {
              return ('verifier_blocked', 'Not in ${app.label} (in ${obs.package}).');
            }
            ScreenEl? hit;
            // Search results come in sections (Chats, People, Messages): only the Chats section counts, and
            // two chats with the same name are two choices.
            const heads = {'chats', 'contacts', 'people', 'messages', 'groups', 'channels', 'communities', 'photos', 'links', 'documents'};
            final headEls = obs.els.where((e) => heads.contains(e.label.trim().toLowerCase()) && e.fy > top - 0.05).toList()
              ..sort((a, b) => a.fy.compareTo(b.fy));
            var lo = top, hi = 0.93;
            final chatsHead = headEls.where((e) => e.label.trim().toLowerCase() == 'chats');
            if (chatsHead.isNotEmpty) {
              lo = chatsHead.first.fy;
              final next = headEls.where((e) => e.fy > lo + 0.02);
              if (next.isNotEmpty) hi = next.first.fy;
            }
            final found = <ScreenEl>[];
            for (final e in obs.els) {
              if (e.fy < lo || e.fy > hi) continue;
              final t = e.label.toLowerCase();
              if (t.isEmpty || !t.contains(want)) continue;
              if (e.role.contains('EditText')) continue; // not the search box that holds the text
              if (heads.contains(t.trim())) continue;
              final dup = found.indexWhere((x) => (x.fy - e.fy).abs() < 0.04);
              if (dup >= 0) {
                if (e.tappable && !found[dup].tappable) found[dup] = e;
              } else {
                found.add(e);
              }
            }
            found.sort((a, b) => a.fy.compareTo(b.fy));
            final nth = int.tryParse('${args['nth'] ?? ''}');
            if (found.length > 1 && nth == null && step['ask_ambiguous'] == true) {
              return ('ambiguous', 'I found ${found.length} chats called "${args[step['arg']] ?? want}". Say "first" or "second" (or "second ${args[step['arg']] ?? want}") to choose.');
            }
            if (nth != null) {
              if (nth < 1 || nth > found.length) return ('anchor_not_found', 'There are only ${found.length} matches for "$want".');
              hit = found[nth - 1];
            } else if (found.isNotEmpty) {
              hit = found.first;
            }
            if (hit != null) {
              await _glide(hit.fx, hit.fy, hit.label);
              final r = await n.execute('accessibility-control', 'tap_element', {
                'id': hit.id,
                'epoch': obs.epoch,
              });
              if (!r.ok) return (r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
              log.add('opened "${hit.label}"');
              await _pause(((step['wait'] as num?) ?? 1500).toInt());
              return null;
            }
            await _pause(900);
          }
          return ('anchor_not_found', 'Could not find "$want" on screen.');
        }
      case 'type':
        {
          final text = '${args[step['arg']] ?? step['text'] ?? ''}';
          if (text.isEmpty) return ('invalid_arguments', 'Nothing to type.');
          await _pointerTypes(text);
          final r = await n.execute('accessibility-control', 'type_text', {
            'text': text,
          });
          if (!r.ok) return (r.errorCode ?? 'type_failed', r.message ?? 'Could not type.');
          log.add('typed "${text.length > 30 ? '${text.substring(0, 30)}…' : text}"');
          await _pause(500);
          return null;
        }
      case 'submit':
        {
          final r = await n.execute('accessibility-control', 'submit', {});
          if (!r.ok) return (r.errorCode ?? 'submit_failed', r.message ?? 'Could not submit.');
          log.add('submitted');
          await _pause(((step['wait'] as num?) ?? 1800).toInt());
          return null;
        }
      case 'pick':
        return _pick(app, step, args, v, log, data);
      case 'seek':
        {
          final f = double.tryParse('${args[step['arg']] ?? step['fraction'] ?? ''}');
          if (f == null || f < 0 || f > 1) {
            return ('invalid_arguments', 'fraction must be between 0 and 1.');
          }
          final p = await n.execute('accessibility-control', 'seek_plan', {
            'fraction': '$f',
          });
          if (!p.ok) return (p.errorCode ?? 'no_seekbar', p.message ?? 'No progress bar found.');
          await _glideXY(p.data['x1'], p.data['y1'], 'Seek');
          await _glideXY(p.data['x2'], p.data['y2'], 'Seek', ms: 700);
          final same = p.data['x1'] == p.data['x2'];
          final r = same
              ? await n.execute('accessibility-control', 'tap', {
                  'x': p.data['x2'] ?? '0',
                  'y': p.data['y2'] ?? '0',
                })
              : await n.execute('accessibility-control', 'swipe', {
                  'x1': p.data['x1'] ?? '0',
                  'y1': p.data['y1'] ?? '0',
                  'x2': p.data['x2'] ?? '0',
                  'y2': p.data['y2'] ?? '0',
                  'ms': '700',
                });
          if (!r.ok) return (r.errorCode ?? 'seek_failed', r.message ?? 'Seek failed.');
          await _pause(1200);
          log.add('moved the timeline to ${(f * 100).round()}%');
          return null;
        }
      case 'read':
        {
          final s = await n.execute('accessibility-control', 'read_screen', {});
          if (!s.ok) return ('no_screen', s.message ?? 'Could not read the screen.');
          final t = s.data['text'] ?? '';
          data['screen'] = t.length > 1500 ? t.substring(0, 1500) : t;
          return null;
        }
      default:
        return ('bad_playbook', 'Unknown step "$op".');
    }
  }

  /// Pick the Nth real result: skips cards marked Sponsored / Ad.
  Future<(String, String)?> _pick(
    AppMap app,
    Map<String, dynamic> step,
    Map<String, dynamic> args,
    Verifier v,
    List<String> log,
    Map<String, dynamic> data,
  ) async {
    final want = (int.tryParse('${args[step['index_arg']] ?? step['index'] ?? 1}') ?? 1)
        .clamp(1, 10);
    final markers = [
      for (final m in (step['skip'] as List? ?? ['Sponsored', 'Ad', 'Install']))
        '$m'.toLowerCase(),
    ];
    final minLen = ((step['min_len'] as num?) ?? 14).toInt();
    final top = ((step['top'] as num?) ?? 0.18).toDouble();
    for (var attempt = 0; attempt < 4; attempt++) {
      final obs = await _observe();
      if (obs == null) return ('no_screen', 'Could not read the screen.');
      if (!v.packageOk(obs.package)) {
        return ('verifier_blocked', 'Not in ${app.label} (in ${obs.package}).');
      }
      // Ad cards: any element whose label is a marker marks the vertical band around it.
      final adY = <double>[
        for (final e in obs.els)
          if (markers.any(
            (m) =>
                e.label.toLowerCase() == m ||
                e.label.toLowerCase().startsWith('$m ·') ||
                e.label.toLowerCase().startsWith('$m -') ||
                e.label.toLowerCase().contains('sponsored'),
          ))
            e.fy,
      ];
      final cands = <ScreenEl>[];
      for (final e in obs.els) {
        if (e.fy < top || e.fy > 0.92) continue;
        if (e.label.length < minLen) continue;
        if (!e.tappable && !e.role.contains('View')) continue;
        if (adY.any((y) => (e.fy - y).abs() < 0.2 && e.fy <= y + 0.05)) continue;
        if (cands.any((c) => (c.fy - e.fy).abs() < 0.08)) continue; // same card
        cands.add(e);
      }
      if (cands.length >= want) {
        final e = cands[want - 1];
        final bad = v.checkTap(e.label, allowRisky: false);
        // Titles may contain words like "share"; only block plain control labels.
        if (bad != null && e.label.length < 24) return ('blocked_control', bad);
        await _glide(e.fx, e.fy, 'Result $want');
        final r = await n.execute('accessibility-control', 'tap_element', {
          'id': e.id,
          'epoch': obs.epoch,
        });
        if (!r.ok) return (r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
        data['picked'] = e.label.length > 90 ? e.label.substring(0, 90) : e.label;
        log.add('opened result $want: "${data['picked']}"');
        await _pause(((step['wait'] as num?) ?? 1800).toInt());
        return null;
      }
      await n.execute('accessibility-control', 'scroll', {'direction': 'down'});
      await _pause(900);
    }
    return ('no_result', 'No suitable result found to open.');
  }

  Future<void> _glide(double fx, double fy, String note) async {
    final r = await n.execute('system', 'pointer_move', {
      'fx': '$fx',
      'fy': '$fy',
      'ms': '550',
      'note': note,
    });
    if (r.ok) await _pause(650);
  }

  Future<void> _glideXY(String? x, String? y, String note, {int ms = 500}) async {
    await n.execute('system', 'pointer_move', {
      'x': x ?? '0',
      'y': y ?? '0',
      'ms': '$ms',
      'note': note,
    });
    await _pause(ms + 100);
  }

  Future<void> _pointerTypes(String text) async {
    try {
      final p = await n.execute('accessibility-control', 'keyboard_path', {
        'text': text,
      });
      if (!p.ok) return;
      for (final s in (p.data['points'] ?? '').split(';').where((s) => s.isNotEmpty)) {
        final f = s.split(',');
        if (f.length < 3) continue;
        await n.execute('system', 'pointer_move', {
          'x': f[0],
          'y': f[1],
          'ms': '110',
          'note': f[2],
        });
        await _pause(140);
      }
    } catch (_) {}
  }
}
