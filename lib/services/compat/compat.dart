import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../android_bridge/native_gateway.dart';

/// What this phone is, read from Android itself (never guessed from a model name).
class DeviceInfo {
  DeviceInfo(this.raw);
  final Map<String, String> raw;

  String _s(String k) => raw[k] ?? '';
  bool _b(String k) => raw[k] == 'true';
  int get sdk => int.tryParse(_s('sdk')) ?? 0;
  String get release => _s('release');
  String get brand => _s('brand').toLowerCase();
  String get manufacturer => _s('manufacturer').toLowerCase();
  String get model => _s('model');
  bool get batteryUnrestricted => _b('battery_unrestricted');
  bool get overlayOk => _b('overlay_ok');
  bool get accessibilityOn => _b('accessibility_on');
  bool get notificationAccess => _b('notification_access');
  bool get postNotifications => _b('post_notifications');
  bool get exactAlarmOk => _b('exact_alarm_ok');
  bool get hasTelephony => _b('has_telephony');
  bool get foldable => _b('foldable');
  bool get tablet => _b('tablet');
  bool get lowRam => _b('low_ram');
  String get screen => '${_s('screen_w')} × ${_s('screen_h')}';
  String get refresh => '${_s('refresh_hz')} Hz';

  /// The maker's Android skin, from system properties.
  String get skin {
    if (_s('hyperos').isNotEmpty) return 'HyperOS ${_s('hyperos')}';
    if (_s('miui').isNotEmpty) return 'MIUI ${_s('miui')}';
    if (_s('vivo_os').isNotEmpty) return 'vivo ${_s('vivo_os')}';
    if (_s('realme_ui').isNotEmpty) return 'Realme UI ${_s('realme_ui')}';
    if (_s('oxygen').isNotEmpty) return 'OxygenOS ${_s('oxygen')}';
    if (_s('oneui').isNotEmpty) return 'One UI ${_s('oneui')}';
    if (_s('color_os').isNotEmpty) return 'ColorOS ${_s('color_os')}';
    return 'Android $release';
  }

  String get label {
    final b = brand.isEmpty ? manufacturer : brand;
    return '${b.isEmpty ? '' : '${b[0].toUpperCase()}${b.substring(1)} '}$model';
  }
}

enum FeatureState { supported, restricted, needsSetup, unsupported, unavailable }

class FeatureStatus {
  const FeatureStatus(this.name, this.state, this.detail, {this.action, this.actionLabel});
  final String name;
  final FeatureState state;
  final String detail;

  /// 'accessibility' | 'overlay' | 'notifications' | 'listener' | 'battery' | 'alarm' | null
  final String? action;
  final String? actionLabel;
}

/// Turns the device facts into one plain status per feature. A missing permission is "needs setup",
/// never "not supported": unsupported is only used when the hardware or Android version rules it out.
class FeatureCompat {
  static List<FeatureStatus> evaluate(DeviceInfo d) {
    FeatureStatus perm(String name, bool ok, String action, String label, String why) => FeatureStatus(
          name,
          ok ? FeatureState.supported : FeatureState.needsSetup,
          ok ? 'Ready.' : why,
          action: ok ? null : action,
          actionLabel: ok ? null : label,
        );
    return [
      if (d.sdk < 29)
        FeatureStatus('Android version', FeatureState.unsupported, 'Orbive needs Android 10 or newer. This phone has Android ${d.release}.')
      else if (d.sdk > 36)
        FeatureStatus('Android version', FeatureState.restricted, 'Android ${d.release} is newer than the versions Orbive was built for. Core features should work; report anything odd.')
      else
        FeatureStatus('Android version', FeatureState.supported, 'Android ${d.release} (API ${d.sdk}).'),
      perm('Control the screen (cursor, taps, typing)', d.accessibilityOn, 'accessibility', 'Open Accessibility', 'Turn on Orbive in Accessibility. Android keeps this switch for you.'),
      perm('Cursor and overlays', d.overlayOk, 'overlay', 'Allow', 'Allow Orbive to display over other apps.'),
      perm('Notifications from Orbive', d.postNotifications, 'notifications', 'Allow', 'Allow Orbive to post notifications.'),
      perm('Read and dismiss notifications', d.notificationAccess, 'listener', 'Open', 'Turn on notification access for Orbive.'),
      perm('Keep running in the background', d.batteryUnrestricted, 'battery', 'Allow', 'Set battery to unrestricted so the phone does not stop Orbive.'),
      d.sdk >= 31
          ? perm('Exact reminders', d.exactAlarmOk, 'alarm', 'Allow', 'Allow alarms and reminders so reminders fire on time.')
          : const FeatureStatus('Exact reminders', FeatureState.supported, 'Built in on this Android version.'),
      d.hasTelephony
          ? const FeatureStatus('Calls and SMS', FeatureState.supported, 'Needs the phone, contacts and SMS permissions when you use them.')
          : const FeatureStatus('Calls and SMS', FeatureState.unsupported, 'This device has no phone radio.'),
      if (d.sdk < 30)
        const FeatureStatus('Accessibility screenshots', FeatureState.unsupported, 'Needs Android 11. Screen sharing (with your approval) still works.')
      else
        const FeatureStatus('Accessibility screenshots', FeatureState.supported, 'Used for reading screens where text is not exposed.'),
      if (d.foldable || d.tablet)
        const FeatureStatus('Large and folding screens', FeatureState.restricted, 'The layout adapts, but cursor positions are learned again when the screen size changes.')
      else
        const FeatureStatus('Screen layout', FeatureState.supported, 'Adapts to size, text scale and notches.'),
    ];
  }
}

