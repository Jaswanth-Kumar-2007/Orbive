import 'dart:math' as math;

import '../../core/execution/tool.dart';
import '../appmap/app_map.dart' show ScreenEl, ScreenObs;
import '../android_bridge/native_gateway.dart';
import 'device_profile.dart';
import 'foreground.dart';
import 'record_book.dart';

/// The deterministic phone controller ("reflexes"). It acts from the screen structure and fixed
/// gestures only. No AI is involved, so it is fast, free and works offline. The AI is used only
/// to plan or to ask when a reflex cannot decide.
class Reflex {
  Reflex(this.n);
  final NativeGateway n;

  static Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<ScreenObs?> observe() async {
    final o = await n.execute('accessibility-control', 'observe', {});
    if (!o.ok) return null;
    _noteSizes(o.data);
    return ScreenObs.parse(o.data);
  }

  static String _lastSize = '';
  static double _lastIme = -1;

  /// Remember this phone's screen size and how tall its keyboard is (where the keys and the
  /// Search/Enter key are), the first time we see them.
  void _noteSizes(Map<String, String> d) {
    final size = d['screen'] ?? '';
    final ime = double.tryParse(d['ime_top'] ?? '');
    if (size.isNotEmpty && size != _lastSize) {
      _lastSize = size;
      final p = size.split('x');
      DeviceProfile.learn('screen', {'width': int.tryParse(p.first), 'height': int.tryParse(p.last)});
    }
    if (ime != null && (ime - _lastIme).abs() > 0.01) {
      _lastIme = ime;
      DeviceProfile.learn('keyboard', {'top': ime, 'height': double.parse((1 - ime).toStringAsFixed(3)), 'action_key': [0.92, double.parse((ime + (1 - ime) * 0.8).toStringAsFixed(3))]});
    }
  }

  Future<void> _glide(double fx, double fy, String note) async {
    final r = await n.execute('system', 'pointer_move', {'fx': '$fx', 'fy': '$fy', 'ms': '450', 'note': note});
    if (r.ok) await _wait(520);
  }

  /// Shows the arrow right away, with a note on what Orbive is about to do.
  Future<void> _announce(String note, [double fx = 0.5, double fy = 0.4]) => _glide(fx, fy, note);

  Future<ToolResult> _swipe(double x1, double y1, double x2, double y2, int ms, String note) async {
    await _glide(x1, y1, note);
    final r = await n.execute('accessibility-control', 'swipe', {
      'fx1': '$x1', 'fy1': '$y1', 'fx2': '$x2', 'fy2': '$y2', 'ms': '$ms',
    });
    if (!r.ok) return ToolResult.failure(r.errorCode ?? 'swipe_failed', r.message ?? 'Swipe failed.');
    await _wait(ms + 350);
    return const ToolResult.success({});
  }

