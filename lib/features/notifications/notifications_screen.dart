import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';

class NotifState {
  const NotifState({
    this.granted = false,
    this.count = 0,
    this.apps = const [],
  });
  final bool granted;
  final int count;
  final List<Map<String, dynamic>> apps;
}

class NotifController extends AsyncNotifier<NotifState> {
  @override
  Future<NotifState> build() => _load();

  Future<NotifState> _load() async {
    final n = ref.read(nativeGatewayProvider);
    final s = await n.execute('system', 'notification_status');
    final a = await n.execute('system', 'notification_apps');
    final apps = [
      for (final e in jsonDecode(a.data['apps'] ?? '[]') as List)
        Map<String, dynamic>.from(e as Map),
    ];
    return NotifState(
      granted: s.data['granted'] == 'true',
      count: int.tryParse(s.data['count'] ?? '') ?? 0,
      apps: apps,
    );
  }

  Future<void> refresh() async => state = AsyncData(await _load());
  Future<void> openSettings() => ref
      .read(nativeGatewayProvider)
      .execute('system', 'notification_settings');

  Future<void> setExcluded(String pkg, bool v) async {
    await ref.read(nativeGatewayProvider).execute(
      'system',
      'notification_exclude',
      {'package': pkg, 'excluded': '$v'},
    );
    await refresh();
  }

  Future<void> clear() async {
    await ref
        .read(nativeGatewayProvider)
        .execute('system', 'notification_clear');
    await refresh();
  }
}

final notifProvider = AsyncNotifierProvider<NotifController, NotifState>(
  NotifController.new,
);

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});
  @override
  ConsumerState<NotificationsScreen> createState() => _S();
}

class _S extends ConsumerState<NotificationsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed)
      ref.read(notifProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(notifProvider).value ?? const NotifState();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('NOTIFICATIONS')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Lets Orbive read the notifications that arrive on this phone, so you can say "read my notifications". They are kept in memory only (newest 200), never written to disk, and cleared when the service restarts. Notifications are sent to an AI provider only if you ask the AI to summarise them AND that provider is allowed "notifications" data in its settings.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              st.granted
                  ? Icons.check_circle_outline
                  : Icons.radio_button_unchecked,
            ),
            title: Text(
              st.granted
                  ? 'Notification access is on'
                  : 'Notification access is off',
            ),
            subtitle: Text(
              st.granted
                  ? '${st.count} captured since the service started'
                  : 'Only you can turn it on, in Android settings. If it says "Restricted setting": Settings > Apps > Orbive > menu > Allow restricted settings.',
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: () => ref.read(notifProvider.notifier).openSettings(),
            icon: const Icon(Icons.open_in_new),
            label: Text(
              st.granted
                  ? 'Open notification access'
                  : 'Enable in Android settings',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: st.count == 0
                ? null
                : () => ref.read(notifProvider.notifier).clear(),
            icon: const Icon(Icons.clear_all),
            label: const Text('Clear captured notifications'),
          ),
          const SizedBox(height: 24),
          Text(
            'Apps Orbive must ignore',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Notifications from these apps are never stored or shown to the AI. Apps appear here once they have sent a notification.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          if (st.apps.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'No apps seen yet.',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          for (final a in st.apps)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${a['app']}'),
              subtitle: Text(
                '${a['package']}',
                style: const TextStyle(fontSize: 11),
              ),
              value: a['excluded'] == true,
              onChanged: (v) => ref
                  .read(notifProvider.notifier)
                  .setExcluded('${a['package']}', v),
            ),
        ],
      ),
    );
  }
}
