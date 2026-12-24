import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

// ---------------------------------------------------------------------------
// Local vector index: a tiny, provider-independent embedding (hashed character
// trigrams, 96 dimensions, quantized to one byte each). It needs no AI service, so
// switching or losing an AI provider never breaks it, and a whole app's anchors
// compress to a few hundred bytes.
// ---------------------------------------------------------------------------
class LabelVector {
  static const dims = 96;

  static Float32List embed(String text) {
    final v = Float32List(dims);
    final s = ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim()} ';
    if (s.trim().isEmpty) return v;
    for (var i = 0; i + 3 <= s.length; i++) {
      final g = s.substring(i, i + 3);
      var h = 5381;
      for (final c in g.codeUnits) {
        h = ((h << 5) + h + c) & 0x7fffffff;
      }
      v[h % dims] += ((h >> 9) & 1) == 0 ? 1 : -1;
    }
    var n = 0.0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    if (n > 0) {
      for (var i = 0; i < dims; i++) {
        v[i] /= n;
      }
    }
    return v;
  }

  static Uint8List quantize(Float32List v) {
    final b = Uint8List(dims);
    for (var i = 0; i < dims; i++) {
      b[i] = (v[i].clamp(-1.0, 1.0) * 127).round() & 0xff;
    }
    return b;
  }

  static Float32List dequantize(Uint8List b) {
    final v = Float32List(dims);
    for (var i = 0; i < dims && i < b.length; i++) {
      final x = b[i] > 127 ? b[i] - 256 : b[i];
      v[i] = x / 127.0;
    }
    return v;
  }

  static double cosine(Float32List a, Float32List b) {
    var d = 0.0;
    for (var i = 0; i < dims; i++) {
      d += a[i] * b[i];
    }
    return d;
  }
}

/// One thing in an app you can tap, by name ("search", "skip_ad", "shutter").
class Anchor {
  Anchor({
    required this.name,
    this.labels = const [],
    this.avoid = const [],
    this.fx,
    this.fy,
    this.fallback = false,
    this.learnedAt,
    this.region,
  });
  final String name;
  final List<String> labels; // texts / descriptions it is known by
  final List<String> avoid; // labels that look similar but are NOT it
  double? fx, fy; // last known position (fraction of the screen)
  final bool fallback; // may be tapped by position alone when nothing matches
  final List<double>? region; // [x0, y0, x1, y1]: only elements inside this box count
  int? learnedAt;

  Float32List? _vec;
  Float32List get vec => _vec ??= LabelVector.embed(labels.join(' '));
  void resetVec() => _vec = null;

  Map<String, dynamic> toLearned() => {
    'labels': labels,
    if (fx != null) 'fx': double.parse(fx!.toStringAsFixed(3)),
    if (fy != null) 'fy': double.parse(fy!.toStringAsFixed(3)),
    if (learnedAt != null) 'at': learnedAt,
    'vec': base64Encode(LabelVector.quantize(vec)),
  };
}

class PlaybookAction {
  PlaybookAction({
    required this.name,
    required this.description,
    required this.args,
    required this.risk,
    required this.steps,
  });
  final String name;
  final String description;
  final List<String> args;
  final String risk; // low | medium | high
  final List<Map<String, dynamic>> steps;
}

class AppMap {
  AppMap({
    required this.key,
    required this.label,
    required this.packages,
    required this.aliases,
    required this.anchors,
    required this.actions,
  });
  final String key;
  final String label;
  final List<String> packages;
  final List<String> aliases;
  final Map<String, Anchor> anchors;
  final Map<String, PlaybookAction> actions;

  factory AppMap.fromJson(Map<String, dynamic> j) {
    final anchors = <String, Anchor>{};
    (j['anchors'] as Map? ?? {}).forEach((k, v) {
      final m = Map<String, dynamic>.from(v as Map);
      anchors['$k'] = Anchor(
        name: '$k',
        labels: [for (final l in (m['labels'] as List? ?? [])) '$l'],
        avoid: [for (final l in (m['avoid'] as List? ?? [])) '$l'],
        fx: (m['fx'] as num?)?.toDouble(),
        fy: (m['fy'] as num?)?.toDouble(),
        fallback: m['fallback'] == true,
        region: (m['region'] as List?)?.map((e) => (e as num).toDouble()).toList(),
      );
    });
    final actions = <String, PlaybookAction>{};
    (j['actions'] as Map? ?? {}).forEach((k, v) {
      final m = Map<String, dynamic>.from(v as Map);
      actions['$k'] = PlaybookAction(
        name: '$k',
        description: '${m['desc'] ?? ''}',
        args: [for (final a in (m['args'] as List? ?? [])) '$a'],
        risk: '${m['risk'] ?? 'low'}',
        steps: [
          for (final s in (m['steps'] as List? ?? []))
            Map<String, dynamic>.from(s as Map),
        ],
      );
    });
    final packages = [for (final p in (j['packages'] as List? ?? [])) '$p'];
    return AppMap(
      key: '${j['key']}',
      label: '${j['label']}',
      packages: packages,
      aliases: [for (final a in (j['aliases'] as List? ?? [])) '$a'],
      anchors: anchors,
      actions: actions,
    );
  }
}

