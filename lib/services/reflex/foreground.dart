import 'dart:convert';

import '../android_bridge/native_gateway.dart';
import '../appmap/app_map.dart' show ScreenObs;

/// Which app the user is in right now (name only; no screen text leaves the phone from here).
class Foreground {
  Foreground(this.n);
  final NativeGateway n;
  static Map<String, String>? _labels;

  Future<String?> package() async {
    final o = await n.execute('accessibility-control', 'observe', {});
    if (!o.ok) return null;
    final p = ScreenObs.parse(o.data).package;
    return p.isEmpty ? null : p;
  }

  Future<String?> label() async {
    final pkg = await package();
    if (pkg == null) return null;
    if (pkg == 'com.kjk.orbit') return 'Orbive';
    if (_labels == null) {
      final r = await n.execute('phone-control', 'list_applications', {'query': '', 'limit': '500'});
      final map = <String, String>{};
      try {
        for (final a in jsonDecode(r.data['apps'] ?? '[]') as List) {
          map['${(a as Map)['package']}'] = '${a['label']}';
        }
      } catch (_) {}
      _labels = map;
    }
    return _labels![pkg] ?? pkg;
  }
}