class VendorStep {
  VendorStep(this.title, this.path, this.note);
  final String title, path, note;
}

class VendorGuide {
  VendorGuide(this.name, this.steps);
  final String name;
  final List<VendorStep> steps;

  static Future<VendorGuide> forDevice(DeviceInfo d) async {
    final all = (jsonDecode(await rootBundle.loadString('device_profiles/vendors.json'))['families'] as Map<String, dynamic>);
    final keys = {d.brand, d.manufacturer};
    for (final f in all.values) {
      final m = (f['match'] as List).cast<String>();
      if (keys.any(m.contains)) return _from(f);
    }
    return _from(all['stock']);
  }

  static VendorGuide _from(dynamic f) => VendorGuide('${f['name']}', [
        for (final s in f['steps'] as List) VendorStep('${s['title']}', '${s['path']}', '${s['note'] ?? ''}'),
      ]);
}

class AppEntry {
  AppEntry(this.j);
  final Map<String, dynamic> j;
  String get name => '${j['name']}';
  String get category => '${j['category']}';
  List<String> get packages => (j['packages'] as List).cast<String>();
  List<String> get methods => (j['methods'] as List).cast<String>();
  List<String> get sensitive => (j['sensitive'] as List).cast<String>();
  String get notes => '${j['notes'] ?? ''}';
  String get officialApi => '${j['official_api'] ?? ''}';
}

/// Which apps Orbive knows how to work with, how, and what always needs the user.
class AppRegistry {
  AppRegistry._(this.apps);
  final List<AppEntry> apps;
  static AppRegistry? _cache;

  static Future<AppRegistry> load() async {
    if (_cache != null) return _cache!;
    final j = jsonDecode(await rootBundle.loadString('device_profiles/apps.json'));
    return _cache = AppRegistry._([for (final a in j['apps'] as List) AppEntry(Map<String, dynamic>.from(a as Map))]);
  }

  AppEntry? find(String q) {
    final s = q.toLowerCase().trim();
    if (s.isEmpty) return null;
    for (final a in apps) {
      if (a.name.toLowerCase() == s) return a;
    }
    for (final a in apps) {
      if (a.name.toLowerCase().contains(s) || s.contains(a.name.toLowerCase())) return a;
    }
    return null;
  }

  static const methodText = {
    'intent': 'official Android link or intent',
    'playbook': "Orbive's saved app map",
    'accessibility': 'Accessibility (reads labels, not coordinates)',
    'visual': 'screenshot understanding, only with your approval',
  };
}

class CompatReader {
  CompatReader(this.n);
  final NativeGateway n;

  Future<DeviceInfo> device() async {
    final r = await n.execute('system', 'device_profile', {});
    return DeviceInfo({for (final e in r.data.entries) e.key: '${e.value}'});
  }

  Future<Map<String, String>> installed() async {
    final r = await n.execute('phone-control', 'list_applications', {'query': '', 'limit': '500'});
    final out = <String, String>{};
    try {
      for (final a in jsonDecode(r.data['apps'] ?? '[]') as List) {
        out['${(a as Map)['package']}'] = '${a['label']}';
      }
    } catch (_) {}
    return out;
  }

  /// Official screens only.
  Future<void> openBattery(String kind) => n.execute('system', 'battery_settings', {'kind': kind});
}