/// One element of a screen observation (`ui_observe` text format).
class ScreenEl {
  ScreenEl(this.id, this.label, this.role, this.flags, this.fx, this.fy);
  final String id, label, role;
  final Set<String> flags;
  final double fx, fy;
  bool get tappable => flags.contains('tap') || flags.contains('edit');
}

class ScreenObs {
  ScreenObs(this.epoch, this.package, this.els);
  final String epoch, package;
  final List<ScreenEl> els;

  static ScreenObs parse(Map<String, String> data) {
    final els = <ScreenEl>[];
    for (final line in (data['elements'] ?? '').split('\n')) {
      final p = line.split(' | ');
      if (p.length < 5) continue;
      final pos = p.last.trim().split(',');
      final fx = double.tryParse(pos.first), fy = double.tryParse(pos.last);
      if (fx == null || fy == null) continue;
      els.add(
        ScreenEl(
          p.first.trim(),
          p.sublist(1, p.length - 3).join(' | ').trim(),
          p[p.length - 3].trim(),
          p[p.length - 2].trim().split(',').where((e) => e.isNotEmpty).toSet(),
          fx,
          fy,
        ),
      );
    }
    return ScreenObs(data['epoch'] ?? '', data['package'] ?? '', els);
  }
}

class AnchorMatch {
  AnchorMatch(this.el, this.score, this.how, {this.fx, this.fy});
  final ScreenEl? el;
  final double score;
  final String how; // label | similar | position
  final double? fx, fy; // for a position-only match
}

/// Bundled maps + what this phone has learned. Learned data holds ONLY anchor names, their
/// own labels and screen positions: never other screen text.
class AppMapStore {
  AppMapStore([this.file]);
  File? file;
  final Map<String, AppMap> _maps = {};
  bool _loaded = false;
  String screenSize = '';
  Map<String, dynamic> _learned = {};

  static const _bundled = [
    'youtube',
    'chrome',
    'whatsapp',
    'camera',
    'instagram',
    'spotify',
    'gmail',
    'playstore',
    'linkedin',
    'github',
    'swiggy',
    'blinkit',
    'phone',
    'messages',
    'zomato',
    'amazon',
    'flipkart',
    'discord',
    'chatgpt',
    'x',
    'photos',
    'albums',
    'maps',
    'calendar',
    'drive',
    'sheets',
    'files',
    'clock',
    'classroom',
    'outlook',
    'vivomusic',
    'claude',
    'strava',
    'substack',
  ];

