import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../settings/accessibility_controller.dart';
import '../settings/overlay_controller.dart';

const setupDoneKey = 'setup_done';

/// Runtime permissions asked in ONE system flow. Each is also asked again later only if it was denied.
const _runtime = <String, String>{
  'android.permission.RECORD_AUDIO': 'Microphone (voice commands)',
  'android.permission.POST_NOTIFICATIONS': 'Notifications (reminders, status)',
  'android.permission.READ_PHONE_STATE': 'Phone state (know when a call rings)',
  'android.permission.ANSWER_PHONE_CALLS': 'Answer / end calls',
  'android.permission.READ_CALL_LOG': 'Call log (who called)',
  'android.permission.READ_CALENDAR': 'Calendar (read)',
  'android.permission.WRITE_CALENDAR': 'Calendar (add events)',
};

enum _Item { runtime, overlay, accessibility, notifications }

/// First-run setup: ask for everything once, up front, so the rest of the app just works.
/// Items the user declines are asked for again only at the moment they are needed.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupState();
}

class _SetupState extends ConsumerState<SetupScreen> with WidgetsBindingObserver {
  final Map<_Item, bool> _ok = {for (final i in _Item.values) i: false};
  Map<String, bool> _perm = {};
  bool _walking = false; // "Allow everything" is stepping through the list
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _refresh().then((_) {
        if (_walking) _next();
      });
    }
  }

  Future<void> _refresh() async {
    final n = ref.read(nativeGatewayProvider);
    final p = await n.execute('system', 'permission_status', {'permissions': _runtime.keys.join(',')});
    final ov = await n.execute('system', 'overlay_status', {});
    final ac = await n.execute('system', 'accessibility_status', {});
    final no = await n.execute('system', 'notification_status', {});
    if (!mounted) return;
    setState(() {
      _perm = {for (final e in p.data.entries) e.key: e.value == 'true'};
      _ok[_Item.runtime] = _perm.isNotEmpty && _perm.values.every((v) => v);
      _ok[_Item.overlay] = ov.data['granted'] == 'true';
      _ok[_Item.accessibility] = ac.data['enabled'] == 'true';
      _ok[_Item.notifications] = no.data['granted'] == 'true';
    });
  }

  Future<void> _ask(_Item i) async {
    final n = ref.read(nativeGatewayProvider);
    switch (i) {
      case _Item.runtime:
        final missing = _perm.entries.where((e) => !e.value).map((e) => e.key).join(',');
        await n.execute('system', 'request_permissions', {'permissions': missing.isEmpty ? _runtime.keys.join(',') : missing});
        await Future<void>.delayed(const Duration(seconds: 1));
      case _Item.overlay:
        await n.execute('system', 'overlay_permission', {});
      case _Item.accessibility:
        await n.execute('system', 'accessibility_settings', {});
      case _Item.notifications:
        await n.execute('system', 'notification_settings', {});
    }
  }

  /// Walk to the next thing that is still missing. Android's dialogs/settings pages come back to
  /// this screen, which continues here.
  Future<void> _next() async {
    if (_busy) return;
    _busy = true;
    try {
      for (final i in _Item.values) {
        if (_ok[i] == true) continue;
        // A runtime item the user already declined in this walk is not asked twice.
        if (i == _Item.runtime && _askedRuntime) continue;
        if (i == _Item.runtime) _askedRuntime = true;
        await _ask(i);
        return;
      }
      _walking = false;
      if (mounted) setState(() {});
    } finally {
      _busy = false;
    }
  }

  bool _askedRuntime = false;

  Future<void> _finish() async {
    await ref.read(secureStoreProvider).write(setupDoneKey, '1');
    final n = ref.read(nativeGatewayProvider);
    if (_ok[_Item.overlay] == true) await n.execute('system', 'overlay_start', {});
    ref.read(overlayProvider.notifier).refresh();
    ref.read(accessibilityProvider.notifier).refresh();
    if (mounted) context.go('/terminal');
  }

  @override
  Widget build(BuildContext context) {
    final all = _ok.values.every((v) => v);
    Widget row(_Item i, IconData icon, String title, String why, {String? detail}) => Card(
      child: ListTile(
        leading: Icon(icon, color: _ok[i]! ? Colors.greenAccent : null),
        title: Text(title),
        subtitle: Text([why, if (detail != null) detail].join('\n')),
        isThreeLine: true,
        trailing: _ok[i]!
            ? const Icon(Icons.check_circle, color: Colors.greenAccent)
            : FilledButton.tonal(onPressed: () => _ask(i), child: const Text('Allow')),
      ),
    );
    final denied = _perm.entries.where((e) => !e.value).map((e) => _runtime[e.key] ?? e.key).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('SET UP ORBIVE')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Allow these once now, so nothing interrupts you later. AI requests go to the provider you choose, and nothing reaches the Orbive website unless you sign in. You can change any of this in Settings. If you decline something, Orbive asks again only when that feature is needed.',
          ),
          const SizedBox(height: 12),
          row(_Item.runtime, Icons.mic, 'Microphone, phone, calendar, notifications', 'One Android prompt set: voice, answer calls, calendar, reminders.',
              detail: denied.isEmpty || _perm.isEmpty ? null : 'Not allowed yet: ${denied.join(', ')}'),
          row(_Item.overlay, Icons.bubble_chart, 'Display over other apps', 'Shows the floating orb and pointer on top of any app.'),
          row(_Item.accessibility, Icons.touch_app, 'Accessibility', 'Lets Orbive tap, scroll and type for you. Find Orbive in the list and switch it on.'),
          row(_Item.notifications, Icons.notifications_active, 'Notification access', 'Lets Orbive read and summarise your notifications. Find Orbive and switch it on.'),
          TextButton.icon(
            onPressed: () => context.push('/phone-check'),
            icon: const Icon(Icons.phone_android),
            label: const Text('Phone check: keep Orbive running on this phone'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.done_all),
            label: Text(all ? 'All set - continue' : 'Allow everything (step by step)'),
            onPressed: all
                ? _finish
                : () {
                    _walking = true;
                    _askedRuntime = false;
                    _next();
                  },
          ),
          const SizedBox(height: 8),
          if (!all)
            TextButton(
              onPressed: _finish,
              child: const Text('Skip for now (I will be asked when needed)'),
            ),
        ],
      ),
    );
  }
}