  Future<ToolResult> _tap(ScreenObs obs, ScreenEl e, {bool hold = false}) async {
    await _glide(e.fx, e.fy, e.label);
    var r = await n.execute('accessibility-control', 'tap_element', {
      'id': e.id, 'epoch': obs.epoch, if (hold) 'hold': 'true',
    });
    if (!r.ok) {
      r = await n.execute('accessibility-control', 'tap', {'fx': '${e.fx}', 'fy': '${e.fy}', if (hold) 'hold': 'true'});
    }
    if (!r.ok) return ToolResult.failure(r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
    await _wait(hold ? 1100 : 700);
    return ToolResult.success({'tapped': e.label});
  }

  /// Screen-acting reflexes must not act on Orbive's own chat. If Orbive is in front, wait a few
  /// seconds for you to switch to the app you mean; null when ready, or a failure.
  Future<ToolResult?> _awayFromSelf() async {
    var waited = false;
    await _announce('Waiting for you to open the app', 0.5, 0.3);
    for (var i = 0; i < 12; i++) {
      final o = await observe();
      if (o == null || o.package != 'com.kjk.orbit') {
        if (waited) await _wait(1300); // let the app you switched to finish drawing
        return null;
      }
      waited = true;
      await _wait(700);
    }
    return const ToolResult.failure('orbive_in_front', 'Orbive is in front. Open the app you want me to control, then say it again.');
  }

  // ---- open an app ------------------------------------------------------------

  ScreenEl? _appIcon(ScreenObs o, String label) {
    final l = label.toLowerCase();
    ScreenEl? contained;
    for (final e in o.els) {
      final t = e.label.toLowerCase().trim();
      if (t.isEmpty) continue;
      if (t == l) return e;
      if (contained == null && (t.startsWith(l) || t.contains(l)) && t.length <= l.length + 30) contained = e;
    }
    return contained;
  }

  /// Waits up to [ms] for [package] to be the app in front. null = cannot tell (Accessibility off).
  Future<bool?> _inFront(String package, int ms) async {
    var waited = 0;
    while (waited <= ms) {
      final o = await observe();
      if (o == null) return null;
      if (o.package == package) return true;
      await _wait(500);
      waited += 500;
    }
    return false;
  }

  /// Opens [package] the way a person would, with the arrow showing every step: Home, find the
  /// app's icon (opening its folder first when it is inside one), tap it. If that does not work,
  /// the app is launched directly. Either way it only reports success once the app is in front.
  Future<ToolResult> openApp(String package, String label) async {
    await _announce('Opening $label', 0.5, 0.45);
    final start = await observe();
    if (start != null) {
      if (start.package == package) return ToolResult.success({'opened': label});
      await n.execute('accessibility-control', 'press', {'key': 'home'});
      await _wait(900);
      // Home again: the launcher returns to its first page.
      await n.execute('accessibility-control', 'press', {'key': 'home'});
      await _wait(900);
      final triedFolders = <String>{};
      for (var step = 0; step < 7; step++) {
        final o = await observe();
        if (o == null) break;
        if (o.package == package) return ToolResult.success({'opened': label});
        final icon = _appIcon(o, label);
        if (icon != null) {
          await _tap(o, icon);
          final up = await _inFront(package, 3500);
          if (up != false) return ToolResult.success({'opened': label});
          continue; // it may have opened a folder: look again
        }
        ScreenEl? folder;
        for (final e in o.els) {
          if (e.label.toLowerCase().contains('folder') && !triedFolders.contains(e.label)) {
            folder = e;
            break;
          }
        }
        if (folder != null) {
          triedFolders.add(folder.label);
          await _tap(o, folder);
          await _wait(700);
          continue;
        }
        // Not on the home screen or in a folder: close any folder and launch it directly.
        await n.execute('accessibility-control', 'press', {'key': 'back'});
        await _wait(500);
        break;
      }
    }
    // Could not walk to it: launch it directly and wait for it properly.
    await _announce('Opening $label', 0.5, 0.45);
    final direct = await n.execute('phone-control', 'open_application', {'package_name': package});
    if (!direct.ok) return ToolResult.failure(direct.errorCode ?? 'open_failed', direct.message ?? 'Could not open $label.');
    final up = await _inFront(package, 6000);
    if (up == false) return ToolResult.failure('app_not_opened', '$label did not come to the front. Try opening it once yourself.');
    return ToolResult.success({'opened': label});
  }

  // ---- recent apps and "last app" --------------------------------------------------

  static final _clearAllRe = RegExp(r'(clear|close|dismiss|remove|end|delete)\s*(all|everything)|clear all|^x$|\u00d7', caseSensitive: false);

  Future<ToolResult> recents(String action, {String? app}) async {
    final prof = await DeviceProfile.load(n);
    await _announce('Recent apps', 0.5, 0.4);
    final p = await n.execute('accessibility-control', 'press', {'key': 'recents'});
    if (!p.ok) return ToolResult.failure(p.errorCode ?? 'press_failed', p.message ?? 'Could not open recent apps.');
    await _wait(1200);
    switch (action) {
      case 'open':
        return const ToolResult.success({'opened': 'recents'});
      case 'clear_all':
        return _clearAll(prof);
      default:
        return _closeFromRecents(prof, app ?? '');
    }
  }

  Future<ToolResult> _clearAll(DeviceProfile prof) async {
    final obs = await observe();
    ScreenEl? btn;
    if (obs != null) {
      for (final e in obs.els) {
        final l = e.label.toLowerCase();
        if (_clearAllRe.hasMatch(l) || prof.clearLabels.any((c) => l.contains(c))) {
          btn = e;
          break;
        }
      }
    }
    if (btn != null) {
      final r = await _tap(obs!, btn);
      if (r.ok) {
        await DeviceProfile.learn('recents', {'clear_all_pos': [btn.fx, btn.fy], 'clear_all_labels': [btn.label.toLowerCase()]});
        await _wait(600);
        await n.execute('accessibility-control', 'press', {'key': 'home'});
        return const ToolResult.success({'cleared': 'all'});
      }
    }
    // No button in the screen tree (empty list, or it is drawn without a label): try the usual spot.
    final (fx, fy) = prof.clearPos;
    final empty = obs?.els.any((e) => RegExp(r'no recent|nothing', caseSensitive: false).hasMatch(e.label)) ?? false;
    if (empty) return const ToolResult.success({'cleared': 'nothing was open'});
    await _glide(fx, fy, 'Clear all');
    final t = await n.execute('accessibility-control', 'tap', {'fx': '$fx', 'fy': '$fy'});
    if (!t.ok) return ToolResult.failure(t.errorCode ?? 'tap_failed', t.message ?? 'Could not tap clear all.');
    await _wait(700);
    await n.execute('accessibility-control', 'press', {'key': 'home'});
    return const ToolResult.success({'cleared': 'all', 'via': 'known position'});
  }

  Future<ToolResult> _closeFromRecents(DeviceProfile prof, String app) async {
    if (app.trim().isEmpty) return const ToolResult.failure('invalid_arguments', 'Which app should I close?');
    // A fling, not a slow drag: the card has to leave with speed or it snaps back.
    Future<void> fling(double fx, double fy, bool second) async {
      final up = prof.dismiss == 'up';
      final top = prof.recents['card_top'] is num ? (prof.recents['card_top'] as num).toDouble() : 0.12;
      final fromY = (fy + (second ? 0.18 : 0.32)).clamp(0.3, 0.88);
      final toY = (top - 0.1).clamp(0.01, 0.2);
      if (up) {
        await _swipe(fx, fromY, fx, toY, second ? 110 : 170, 'Closing $app');
      } else {
        final dir = prof.dismiss == 'left' ? -1.0 : 1.0;
        await _swipe((fx - dir * 0.3).clamp(0.05, 0.95), fy + 0.2, (fx + dir * 0.45).clamp(0.02, 0.98), fy + 0.2, 150, 'Closing $app');
      }
    }

    for (var i = 0; i < 9; i++) {
      final obs = await observe();
      if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Settings > Accessibility first.');
      ScreenEl? card;
      var best = 0.0;
      for (final e in obs.els) {
        final sc = _score(e.label, app);
        if (sc > best) {
          best = sc;
          card = e;
        }
      }
      if (card != null && best >= 1.5) {
        await fling(card.fx, card.fy, false);
        await _wait(500);
        var again = await observe();
        var still = again?.els.any((e) => _score(e.label, app) >= 1.5 && (e.fx - card!.fx).abs() < 0.12) ?? false;
        if (still) {
          await fling(card.fx, card.fy, true);
          await _wait(500);
          again = await observe();
          still = again?.els.any((e) => _score(e.label, app) >= 1.5 && (e.fx - card!.fx).abs() < 0.12) ?? false;
        }
        if (!still) {
          await DeviceProfile.learn('recents', {'dismiss': prof.dismiss});
          return ToolResult.success({'closed': card.label});
        }
        return ToolResult.failure('swipe_failed', 'I swiped ${card.label} away but it stayed. Your phone may close apps differently.');
      }
      // Not in view: slide the carousel to older apps.
      final older = prof.olderSwipe == 'left';
      await _swipe(older ? 0.8 : 0.2, 0.55, older ? 0.2 : 0.8, 0.55, 260, 'Looking for $app');
    }
    return ToolResult.failure('not_found', 'I could not find $app in the recent apps.');
  }

  /// Go back to the app that was in front before this one.
  Future<ToolResult> lastApp() async {
    final cur = (await observe())?.package ?? '';
    final h = await n.execute('accessibility-control', 'recent_apps', {});
    final apps = (h.data['apps'] ?? '').split(',').where((e) => e.isNotEmpty).toList();
    String? target;
    for (final a in apps) {
      if (a != cur && a != 'com.kjk.orbit') {
        target = a;
        break;
      }
    }
    if (target != null) {
      await _announce('Back to the last app', 0.5, 0.45);
      final r = await n.execute('phone-control', 'open_application', {'package_name': target});
      if (r.ok && await _inFront(target, 5000) != false) return ToolResult.success({'opened': target});
    }
    // Nothing remembered yet: Android's own "previous app" shortcut is recents pressed twice.
    await n.execute('accessibility-control', 'press', {'key': 'recents'});
    await _wait(350);
    await n.execute('accessibility-control', 'press', {'key': 'recents'});
    await _wait(900);
    return const ToolResult.success({'opened': 'previous app', 'via': 'recents twice'});
  }

  /// What this phone does, for the AI and for the user ("scan this phone").
  Future<ToolResult> scanPhone() async {
    final prof = await DeviceProfile.load(n, refresh: true);
    await n.execute('accessibility-control', 'press', {'key': 'recents'});
    await _wait(1200);
    final obs = await observe();
    final labels = [for (final e in obs?.els ?? <ScreenEl>[]) if (e.label.isNotEmpty) e.label];
    ScreenEl? clear;
    for (final e in obs?.els ?? <ScreenEl>[]) {
      if (_clearAllRe.hasMatch(e.label)) clear = e;
    }
    if (clear != null) {
      await DeviceProfile.learn('recents', {'clear_all_pos': [clear.fx, clear.fy], 'clear_all_labels': [clear.label.toLowerCase()]});
    }
    await n.execute('accessibility-control', 'press', {'key': 'home'});
    final fresh = await DeviceProfile.load(n, refresh: true);
    return ToolResult.success({...fresh.toJson(), 'recents_labels_seen': labels.take(12).join(' | '), 'was': prof.family});
  }

  // ---- the cursor ------------------------------------------------------------------

  // ---- find by name: Accessibility first, then reading the screen (OCR) ------------

  /// Text on screen read by on-device OCR: (text, fx, fy). Empty when it cannot be read.
  Future<List<(String, double, double)>> ocr() async {
    final s = await n.execute('accessibility-control', 'ocr_start', {});
    if (!s.ok) return const [];
    for (var i = 0; i < 40; i++) {
      await _wait(150);
      final r = await n.execute('accessibility-control', 'ocr_result', {});
      if (!r.ok) return const [];
      if (r.data['state'] == 'done') {
        final out = <(String, double, double)>[];
        for (final line in (r.data['lines'] ?? '').split('\n')) {
          final p = line.split(' | ');
          if (p.length < 2) continue;
          final pos = p.last.trim().split(',');
          final fx = double.tryParse(pos.first), fy = double.tryParse(pos.last);
          if (fx != null && fy != null) out.add((p.sublist(0, p.length - 1).join(' | ').trim(), fx, fy));
        }
        return out;
      }
    }
    return const [];
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 0 = no match. Higher is better.
  static double _score(String label, String query) {
    final l = _norm(label), q = _norm(query);
    if (l.isEmpty || q.isEmpty) return 0;
    if (l == q) return 4;
    if (l.startsWith(q) && l.length <= q.length + 40) return 3;
    if (l.contains(q)) return 2.5 - (l.length / 400).clamp(0, 0.9);
    final qw = q.split(' ').where((w) => w.length > 1).toList();
    if (qw.isEmpty) return 0;
    final lw = l.split(' ').toSet();
    final hit = qw.where((w) => lw.contains(w) || l.contains(w)).length;
    return hit / qw.length >= 0.75 ? 1.5 * hit / qw.length : 0;
  }

  /// Taps the thing called [text] in the app in front (a button, a video, a result...).
  Future<ToolResult> clickText(String text, {bool hold = false}) async {
    final bad = _risky.firstMatch(text);
    if (bad != null) {
      return ToolResult.failure('needs_confirmation', 'That looks like "${bad.group(0)}". Please do that one yourself, I will not tap it blind.');
    }
    final away = await _awayFromSelf();
    if (away != null) return away;
    await _announce('Looking for "$text"', 0.5, 0.4);
    final obs = await observe();
    if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Settings > Accessibility first.');
    ScreenEl? best;
    var top = 0.0;
    for (final e in obs.els) {
      if (_adRe.hasMatch(e.label)) continue;
      final sc = _score(e.label, text) + (e.tappable ? 0.2 : 0);
      if (sc > top) {
        top = sc;
        best = e;
      }
    }
    if (best != null && top >= 1.5) {
      final r = await _tap(obs, best, hold: hold);
      if (r.ok) await RecordBook.instance.remember(obs.package, text, best.label, best.fx, best.fy);
      return r;
    }
    // Not in the accessibility tree (thumbnails, images, custom views): read the screen.
    await _announce('Reading the screen', 0.5, 0.4);
    final lines = await ocr();
    (String, double, double)? hit;
    var hs = 0.0;
    for (final l in lines) {
      if (_adRe.hasMatch(l.$1)) continue;
      final sc = _score(l.$1, text);
      if (sc > hs) {
        hs = sc;
        hit = l;
      }
    }
    if (hit != null && hs >= 1.5) {
      await _glide(hit.$2, hit.$3, hit.$1);
      final r = await n.execute('accessibility-control', 'tap', {'fx': '${hit.$2}', 'fy': '${hit.$3}', if (hold) 'hold': 'true'});
      if (!r.ok) return ToolResult.failure(r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
      await _wait(700);
      await RecordBook.instance.remember(obs.package, text, hit.$1, hit.$2, hit.$3);
      return ToolResult.success({'tapped': hit.$1, 'via': 'ocr'});
    }
    // Last resort: what worked here before for the same words.
    final rec = await RecordBook.instance.recall(obs.package, text);
    if (rec != null && rec.$4 >= 2) {
      await _glide(rec.$2, rec.$3, rec.$1);
      final r = await n.execute('accessibility-control', 'tap', {'fx': '${rec.$2}', 'fy': '${rec.$3}'});
      if (r.ok) {
        await _wait(700);
        return ToolResult.success({'tapped': rec.$1, 'via': 'record'});
      }
    }
    return ToolResult.failure('not_found', 'I could not see "$text" on this screen.');
  }

  /// "search" in whatever app is in front: finds its search control, opens it, optionally types.
  Future<ToolResult> search(String query) async {
    final first = await observe();
    if (first != null && first.package == 'com.kjk.orbit') {
      return const ToolResult.failure('orbive_in_front', 'Orbive is in front.');
    }
    await _announce('Looking for search', 0.5, 0.3);
    final obs = first ?? await observe();
    if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Settings > Accessibility first.');
    final pkg = obs.package;
    ScreenEl? pick;
    var top = 0.0;
    for (final e in obs.els) {
      final l = e.label.toLowerCase();
      if (!RegExp(r'\bsearch\b|\bfind\b').hasMatch(l) || l.contains('results')) continue;
      final sc = 1 + (e.flags.contains('edit') ? 2 : 0) + (e.tappable ? 1 : 0) - (l.length / 100);
      if (sc > top) {
        top = sc;
        pick = e;
      }
    }
    if (pick != null) {
      final t = await _tap(obs, pick);
      if (!t.ok) return t;
      await RecordBook.instance.remember(pkg, 'search', pick.label, pick.fx, pick.fy);
    } else {
      await _announce('Reading the screen', 0.5, 0.4);
      (String, double, double)? hit;
      for (final l in await ocr()) {
        if (RegExp(r'\bsearch\b', caseSensitive: false).hasMatch(l.$1) && l.$1.length < 40) {
          hit = l;
          break;
        }
      }
      if (hit == null) {
        final rec = await RecordBook.instance.recall(pkg, 'search');
        if (rec == null || rec.$4 < 2) return const ToolResult.failure('no_search_box', 'I could not find a search button here.');
        hit = (rec.$1, rec.$2, rec.$3);
      }
      await _glide(hit.$2, hit.$3, hit.$1);
      await n.execute('accessibility-control', 'tap', {'fx': '${hit.$2}', 'fy': '${hit.$3}'});
      await RecordBook.instance.remember(pkg, 'search', hit.$1, hit.$2, hit.$3);
    }
    await _wait(1000);
    if (query.trim().isEmpty) return const ToolResult.success({});
    final typed = await n.execute('accessibility-control', 'type_text', {'text': query});
    if (!typed.ok) return ToolResult.failure(typed.errorCode ?? 'type_failed', typed.message ?? 'Could not type.');
    await _wait(300);
    await n.execute('accessibility-control', 'submit', {});
    await _wait(900);
    return ToolResult.success({'searched': query});
  }

  // ---- the cursor, by voice -----------------------------------------------------

  // Same numbers as Pointer.GRID_COLS / GRID_ROWS on the Android side.
  static const gridCols = 5, gridRows = 10;
  static bool gridOn = false;
  static bool _gliding = false;
  static int _glideId = 0;
  static final List<(double, double)> _trail = [];

  Future<(double, double)> _cursor() async {
    final r = await n.execute('system', 'pointer_pos', {});
    return (double.tryParse(r.data['fx'] ?? '') ?? 0.5, double.tryParse(r.data['fy'] ?? '') ?? 0.58);
  }

  /// "central bottom", "bottom middle", "upper right", "centre" ... in any word order, plus small
  /// corrections: "bottom centre slightly right", "central bottom and a bit to the right", "right edge".
  static (double, double) spotXY(String spot) {
    final w = spot.toLowerCase().split(RegExp(r'[^a-z]+')).where((e) => e.isNotEmpty).toList();
    var x = 0.5, y = 0.5;
    var dx = 0.0, dy = 0.0;
    var small = false;
    const soft = {'slight', 'slightly', 'little', 'bit', 'abit', 'somewhat', 'more'};
    for (final t in w) {
      if (soft.contains(t)) {
        small = true;
        continue;
      }
      final isH = t == 'left' || t == 'right';
      final isV = t == 'top' || t == 'upper' || t == 'up' || t == 'bottom' || t == 'lower' || t == 'down';
      if (!isH && !isV) continue;
      if (small) {
        // after "slightly": a nudge from where the spot already is
        if (t == 'left') dx -= 0.11;
        if (t == 'right') dx += 0.11;
        if (t == 'top' || t == 'upper' || t == 'up') dy -= 0.07;
        if (t == 'bottom' || t == 'lower' || t == 'down') dy += 0.07;
        small = false;
      } else {
        if (t == 'left') x = 0.07;
        if (t == 'right') x = 0.93;
        if (t == 'top' || t == 'upper' || t == 'up') y = 0.12;
        if (t == 'bottom' || t == 'lower' || t == 'down') y = 0.92;
      }
    }
    return ((x + dx).clamp(0.03, 0.97).toDouble(), (y + dy).clamp(0.04, 0.96).toDouble());
  }

  /// move: direction up/down/left/right with amount; goto: a named spot; click, long_press, double_tap act where the cursor is.
  /// grid shows numbered boxes and cell goes to one; next jumps to the neighbouring control; snap goes to the nearest
  /// one; back returns to the previous place; glide keeps moving until "stop"; where says what is under the cursor.
  Future<ToolResult> cursor(String action, {String? direction, String amount = 'normal', int times = 1, String? spot, String? target, double? percent, double? x, double? y}) async {
    var (fx, fy) = await _cursor();
    if (const {'move', 'goto', 'cell', 'next', 'snap', 'glide'}.contains(action)) {
      _trail.add((fx, fy));
      if (_trail.length > 20) _trail.removeAt(0);
    }
    _autoOn = _autoOn && !_gliding; // any new cursor order ends a running glide
    switch (action) {
      case 'grid':
        gridOn = direction != 'off';
        final g = await n.execute('system', 'pointer_grid', {'on': '$gridOn'});
        return g.ok ? const ToolResult.success({}) : ToolResult.failure(g.errorCode ?? 'grid_failed', g.message ?? 'Could not show the grid.');
      case 'cell':
        if (times < 1 || times > gridCols * gridRows) return const ToolResult.failure('bad_cell', 'The boxes are numbered 1 to ${gridCols * gridRows}.');
        await _glide(((times - 1) % gridCols + 0.5) / gridCols, ((times - 1) ~/ gridCols + 0.5) / gridRows, 'Box $times');
        if (gridOn) {
          gridOn = false;
          await n.execute('system', 'pointer_grid', {'on': 'false'});
        }
        return const ToolResult.success({});
      case 'back':
        if (_trail.isEmpty) return const ToolResult.failure('no_history', 'The cursor has not been moved yet.');
        final p = _trail.removeLast();
        await _glide(p.$1, p.$2, 'Back');
        return const ToolResult.success({});
      case 'glide':
        final (gx, gy) = switch (direction) { 'up' => (0.0, -1.0), 'down' => (0.0, 1.0), 'left' => (-1.0, 0.0), _ => (1.0, 0.0) };
        _autoOn = true;
        _gliding = true;
        final mine = ++_glideId;
        () async {
          while (_autoOn && _gliding && mine == _glideId) {
            fx = (fx + gx * 0.018).clamp(0.02, 0.98);
            fy = (fy + gy * 0.012).clamp(0.03, 0.98);
            final r = await n.execute('system', 'pointer_move', {'fx': '$fx', 'fy': '$fy', 'ms': '200', 'note': 'Say "stop"'});
            if (!r.ok || fx <= 0.02 || fx >= 0.98 || fy <= 0.03 || fy >= 0.98) break;
            await _wait(200);
          }
          if (mine == _glideId) {
            _gliding = false;
            _autoOn = false;
          }
        }();
        return const ToolResult.success({});
      case 'next' || 'snap' || 'where':
        final away = await _awayFromSelf();
        if (away != null) return away;
        final obs = await observe();
        if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Settings > Accessibility first.');
        double far(ScreenEl e) => (e.fx - fx) * (e.fx - fx) + (e.fy - fy) * (e.fy - fy) * 4;
        final all = [
          for (final e in obs.els)
            if (e.tappable &&
                e.label.trim().isNotEmpty &&
                (action != 'next' ||
                    switch (direction) {
                      'up' => e.fy < fy - 0.012,
                      'left' => e.fx < fx - 0.03 && (e.fy - fy).abs() < 0.05,
                      'right' => e.fx > fx + 0.03 && (e.fy - fy).abs() < 0.05,
                      _ => e.fy > fy + 0.012,
                    }))
              e,
        ];
        if (all.isEmpty) return const ToolResult.failure('not_found', 'There is no button there.');
        final hit = all.reduce((a, b) => far(b) < far(a) ? b : a);
        if (action == 'where') return ToolResult.success({'near': hit.label, 'across_percent': (fx * 100).round(), 'down_percent': (fy * 100).round()});
        await _glide(hit.fx, hit.fy, hit.label);
        return ToolResult.success({'cursor_on': hit.label});
      case 'move':
        final step = percent != null
            ? (percent / 100).clamp(0.005, 0.95)
            : switch (amount) { 'tiny' => 0.025, 'small' => 0.06, 'big' => 0.28, _ => 0.14 } * times.clamp(1, 8);
        for (final way in (direction ?? '').split(' ')) {
          switch (way) {
            case 'up': fy -= step;
            case 'down': fy += step;
            case 'left': fx -= step;
            case 'right': fx += step;
          }
        }
        fx = fx.clamp(0.03, 0.97);
        fy = fy.clamp(0.04, 0.97);
        await _glide(fx, fy, 'Cursor $direction');
        return const ToolResult.success({});
      case 'goto':
        if (x != null && y != null) {
          await _glide((x / 100).clamp(0.02, 0.98), (y / 100).clamp(0.03, 0.98), 'Cursor');
          return const ToolResult.success({});
        }
        if (target != null && target.trim().isNotEmpty) {
          // "move to Skills": put the cursor on the control with that name (nothing is tapped).
          final away = await _awayFromSelf();
          if (away != null) return away;
          final obs = await observe();
          if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Settings > Accessibility first.');
          ScreenEl? best;
          var top = 0.0;
          for (final e in obs.els) {
            final sc = _score(e.label, target) + (e.tappable ? 0.2 : 0);
            if (sc > top) {
              top = sc;
              best = e;
            }
          }
          if (best == null || top < 1.2) return ToolResult.failure('not_found', 'I do not see "$target" on this screen.');
          await _glide(best.fx, best.fy, best.label);
          return ToolResult.success({'cursor_on': best.label});
        }
        final p = spotXY(spot ?? 'center');
        await _glide(p.$1, p.$2, 'Cursor $spot');
        return const ToolResult.success({});
      default:
        final hold = action == 'long_press';
        await _glide(fx, fy, hold ? 'Long press' : action == 'double_tap' ? 'Double tap' : 'Click');
        Future<ToolResult> once() async {
          final r = await n.execute('accessibility-control', 'tap', {'fx': '$fx', 'fy': '$fy', if (hold) 'hold': 'true'});
          if (!r.ok) return ToolResult.failure(r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
          return const ToolResult.success({});
        }
        final first = await once();
        if (!first.ok) return first;
        if (action == 'double_tap') {
          await _wait(120);
          await once();
        }
        await _wait(hold ? 1100 : 600);
        return const ToolResult.success({});
    }
  }

  // ---- volume ---------------------------------------------------------------

  Future<ToolResult> volume(String action, {int? level, String? stream}) async {
    await _announce(switch (action) {
      'up' => 'Volume up',
      'down' => 'Volume down',
      'max' => 'Volume max',
      'mute' => 'Mute',
      'unmute' => 'Unmute',
      _ => 'Volume',
    }, 0.92, 0.3);
    final r = await n.execute('system', 'volume', {
      'action': action,
      if (level != null) 'level': '$level',
      if (stream != null) 'stream': stream,
    });
    if (!r.ok) return ToolResult.failure(r.errorCode ?? 'volume_failed', r.message ?? 'Could not change the volume.');
    return ToolResult.success({...r.data});
  }

  Future<ToolResult> ringer(String mode) async {
    await _announce(mode == 'vibrate' ? 'Vibrate mode' : mode == 'silent' ? 'Silent mode' : 'Ring mode', 0.92, 0.3);
    final r = await n.execute('system', 'ringer', {'mode': mode});
    if (!r.ok) return ToolResult.failure(r.errorCode ?? 'ringer_failed', r.message ?? 'Could not change the ringer mode.');
    return ToolResult.success({...r.data});
  }

  // ---- calls ----------------------------------------------------------------

  static final _answerRe = RegExp(r'\b(answer|accept|pick up|slide up)\b', caseSensitive: false);
  static final _declineRe = RegExp(r'\b(decline|reject|hang up|end call|dismiss)\b', caseSensitive: false);
  static bool _callUi(String p) => RegExp(r'incallui|dialer|telecom|\.phone|contacts').hasMatch(p);

  Future<ToolResult> call(String action) async {
    final answer = action == 'answer';
    await _announce(answer ? 'Answering the call' : 'Declining the call', 0.5, 0.78);
    final st = await n.execute('system', 'call_state', {});
    final ringing = st.data['ringing'] == 'true';
    final obs = await observe();
    if (!ringing && !(obs != null && _callUi(obs.package))) {
      return const ToolResult.failure('no_call', 'There is no incoming call right now.');
    }
    // 1. A real button on the call screen, when it exposes one.
    if (obs != null) {
      final re = answer ? _answerRe : _declineRe;
      final hit = obs.els.where((e) => e.tappable && re.hasMatch(e.label)).toList();
      if (hit.isNotEmpty) {
        final t = await _tap(obs, hit.first);
        if (t.ok) return ToolResult.success({'how': 'tapped "${hit.first.label}"'});
      }
    }
    // 2. The slide gesture: up on the green button to answer, down on the red one to decline.
    final s = answer
        ? await _swipe(0.5, 0.84, 0.5, 0.40, 380, 'Answer')
        : await _swipe(0.5, 0.84, 0.5, 0.97, 300, 'Decline');
    await _wait(500);
    final after = await n.execute('system', 'call_state', {});
    if (s.ok && after.data['ringing'] != 'true') {
      return ToolResult.success({'how': answer ? 'slid up to answer' : 'slid down to decline'});
    }
    // 3. The phone system itself.
    final t = await n.execute('system', answer ? 'call_answer' : 'call_decline', {});
    if (t.ok) return ToolResult.success({'how': 'by the phone system'});
    return ToolResult.failure(t.errorCode ?? 'call_failed', t.message ?? 'Could not ${answer ? 'answer' : 'decline'} the call.');
  }

  // ---- pop-over (heads-up) notification --------------------------------------

  Future<ScreenObs?> _overlays() async {
    final o = await n.execute('accessibility-control', 'overlay_scan', {});
    if (!o.ok) return null;
    return ScreenObs.parse(o.data);
  }

  static final _closeRe = RegExp(r'(^|\W)(close|dismiss|cancel|not now|no thanks|got it|x|×|✕|✖|close button|btn close|iv close|ic close)(\W|$)', caseSensitive: false);

  /// Pop-over notifications and floating windows vanish after a few seconds, and the pointer glide is slow,
  /// so look first and swipe at once, without the glide.
  Future<ToolResult> popup(String action) async {
    if (action == 'close') return closeOverlay();
    final ov = await _overlays();
    final shade = ov?.els.where((e) => e.role.endsWith('@com.android.systemui') && e.fy < 0.32 && e.fy > 0.03).toList() ?? [];
    if (shade.isEmpty) {
      return const ToolResult.failure('no_popup', 'No pop-over notification is showing right now.');
    }
    final fy = (shade.map((e) => e.fy).reduce((a, b) => a + b) / shade.length).clamp(0.06, 0.3).toDouble();
    if (action == 'open') {
      final r = await n.execute('accessibility-control', 'tap', {'fx': '0.5', 'fy': '$fy'});
      return r.ok ? const ToolResult.success({'how': 'tapped it'}) : ToolResult.failure(r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
    }
    final r = await n.execute('accessibility-control', 'swipe', {'fx1': '0.2', 'fy1': '$fy', 'fx2': '0.98', 'fy2': '$fy', 'ms': '220'});
    if (!r.ok) return ToolResult.failure(r.errorCode ?? 'swipe_failed', r.message ?? 'Swipe failed.');
    await _wait(500);
    return const ToolResult.success({'how': 'swiped it right'});
  }

  /// Close a floating card (caller-ID popup, chat bubble, banner) or an ad sheet by its close button.
  Future<ToolResult> closeOverlay() async {
    Future<ToolResult> hit(ScreenEl e, String how) async {
      final r = await n.execute('accessibility-control', 'tap', {'fx': '${e.fx}', 'fy': '${e.fy}'});
      await _wait(600);
      return r.ok ? ToolResult.success({'how': how}) : ToolResult.failure(r.errorCode ?? 'tap_failed', r.message ?? 'Tap failed.');
    }
    final ov = await _overlays();
    if (ov != null) {
      final cand = ov.els.where((e) => !e.role.endsWith('@com.android.systemui') && e.tappable).toList();
      for (final e in cand) {
        if (_closeRe.hasMatch(e.label)) return hit(e, 'pressed its close button');
      }
      // A floating card whose X has no name: the small image button nearest the top-right corner of the card.
      final icons = cand.where((e) => e.role.startsWith('Image') && e.label.length <= 12 && e.fx > 0.8).toList()
        ..sort((a, b) => a.fy.compareTo(b.fy));
      if (icons.isNotEmpty) return hit(icons.first, 'pressed the X on the floating card');
    }
    final obs = await observe();
    if (obs != null) {
      for (final e in obs.els) {
        if (e.tappable && e.label.length <= 24 && _closeRe.hasMatch(e.label) && e.fy > 0.05 && e.fy < 0.95) return hit(e, 'pressed close');
      }
      // Ad sheet whose X is unnamed: the top-right image button of the sheet.
      if (obs.els.any((e) => _adRe.hasMatch(e.label) || e.label.toLowerCase().contains('visit advertiser'))) {
        final x = obs.els.where((e) => e.tappable && e.role.startsWith('Image') && e.label.isEmpty && e.fx > 0.85 && e.fy > 0.2 && e.fy < 0.8).toList()
          ..sort((a, b) => a.fy.compareTo(b.fy));
        if (x.isNotEmpty) return hit(x.first, 'pressed the X on the ad');
        final b = await n.execute('accessibility-control', 'press', {'key': 'back'});
        await _wait(600);
        if (b.ok) return const ToolResult.success({'how': 'pressed Back on the ad'});
      }
    }
    return const ToolResult.failure('nothing_to_close', 'I do not see a popup with a close button.');
  }

  // ---- navigation drawer (the side menu most apps have) ---------------------

  static final _navOpenRe = RegExp(r'(open|show)?\s*(the\s+)?(navigation|nav)\s*(drawer|menu|bar)?|^menu$|hamburger|^open drawer|main menu', caseSensitive: false);
  static final _navCloseRe = RegExp(r'close\s*(the\s+)?(navigation|nav|drawer|menu)', caseSensitive: false);

  Future<ToolResult> nav(String action) async {
    final away = await _awayFromSelf();
    if (away != null) return away;
    final obs = await observe();
    if (obs == null) return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Accessibility first.');
    if (action == 'close') {
      final c = obs.els.where((e) => e.tappable && _navCloseRe.hasMatch(e.label)).toList();
      if (c.isNotEmpty) {
        final t = await _tap(obs, c.first);
        return t.ok ? const ToolResult.success({'how': 'pressed close navigation'}) : t;
      }
      final r = await _swipe(0.72, 0.5, 0.08, 0.5, 260, 'Close the side menu');
      return r.ok ? const ToolResult.success({'how': 'swiped the side menu closed'}) : r;
    }
    final c = obs.els.where((e) => e.tappable && e.label.length <= 40 && e.fy < 0.2 && _navOpenRe.hasMatch(e.label) && !_navCloseRe.hasMatch(e.label)).toList()
      ..sort((a, b) => a.fx.compareTo(b.fx));
    if (c.isNotEmpty) {
      final t = await _tap(obs, c.first);
      return t.ok ? ToolResult.success({'how': 'opened ${c.first.label}'}) : t;
    }
    // No menu button with a name: pull the drawer out from the left, just inside the Back-gesture strip.
    final r = await _swipe(0.08, 0.5, 0.78, 0.5, 280, 'Open the side menu');
    return r.ok ? const ToolResult.success({'how': 'pulled the side menu out from the left'}) : r;
  }

  // ---- scrolling ------------------------------------------------------------

  static bool _autoOn = false;
  bool get autoScrolling => _autoOn;
  static void cancelAuto() => _autoOn = false;
  static bool get isAutoScrolling => _autoOn;

  /// Where a scroll starts: 'middle' (screen centre), 'cursor' (where the pointer is), or the default band.
  Future<(double, double)?> _scrollOrigin(String? at) async {
    switch (at) {
      case 'cursor':
        final c = await _cursor();
        return (c.$1.clamp(0.1, 0.9).toDouble(), c.$2.clamp(0.2, 0.8).toDouble());
      case 'middle':
        return (0.5, 0.5);
      default:
        return null;
    }
  }

  /// style 'short': a quick full-height flick, which is what Shorts / Reels / TikTok-style pagers need.
  Future<ToolResult> _scrollOnce(String direction, String amount, String? at, String style) async {
    final d = switch (amount) { 'small' => 0.14, 'one' => 0.24, 'big' => 0.55, _ => 0.4 };
    final o = await _scrollOrigin(at);
    final ox = o?.$1 ?? 0.5;
    if (style == 'short') {
      return direction == 'up'
          ? _swipe(ox, 0.30, ox, 0.78, 160, 'Previous short')
          : _swipe(ox, 0.78, ox, 0.30, 160, 'Next short');
    }
    final oy = o?.$2 ?? (direction == 'up' ? 0.40 : 0.66);
    final half = d / 2;
    return switch (direction) {
      'down' => o == null ? _swipe(0.5, 0.66, 0.5, 0.66 - d, 420, 'Scroll down') : _swipe(ox, oy + half, ox, oy - half, 420, 'Scroll down'),
      'up' => o == null ? _swipe(0.5, 0.40, 0.5, 0.40 + d, 420, 'Scroll up') : _swipe(ox, oy - half, ox, oy + half, 420, 'Scroll up'),
      'right' => _swipe(0.78, oy.clamp(0.3, 0.7).toDouble(), 0.78 - d - 0.2, oy.clamp(0.3, 0.7).toDouble(), 380, 'Scroll right'),
      'left' => _swipe(0.22, oy.clamp(0.3, 0.7).toDouble(), 0.22 + d + 0.2, oy.clamp(0.3, 0.7).toDouble(), 380, 'Scroll left'),
      _ => Future.value(const ToolResult.failure('invalid_direction', 'Direction must be up, down, left or right.')),
    };
  }

  Future<ToolResult> scroll(String direction, {String amount = 'page', int times = 1, String? at, String style = 'normal'}) async {
    final away = await _awayFromSelf();
    if (away != null) return away;
    final t = times.clamp(1, 12);
    for (var i = 0; i < t; i++) {
      final r = await _scrollOnce(direction, amount, at, style);
      if (!r.ok) return r;
    }
    return ToolResult.success({'scrolled': direction, 'times': t});
  }

  void stopAutoScroll() => _autoOn = false;

  static final _adLabel = RegExp(
    r'^(sponsored|ad|ads|advertisement)$|sponsored|\b(learn more|install now|install|shop now|book now|get offer|visit site|visit advertiser|sign up|apply now|download|why this ad)\b',
    caseSensitive: false,
  );

  /// (red, yellow): how much of the thin progress line at the bottom of a Short is filled, or null.
  Future<(double, double)?> _shortProgress() async {
    final st = await n.execute('accessibility-control', 'progress_start', {});
    if (!st.ok) return null;
    for (var i = 0; i < 14; i++) {
      await _wait(90);
      final r = await n.execute('accessibility-control', 'progress_result', {});
      if (!r.ok) return null;
      if (r.data['state'] == 'done') {
        return (double.tryParse(r.data['red'] ?? '') ?? 0, double.tryParse(r.data['yellow'] ?? '') ?? 0);
      }
    }
    return null;
  }

  /// seconds > 0: scroll on a timer. seconds == 0 (the default for Shorts): go to the next clip when the
  /// current one finishes, and flick straight past any advertisement.
  /// Ends on "stop scrolling", when the app changes, when a scroll fails, or after [maxMinutes].
  Future<ToolResult> autoScroll(String direction, {int seconds = 8, String? at, String style = 'normal', int maxMinutes = 20}) async {
    final away = await _awayFromSelf();
    if (away != null) return away;
    if (_autoOn) return const ToolResult.success({'status': 'already scrolling'});
    final start = await Foreground(n).package();
    _autoOn = true;
    n.execute('system', 'stop_chip', {'on': 'true'});
    final end = DateTime.now().add(Duration(minutes: maxMinutes));
    () async {
      try {
        if (seconds > 0) {
          while (_autoOn && DateTime.now().isBefore(end)) {
            await _wait(seconds.clamp(2, 120) * 1000);
            if (!_autoOn) break;
            if (start != null && await Foreground(n).package() != start) break;
            if (!(await _scrollOnce(direction, 'page', at, style)).ok) break;
          }
          return;
        }
        var clipStart = DateTime.now();
        var prev = 0.0;
        var seenBar = false;
        var tick = 0;
        while (_autoOn && DateTime.now().isBefore(end)) {
          await _wait(650);
          if (!_autoOn) break;
          var flick = false;
          // Every other round, look at the screen: still in the app? is this an ad?
          if (tick++ % 2 == 0) {
            final o = await observe();
            if (o == null || (start != null && o.package != start)) break;
            if (o.els.any((e) => e.label.length < 40 && _adLabel.hasMatch(e.label.trim()))) flick = true;
          }
          final p = await _shortProgress();
          if (p != null) {
            final (red, yellow) = p;
            if (yellow > 0.5) flick = true; // an ad-coloured progress line
            if (red > 0.02) seenBar = true;
            final wrapped = seenBar && prev > 0.6 && red < 0.15; // the clip looped
            final full = red >= 0.97;
            if (wrapped || full) flick = true;
            prev = red;
          }
          final tooLong = DateTime.now().difference(clipStart).inSeconds > (seenBar ? 190 : 25);
          if (flick || tooLong) {
            if (!(await _scrollOnce(direction, 'page', at, style)).ok) break;
            clipStart = DateTime.now();
            prev = 0;
            seenBar = false;
            await _wait(900);
          }
        }
      } finally {
        _autoOn = false;
        n.execute('system', 'stop_chip', {'on': 'false'});
      }
    }();
    return ToolResult.success({
      'status': seconds > 0 ? 'auto scrolling $direction every $seconds seconds' : 'auto scrolling: next clip when each one finishes, ads skipped',
      'stop': 'say "stop scrolling"',
    });
  }

  // ---- select by position ---------------------------------------------------

  static const _ordinals = {
    'first': 0, 'second': 1, 'third': 2, 'fourth': 3, 'fifth': 4, 'sixth': 5,
    'seventh': 6, 'eighth': 7, 'ninth': 8, 'tenth': 9,
  };

  /// Reading order: rows top to bottom, left to right inside a row.
  static List<ScreenEl> _reading(Iterable<ScreenEl> els) {
    final l = els.toList()..sort((a, b) => a.fy.compareTo(b.fy));
    final out = <ScreenEl>[];
    var i = 0;
    while (i < l.length) {
      var j = i + 1;
      while (j < l.length && (l[j].fy - l[i].fy).abs() < 0.03) {
        j++;
      }
      final row = l.sublist(i, j)..sort((a, b) => a.fx.compareTo(b.fx));
      out.addAll(row);
      i = j;
    }
    return out;
  }

  static final _risky = RegExp(r'\b(delete|remove|erase|reset|uninstall|install|buy|purchase|pay|checkout|subscribe|send|post|publish|sign out|log out|logout|factory)\b', caseSensitive: false);
  static const _callApps = {'com.android.contacts', 'com.google.android.dialer', 'com.android.dialer', 'com.samsung.android.dialer', 'com.samsung.android.app.contacts', 'com.android.incallui', 'com.google.android.contacts'};
  static final _lengthRe = RegExp(r'^(\d{1,2}(:\d{2}){1,2}|mix|live|upcoming|\d+ videos?)$', caseSensitive: false);

  /// Video cards that carry no text of their own (YouTube shows only a length like "2:42" on the
  /// thumbnail): the tappable full-width element just above each length label.
  static List<ScreenEl> _videoCards(ScreenObs o) {
    final out = <ScreenEl>[];
    for (final t in o.els.where((e) => _lengthRe.hasMatch(e.label.trim()))) {
      ScreenEl? best;
      for (final e in o.els) {
        if (!e.tappable || (e.fx - 0.5).abs() > 0.08 || e.role.toLowerCase().contains('button') || e.fy < 0.15) continue;
        final d = t.fy - e.fy;
        if (d < 0.0 || d > 0.3) continue;
        if (best == null || d < t.fy - best.fy) best = e;
      }
      if (best != null) {
        final top = best.fy;
        // An ad's thumbnail has no label, but its title/advertiser bar just below says Sponsored.
        if (o.els.any((e) => e.fy >= top - 0.02 && e.fy <= top + 0.4 && _adRe.hasMatch(e.label))) continue;
      }
      if (best != null && !out.any((x) => (x.fy - best!.fy).abs() < 0.02)) out.add(best);
    }
    return out;
  }

  static final _adRe = RegExp(r'(^|\W)(sponsored|advert(isement)?|ad)(\W|$)', caseSensitive: false);
  // A video card: a length ("12 minutes", "3:45"), "play video", or a view count.
  static final _videoRe = RegExp(r'\d+\s*(second|minute|hour)s?|\b\d{1,2}:\d{2}\b|play video|\bviews?\b', caseSensitive: false);

  Future<ToolResult> select({
    String? which, // first..tenth | last | a number
    String? edge, // rightmost | leftmost | topmost | bottommost
    String? kind, // video | button | any
    String? near, // a label on screen
    String? dir, // below | above | left | right
    bool hold = false,
    int? row, // grid position: the app in row N (from the top), column M (from the left)
    int? col,
  }) async {
    final away = await _awayFromSelf();
    if (away != null) return away;
    await _announce('Looking at the screen', 0.5, 0.35);
    var obs = await observe();
    if (row != null && obs != null) {
      final prof = await DeviceProfile.load(n);
      final home = '${prof.live['home_package'] ?? ''}';
      if (home.isNotEmpty && obs.package != home) {
        await n.execute('accessibility-control', 'press', {'key': 'home'});
        await _wait(900);
        obs = await observe() ?? obs;
      }
      // The home screen is a grid of equal cells (this phone: 4 columns, rows about 0.117 of the screen
      // tall, the first row starting just under the status bar). A row is a grid row, counting empty
      // rows and widgets, the way you count them by eye, not "the rows that happen to hold icons".
      final icons = obs.els.where((e) => e.tappable && e.label.trim().isNotEmpty && e.fy > 0.08 && e.fy < 0.9).toList();
      final ys = ({for (final e in icons) (e.fy * 200).round() / 200}.toList()..sort());
      var cellH = 0.1167;
      for (var i = 1; i < ys.length; i++) {
        final g = ys[i] - ys[i - 1];
        if (g > 0.09 && g < 0.15 && g < cellH) cellH = g;
      }
      const top = 0.08;
      final cols = 4;
      ScreenEl? hit;
      double bestOff = 9;
      for (final e in icons) {
        final r = (e.fy - top) / cellH; // 0.5 = middle of row 1
        final ri = r.floor() + 1;
        final off = (r - (ri - 0.5)).abs();
        if (off > 0.3) continue; // sits between cells: a big widget or folder contents
        if (ri != row) continue;
        final ci = (e.fx * cols).floor() + 1;
        if (ci != (col ?? 1)) continue;
        if (off < bestOff) {
          bestOff = off;
          hit = e;
        }
      }
      if (hit == null) {
        return ToolResult.failure('nothing_there', 'There is no app in row $row, column ${col ?? 1} on this home screen page (it may be empty or a widget).');
      }
      final pick = hit;
      final bad = _risky.firstMatch(pick.label);
      if (bad != null) return ToolResult.failure('blocked_control', 'I will not tap "${pick.label}" by position.');
      final t = await _tap(obs, pick, hold: hold);
      return t.ok ? ToolResult.success({'tapped': pick.label, 'row': row, 'col': col ?? 1}) : t;
    }
    if (obs == null) {
      return const ToolResult.failure('accessibility_disabled', 'Turn on Orbive in Accessibility first.');
    }
    if (_callApps.contains(obs.package) && (kind == 'row' || kind == null || kind.isEmpty || kind == 'any')) {
      // On this kind of phone a tap on a contact or recent-call row dials straight away.
      return const ToolResult.failure('call_risk', 'I will not pick a contact or call-log row by position: tapping it can place a call. Say "open contact <name>" or use the dialer search, and I will stop before any call.');
    }
    if (kind == 'video') {
      // The first card is often an ad (never picked) or the list is still loading: wait, then scroll a
      // little, up to three times, until a real video card is on screen.
      bool hasVideo(ScreenObs o) => _videoCards(o).isNotEmpty || o.els.any((e) => e.tappable && e.fy > 0.06 && e.fy < 0.945 && _videoRe.hasMatch(e.label) && !_adRe.hasMatch(e.label));
      ScreenObs ob = obs;
      if (!hasVideo(ob)) {
        await _wait(1200);
        ob = await observe() ?? ob;
      }
      for (var i = 0; i < 7 && !hasVideo(ob); i++) {
        await _swipe(0.5, 0.78, 0.5, 0.3, 380, 'Looking further down');
        await _wait(500);
        ob = await observe() ?? ob;
      }
      obs = ob;
    }
    var pool = obs.els.where((e) => e.tappable && e.label.trim().isNotEmpty && e.fy > 0.06 && e.fy < 0.945).toList();
    // Never pick an ad by position.
    pool = pool.where((e) => !_adRe.hasMatch(e.label)).toList();
    if (kind == 'video') {
      pool = [...pool.where((e) => _videoRe.hasMatch(e.label)), ..._videoCards(obs).where((e) => e.fy > 0.06 && e.fy < 0.945)];
      pool.sort((a, b) => a.fy.compareTo(b.fy));
      if (pool.isEmpty) {
        return const ToolResult.failure('nothing_to_select', 'I cannot see any video entries on this screen (this feed does not expose them). Scroll or open a list, or tell me the title.');
      }
    } else if (kind == 'row') {
      // List rows (chats, contacts, e-mails): full-width tappable items under the header. Their own label is
      // often empty (the name sits in a child), so a row is judged by the labels around it. Filter chips,
      // "Archived", tabs and search bars are left out.
      const chrome = {'all', 'unread', 'favourites', 'favorites', 'groups', 'chats', 'calls', 'updates', 'communities', 'status', 'search', 'new chat', 'archived', 'primary', 'social', 'promotions', 'contacts', 'recents', 'keypad', 'more options', 'camera', 'add new list'};
      bool isChrome(String l) {
        final t = l.trim().toLowerCase();
        return chrome.contains(t) || t.contains('filter') || t.startsWith('ask meta') || t.startsWith('swipe down');
      }
      final cand = obs.els.where((e) => e.tappable && e.fy > 0.17 && e.fy < 0.93 && (e.fx - 0.5).abs() < 0.07 && !e.role.contains('RadioButton')).toList()
        ..sort((a, b) => a.fy.compareTo(b.fy));
      // Contacts apps put a "me" card and a "Groups" entry above the list: start below them.
      var cut = 0.0;
      for (final g in obs.els.where((e) => e.label.trim().toLowerCase() == 'groups' && e.fy > 0.17 && e.fy < 0.5)) {
        if (g.fy + 0.05 > cut) cut = g.fy + 0.05;
      }
      final rows = <ScreenEl>[];
      for (final r in cand) {
        if (r.fy < cut) continue;
        final kids = obs.els.where((e) => (e.fy - r.fy).abs() < 0.045 && e.label.trim().isNotEmpty).toList();
        if (kids.isEmpty && r.label.trim().isEmpty) continue;
        if (kids.any((e) => isChrome(e.label)) || isChrome(r.label)) continue;
        if (rows.isNotEmpty && (r.fy - rows.last.fy).abs() < 0.04) continue;
        rows.add(r);
      }
      pool = rows;
      if (pool.isEmpty) return const ToolResult.failure('nothing_to_select', 'I cannot see a list of chats or contacts on this screen.');
    } else if (kind == 'button') {
      pool = pool.where((e) => e.role.toLowerCase().contains('button') || e.label.length <= 24).toList();
    }
    if (pool.isEmpty) return const ToolResult.failure('nothing_to_select', 'I do not see anything selectable on this screen.');

    ScreenEl? pick;
    if (near != null && near.trim().isNotEmpty) {
      final q = near.toLowerCase().trim();
      final anchors = obs.els.where((e) => e.label.toLowerCase().contains(q)).toList()
        ..sort((a, b) => a.label.length.compareTo(b.label.length));
      if (anchors.isEmpty) {
        return ToolResult.failure('anchor_not_found', 'I do not see "$near" on this screen.');
      }
      final a = anchors.first;
      if (dir == null || dir.isEmpty) {
        pick = a;
      } else {
        double? cost(ScreenEl e) {
          if (identical(e, a) || (e.fx == a.fx && e.fy == a.fy)) return null;
          final dx = e.fx - a.fx, dy = e.fy - a.fy;
          return switch (dir) {
            'below' || 'under' || 'down' => dy > 0.012 ? dy + 0.5 * dx.abs() : null,
            'above' || 'over' || 'up' => dy < -0.012 ? -dy + 0.5 * dx.abs() : null,
            'right' => dx > 0.02 ? dx + 2 * dy.abs() : null,
            'left' => dx < -0.02 ? -dx + 2 * dy.abs() : null,
            _ => math.sqrt(dx * dx + dy * dy),
          };
        }
        double best = 9;
        for (final e in pool) {
          final c = cost(e);
          if (c != null && c < best) {
            best = c;
            pick = e;
          }
        }
        if (pick == null) return ToolResult.failure('nothing_there', 'Nothing selectable $dir "${a.label}".');
      }
    } else if (edge != null && edge.isNotEmpty) {
      int cmp(ScreenEl x, ScreenEl y) => switch (edge) {
        'rightmost' => y.fx.compareTo(x.fx) != 0 ? y.fx.compareTo(x.fx) : x.fy.compareTo(y.fy),
        'leftmost' => x.fx.compareTo(y.fx) != 0 ? x.fx.compareTo(y.fx) : x.fy.compareTo(y.fy),
        'topmost' => x.fy.compareTo(y.fy),
        'bottommost' => y.fy.compareTo(x.fy),
        _ => 0,
      };
      final l = [...pool]..sort(cmp);
      pick = l.first;
    } else if (which != null && which.isNotEmpty) {
      final r = _reading(pool);
      if (which == 'last') {
        pick = r.last;
      } else {
        final i = _ordinals[which] ?? ((int.tryParse(which) ?? 1) - 1);
        if (i < 0 || i >= r.length) {
          return ToolResult.failure('out_of_range', 'Only ${r.length} selectable items are visible.');
        }
        pick = r[i];
      }
    } else {
      return const ToolResult.failure('invalid_arguments', 'Say which one: first, last, rightmost, below something...');
    }
    final bad = _risky.firstMatch(pick.label);
    if (bad != null) {
      return ToolResult.failure('blocked_control', 'I will not tap "${pick.label}" by position (it looks like "${bad[0]}"). Say its name if you really want it.');
    }
    if (kind == 'row') {
      // Row containers often swallow ACTION_CLICK without opening anything (WhatsApp), so touch the
      // row's text area like a finger would.
      await _glide(0.6, pick.fy, pick.label);
      final g = await n.execute('accessibility-control', 'tap', {'fx': '0.6', 'fy': '${pick.fy}', if (hold) 'hold': 'true'});
      if (!g.ok) return ToolResult.failure(g.errorCode ?? 'tap_failed', g.message ?? 'Tap failed.');
      await _wait(hold ? 1100 : 800);
      return ToolResult.success({'tapped': pick.label.isEmpty ? 'row' : pick.label});
    }
    final t = await _tap(obs, pick, hold: hold);
    return t.ok ? ToolResult.success({'tapped': pick.label}) : t;
  }

  // ---- quick settings toggles -----------------------------------------------

  static const _tileWords = {
    'bluetooth': ['bluetooth'],
    'wifi': ['wi-fi', 'wifi', 'wlan'],
    'flashlight': ['flashlight', 'torch'],
    'airplane': ['airplane', 'flight mode', 'aeroplane'],
    'data': ['mobile data', 'cellular data'],
    'hotspot': ['hotspot'],
    'rotate': ['auto-rotate', 'auto rotate', 'rotation'],
    'dnd': ['do not disturb', 'silent', 'dnd'],
    'location': ['location', 'gps'],
    'nfc': ['nfc'],
    'battery saver': ['battery saver', 'power saving', 'super power saving'],
  };

  static bool? _isOn(ScreenEl e) {
    final l = e.label.toLowerCase();
    if (RegExp(r'(\bon\b|\benabled\b|\bconnected\b|\bactive\b)').hasMatch(l)) return true;
    if (RegExp(r'(\boff\b|\bdisabled\b|\bnot connected\b)').hasMatch(l)) return false;
    if (e.flags.contains('checked') || e.flags.contains('selected')) return true;
    return null;
  }

  /// Android's own answer when it has one; otherwise the tile's text/flags.
  Future<bool?> _stateOf(String target, ScreenEl? tile) async {
    final r = await n.execute('system', 'toggle_state', {'target': target});
    final v = r.data['state'];
    if (v == 'true') return true;
    if (v == 'false') return false;
    return tile == null ? null : _isOn(tile);
  }

  ScreenEl? _findTile(ScreenObs obs, List<String> words) {
    final c = obs.els.where((e) {
      final l = e.label.toLowerCase();
      return words.any(l.contains);
    }).toList();
    if (c.isEmpty) return null;
    c.sort((a, b) {
      final t = (b.tappable ? 1 : 0) - (a.tappable ? 1 : 0);
      return t != 0 ? t : a.label.length.compareTo(b.label.length);
    });
    return c.first;
  }

  /// [state]: on | off | long_press. Pulls down Quick Settings, finds the tile by its label,
  /// taps it, checks the result and closes the panel again.
  Future<ToolResult> toggle(String target, String state) async {
    final words = _tileWords[target] ?? [target.toLowerCase()];
    await _announce('Opening Quick Settings for $target', 0.5, 0.18);
    final q = await n.execute('accessibility-control', 'press', {'key': 'quick_settings'});
    if (!q.ok) return ToolResult.failure(q.errorCode ?? 'panel_failed', q.message ?? 'Could not open Quick Settings.');
    await _wait(1300);
    var obs = await observe();
    var tile = obs == null ? null : _findTile(obs, words);
    if (tile == null) {
      // Many phones show a short row first: pull again to expand all tiles.
      await _swipe(0.5, 0.22, 0.5, 0.70, 380, 'Expand');
      obs = await observe();
      tile = obs == null ? null : _findTile(obs, words);
    }
    if (obs == null || tile == null) {
      final seen = (obs?.els ?? const <ScreenEl>[]).map((e) => e.label).where((l) => l.isNotEmpty).take(14).join(', ');
      await n.execute('accessibility-control', 'press', {'key': 'back'});
      return ToolResult.failure('tile_not_found', 'I could not find "$target" in Quick Settings. I can see: $seen');
    }
    if (state == 'long_press') {
      final t = await _tap(obs, tile, hold: true);
      return t.ok ? ToolResult.success({'opened': '$target settings'}) : t;
    }
    final want = state == 'on';
    final was = await _stateOf(target, tile);
    if (was == want) {
      await n.execute('accessibility-control', 'press', {'key': 'back'});
      return ToolResult.success({'result': '$target was already ${want ? 'on' : 'off'}'});
    }
    final t = await _tap(obs, tile);
    if (!t.ok) return t;
    await _wait(900);
    final after = await observe();
    final again = after == null ? null : _findTile(after, words);
    final now = await _stateOf(target, again);
    await n.execute('accessibility-control', 'press', {'key': 'back'});
    if (now != null && now != want) {
      return ToolResult.failure('toggle_failed', 'I tapped $target but it is still ${now ? 'on' : 'off'}.');
    }
    return ToolResult.success({'result': '$target turned ${want ? 'on' : 'off'}${now == null ? ' (could not read the new state)' : ''}'});
  }
}