  bool get loaded => _loaded;
  Iterable<AppMap> get maps => _maps.values;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    file ??= File(
      '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}appmaps.json',
    );
    for (final k in _bundled) {
      try {
        final raw = await rootBundle.loadString('appmaps/$k.json');
        final m = AppMap.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        _maps[m.key] = m;
      } catch (_) {
        // a broken bundled map must not take the others down
      }
    }
    try {
      if (file!.existsSync()) {
        _learned =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      }
    } catch (_) {
      _learned = {};
    }
    screenSize = '${_learned['screen'] ?? ''}';
    _applyLearned();
    _loaded = true;
  }

  void _applyLearned() {
    final apps = _learned['apps'];
    if (apps is! Map) return;
    apps.forEach((key, v) {
      final m = _maps['$key'];
      if (m == null || v is! Map) return;
      v.forEach((name, a) {
        final anchor = m.anchors['$name'];
        if (anchor == null || a is! Map) return;
        anchor.fx = (a['fx'] as num?)?.toDouble() ?? anchor.fx;
        anchor.fy = (a['fy'] as num?)?.toDouble() ?? anchor.fy;
        anchor.learnedAt = (a['at'] as num?)?.toInt();
        for (final l in (a['labels'] as List? ?? [])) {
          if (!anchor.labels.contains('$l') && anchor.labels.length < 10) {
            anchor.labels.add('$l');
          }
        }
        anchor.resetVec();
      });
    });
  }

  AppMap? byKey(String key) => _maps[key.trim().toLowerCase()];

  AppMap? find(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return null;
    for (final m in _maps.values) {
      if (m.key == s ||
          m.label.toLowerCase() == s ||
          m.packages.contains(q.trim()) ||
          m.aliases.any((a) => a.toLowerCase() == s)) {
        return m;
      }
    }
    for (final m in _maps.values) {
      if (s.contains(m.key) || m.aliases.any((a) => s.contains(a.toLowerCase()))) {
        return m;
      }
    }
    return null;
  }

  /// Risk for the tool's confirmation level, before the action runs.
  String riskOf(String app, String action) {
    final m = find(app);
    final a = m?.actions[action];
    if (a != null) return a.risk;
    // Not loaded or unknown: be strict about words that mean sending or removing.
    return RegExp(r'send|post|share|delete|call|pay|buy|publish|story')
            .hasMatch(action)
        ? 'high'
        : 'low';
  }

  /// Best element for [a] on [obs], or null. Order: exact label, contained label, similar
  /// label (local vector), then position alone if the anchor allows it.
  AnchorMatch? resolve(Anchor a, ScreenObs obs) {
    AnchorMatch? best;
    final labels = [for (final l in a.labels) l.toLowerCase()];
    final avoid = [for (final l in a.avoid) l.toLowerCase()];
    for (final e in obs.els) {
      final t = e.label.toLowerCase();
      if (t.isEmpty) continue;
      if (avoid.any((x) => t == x || t.contains(x))) continue;
      final r = a.region;
      if (r != null && r.length == 4 && (e.fx < r[0] || e.fy < r[1] || e.fx > r[2] || e.fy > r[3])) continue;
      var score = 0.0;
      var how = 'label';
      if (labels.contains(t)) {
        score = 1.0;
      } else if (labels.any((l) => l.length >= 4 && t.contains(l)) ||
          labels.any((l) => t.length >= 4 && l.contains(t) && t.length * 10 >= l.length * 7)) {
        score = 0.85;
      } else if (t.length <= 40) {
        final c = LabelVector.cosine(a.vec, LabelVector.embed(t));
        if (c >= 0.72) {
          score = c * 0.85;
          how = 'similar';
        }
      }
      if (score == 0) continue;
      if (e.tappable) score += 0.05;
      if (a.fx != null && a.fy != null) {
        final d = math.sqrt(
          math.pow(e.fx - a.fx!, 2) + math.pow(e.fy - a.fy!, 2),
        );
        score += 0.1 * (1 - math.min(1.0, d / 0.5));
      }
      if (best == null || score > best.score) {
        best = AnchorMatch(e, score, how);
      }
    }
    if (best != null && best.score >= 0.6) return best;
    if (a.fallback && a.fx != null && a.fy != null) {
      return AnchorMatch(null, 0.3, 'position', fx: a.fx, fy: a.fy);
    }
    return null;
  }

  /// Remember where an anchor really was (and the label it really had).
  void learn(AppMap m, Anchor a, ScreenEl e) {
    a.fx = e.fx;
    a.fy = e.fy;
    a.learnedAt = DateTime.now().millisecondsSinceEpoch;
    final l = e.label.trim();
    if (l.isNotEmpty && l.length <= 40 && !a.labels.contains(l) && a.labels.length < 10) {
      a.labels.add(l);
      a.resetVec();
    }
    final apps = (_learned['apps'] ??= <String, dynamic>{}) as Map;
    final mine = (apps[m.key] ??= <String, dynamic>{}) as Map;
    mine[a.name] = a.toLearned();
  }

  /// Compact search across every app's anchors ("which button opens search?").
  List<(String, String, double)> search(String query, {int k = 5}) {
    final q = LabelVector.embed(query);
    final out = <(String, String, double)>[];
    for (final m in _maps.values) {
      for (final a in m.anchors.values) {
        final txt = '${a.name.replaceAll('_', ' ')} ${a.labels.join(' ')}';
        out.add((m.key, a.name, LabelVector.cosine(q, LabelVector.embed(txt))));
      }
    }
    out.sort((x, y) => y.$3.compareTo(x.$3));
    return out.take(k).toList();
  }

  Future<void> save({String? screen}) async {
    if (screen != null && screen.isNotEmpty) {
      screenSize = screen;
      _learned['screen'] = screen;
    }
    _learned['updated'] = DateTime.now().millisecondsSinceEpoch;
    final f = file;
    if (f == null) return;
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(_learned), flush: true);
  }

  Map<String, dynamic> get learnedJson => _learned;

  /// Merge maps pulled from the cloud (only anchors this build knows).
  void mergeLearned(Map<String, dynamic> other) {
    final apps = other['apps'];
    if (apps is! Map) return;
    final mine = (_learned['apps'] ??= <String, dynamic>{}) as Map;
    apps.forEach((key, v) {
      if (v is! Map || !_maps.containsKey('$key')) return;
      final cur = (mine[key] ??= <String, dynamic>{}) as Map;
      v.forEach((name, a) {
        if (a is! Map || !_maps['$key']!.anchors.containsKey('$name')) return;
        final have = cur[name];
        final at = (a['at'] as num?)?.toInt() ?? 0;
        if (have is Map && ((have['at'] as num?)?.toInt() ?? 0) >= at) return;
        cur[name] = {
          'labels': [for (final l in (a['labels'] as List? ?? [])) '$l'],
          'fx': a['fx'],
          'fy': a['fy'],
          'at': at,
        };
      });
    });
    _applyLearned();
  }

  /// gzip + base64 of the learned data: what goes to the cloud.
  /// [extra] rides along (for example this phone's behaviour profile); restoring ignores it.
  String exportBlob([Map<String, dynamic>? extra]) =>
      base64Encode(gzip.encode(utf8.encode(jsonEncode({..._learned, if (extra != null) ...extra}))));

  static Map<String, dynamic>? importBlob(String blob) {
    try {
      return jsonDecode(utf8.decode(gzip.decode(base64Decode(blob))))
          as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
