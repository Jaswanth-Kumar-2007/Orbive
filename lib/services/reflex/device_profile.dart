import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../android_bridge/native_gateway.dart';

/// How this phone behaves: recents layout, where "clear all" lives, how the home screen works.
/// Order of trust: what Orbive learned on this very phone > the bundled profile of the phone's
/// brand family > stock Android defaults. Learned values are kept in device_learned.json.
class DeviceProfile {
  DeviceProfile._(this.family, this.verified, this.live, this.recents, this.allApps, this.notes);
  final String family;
  final bool verified;
  final Map<String, String> live;
  final Map<String, dynamic> recents;
  final String allApps, notes;

  bool get gestureNav => live['nav_mode'] == 'gestures';
  String get layout => '${recents['layout'] ?? 'carousel'}';
  String get dismiss => '${recents['dismiss'] ?? 'up'}';
  String get olderSwipe => '${recents['older_swipe'] ?? 'right'}';
  List<String> get clearLabels => [for (final l in (recents['clear_all_labels'] as List? ?? const [])) '$l'.toLowerCase()];
  (double, double) get clearPos {
    final p = recents['clear_all_pos'] as List?;
    return (p == null ? 0.5 : (p[0] as num).toDouble(), p == null ? 0.9 : (p[1] as num).toDouble());
  }

  static DeviceProfile? _cached;
  static File? _file;
  static Map<String, dynamic> _learned = {};

  static Future<DeviceProfile> load(NativeGateway n, {bool refresh = false}) async {
    if (_cached != null && !refresh) return _cached!;
    final live = <String, String>{};
    final r = await n.execute('system', 'device_profile', {});
    if (r.ok) live.addAll(r.data);
    Map<String, dynamic> fam = const {};
    var name = 'default';
    try {
      final all = jsonDecode(await rootBundle.loadString('device_profiles/profiles.json'))['families'] as Map<String, dynamic>;
      for (final e in all.entries) {
        final brands = ((e.value['match'] as Map?)?['brand'] as List?)?.map((b) => '$b'.toLowerCase()).toList() ?? const [];
        if (brands.contains(live['brand']) || brands.contains(live['manufacturer'])) {
          name = e.key;
          fam = e.value as Map<String, dynamic>;
          break;
        }
      }
      if (fam.isEmpty) fam = all['default'] as Map<String, dynamic>;
    } catch (_) {}
    try {
      _file = File('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}device_learned.json');
      _learned = _file!.existsSync() ? jsonDecode(_file!.readAsStringSync()) as Map<String, dynamic> : {};
    } catch (_) {
      _learned = {};
    }
    final rec = {...((fam['recents'] as Map?)?.cast<String, dynamic>() ?? const {}), ...((_learned['recents'] as Map?)?.cast<String, dynamic>() ?? const {})};
    return _cached = DeviceProfile._(name, fam['verified'] == true, live, rec, '${fam['all_apps'] ?? ''}', '${fam['notes'] ?? ''}');
  }

  /// Keep what actually worked on this phone, so the next time needs no guessing.
  static Future<void> learn(String section, Map<String, dynamic> values) async {
    final cur = ((_learned[section] as Map?)?.cast<String, dynamic>() ?? {})..addAll(values);
    _learned[section] = cur;
    _cached = null;
    try {
      _file?.writeAsStringSync(jsonEncode(_learned));
    } catch (_) {}
  }

  Map<String, dynamic> toJson() => {
    'family': family,
    'verified_on_a_real_phone': verified,
    'brand': live['brand'], 'model': live['model'], 'nav_mode': live['nav_mode'], 'home': live['home_package'],
    'width_px': live['width'], 'height_px': live['height'], 'density': live['density'],
    'keyboard': _learned['keyboard'], 'screen': _learned['screen'], 'apps': _learned['apps'],
    'recents': recents, 'all_apps': allApps, 'notes': notes,
  };
}
