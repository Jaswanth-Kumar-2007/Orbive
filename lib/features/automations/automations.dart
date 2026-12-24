import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../app_providers.dart';
import '../tasks/task_manager.dart';

enum Repeat { none, daily, weekly }

/// A time-based automation. When it is due Android shows a notification;
/// tapping it queues [command] as a task (same permissions and confirmations
/// as a typed command). Nothing runs unattended.
class Automation {
  Automation({
    required this.id,
    required this.name,
    required this.command,
    required this.at,
    this.repeat = Repeat.none,
    this.enabled = true,
  });
  final String id;
  String name;
  String command;
  DateTime at;
  Repeat repeat;
  bool enabled;

  String get nativeId => 'auto_$id';

  /// The next time it fires, or null if a one-time automation is in the past.
  DateTime? nextRun([DateTime? now]) {
    final n = now ?? DateTime.now();
    if (at.isAfter(n)) return at;
    switch (repeat) {
      case Repeat.none:
        return null;
      case Repeat.daily:
        var t = at;
        while (!t.isAfter(n)) {
          t = DateTime(t.year, t.month, t.day + 1, at.hour, at.minute);
        }
        return t;
      case Repeat.weekly:
        var t = at;
        while (!t.isAfter(n)) {
          t = DateTime(t.year, t.month, t.day + 7, at.hour, at.minute);
        }
        return t;
    }
  }

  /// Plain-language plan shown before the user activates it.
  String plan([DateTime? now]) {
    String two(int v) => v.toString().padLeft(2, '0');
    final hm = '${two(at.hour)}:${two(at.minute)}';
    final when = switch (repeat) {
      Repeat.none => 'On ${at.year}-${two(at.month)}-${two(at.day)} at $hm',
      Repeat.daily => 'Every day at $hm',
      Repeat.weekly =>
        'Every week on ${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][at.weekday - 1]} at $hm',
    };
    return '$when Orbive shows a notification. When you tap it, Orbive will do: "$command". It asks for approval for anything sensitive, and never runs on its own.';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'command': command,
    'at': at.millisecondsSinceEpoch,
    'repeat': repeat.name,
    'enabled': enabled,
  };

  static Automation? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], cmd = j['command'], at = j['at'];
    if (id is! String || cmd is! String || at is! int) return null;
    return Automation(
      id: id,
      name: (j['name'] as String?) ?? cmd,
      command: cmd,
      at: DateTime.fromMillisecondsSinceEpoch(at),
      repeat: Repeat.values.firstWhere(
        (r) => r.name == j['repeat'],
        orElse: () => Repeat.none,
      ),
      enabled: j['enabled'] != false,
    );
  }
}

class AutomationManager extends AsyncNotifier<List<Automation>> {
  File? _file;

  List<Automation> get _list => state.value ?? const [];

  @override
  Future<List<Automation>> build() async {
    final d = await getApplicationDocumentsDirectory();
    _file = File(
      '${d.path}${Platform.pathSeparator}automations${Platform.pathSeparator}automations.json',
    );
    var list = <Automation>[];
    try {
      if (await _file!.exists()) {
        list = [
          for (final e in jsonDecode(await _file!.readAsString()) as List)
            ?Automation.fromJson(e),
        ];
      }
    } catch (e) {
      debugPrint('load automations failed: $e');
    }
    return list;
  }

  Future<void> _save(List<Automation> l) async {
    state = AsyncData([...l]);
    try {
      await _file!.parent.create(recursive: true);
      final tmp = File('${_file!.path}.tmp');
      await tmp.writeAsString(
        jsonEncode([for (final a in l) a.toJson()]),
        flush: true,
      );
      await tmp.rename(_file!.path); // never leave a half-written file
    } catch (e) {
      debugPrint('save automations failed: $e');
    }
  }

  Future<bool> _arm(Automation a) async {
    final next = a.nextRun();
    if (next == null) return false;
    final gw = ref.read(nativeGatewayProvider);
    final r = await gw.execute('reminders', 'schedule', {
      'id': a.nativeId,
      'title': 'Orbive: ${a.name}',
      'body': 'Tap to run: ${a.command}',
      'at_ms': '${next.millisecondsSinceEpoch}',
      'repeat': a.repeat.name,
      'command': a.command,
    });
    if (r.data['notifications_allowed'] == 'false') {
      await gw.execute('system', 'request_permissions', {
        'permissions': 'android.permission.POST_NOTIFICATIONS',
      });
    }
    return r.ok;
  }

  Future<void> _disarm(Automation a) => ref.read(nativeGatewayProvider).execute(
    'reminders',
    'cancel',
    {'id': a.nativeId},
  );

  /// Returns an error message, or null on success.
  Future<String?> add(Automation a) async {
    if (a.command.trim().isEmpty) return 'Say what Orbive should do.';
    if (a.nextRun() == null) return 'That time is in the past.';
    if (!await _arm(a)) return 'Android would not schedule it.';
    await _save([a, ..._list]);
    return null;
  }

  Future<String?> setEnabled(String id, bool on) async {
    final l = [..._list];
    final a = l.where((e) => e.id == id).firstOrNull;
    if (a == null) return null;
    if (on) {
      if (a.nextRun() == null)
        return 'This one-time automation is in the past. Edit or delete it.';
      if (!await _arm(a)) return 'Android would not schedule it.';
    } else {
      await _disarm(a);
    }
    a.enabled = on;
    await _save(l);
    return null;
  }

  Future<void> remove(String id) async {
    final a = _list.where((e) => e.id == id).firstOrNull;
    if (a == null) return;
    await _disarm(a);
    await _save(_list.where((e) => e.id != id).toList());
  }

  /// Run now (user pressed Run, or said "run automation X").
  Future<bool> runNow(String nameOrId) async {
    final q = nameOrId.trim().toLowerCase();
    final a =
        _list
            .where((e) => e.id == nameOrId || e.name.toLowerCase() == q)
            .firstOrNull ??
        _list.where((e) => e.name.toLowerCase().contains(q)).firstOrNull;
    if (a == null) return false;
    await ref
        .read(taskManagerProvider.notifier)
        .enqueue(a.command, title: a.name, source: 'automation');
    return true;
  }

  /// After a reboot or reinstall the alarms are re-armed from our own store.
  Future<void> rearmAll() async {
    for (final a in _list.where((e) => e.enabled)) {
      if (a.nextRun() != null) await _arm(a);
    }
  }
}

final automationManagerProvider =
    AsyncNotifierProvider<AutomationManager, List<Automation>>(
      AutomationManager.new,
    );
