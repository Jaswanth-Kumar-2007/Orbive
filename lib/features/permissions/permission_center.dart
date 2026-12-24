import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../app_state.dart';
import '../../core/security/tool_guard.dart';
import '../appmap/app_map_card.dart';
import '../notifications/notifications_screen.dart';
import '../live_agent/screen_share.dart';
import '../settings/accessibility_controller.dart';
import '../settings/overlay_controller.dart';

/// One place to see every sensitive capability: what Android allows (system
/// side) and whether YOU let Orbive use it (Orbive side). Both must be on.
final _callPerms = FutureProvider.autoDispose<Map<String, bool>>((ref) async {
  const ps = ['android.permission.ANSWER_PHONE_CALLS', 'android.permission.READ_PHONE_STATE', 'android.permission.READ_CALL_LOG'];
  final r = await ref.read(nativeGatewayProvider).execute('system', 'permission_status', {'permissions': ps.join(',')});
  return {for (final p in ps) p: r.data[p] == 'true'};
});

class PermissionCenterScreen extends ConsumerWidget {
  const PermissionCenterScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final revoked = ref.watch(capabilityProvider);
    final a11y = ref.watch(accessibilityProvider).value ?? false;
    final notif = ref.watch(notifProvider).value;
    final calls = ref.watch(_callPerms).value;
    final overlay = ref.watch(overlayProvider).value;
    final folder = ref.watch(_filesStatus).value;
    final share = ref.watch(screenShareProvider);
    final cs = Theme.of(context).colorScheme;
    final n = ref.read(nativeGatewayProvider);

    final rows = <_Cap>[
      _Cap(
        'accessibility',
        Icons.keyboard_alt_outlined,
        'Type, tap and read other apps',
        'Used by: ui_type, ui_click, ui_read, scroll, back/home',
        a11y,
        'Accessibility service',
        () => n.execute('system', 'accessibility_settings'),
      ),
      _Cap(
        'notifications',
        Icons.notifications_none,
        'Read and dismiss notifications',
        'Used by: notifications_read, notifications_dismiss',
        notif?.granted ?? false,
        'Notification access',
        () => n.execute('system', 'notification_settings'),
      ),
      _Cap(
        'calls',
        Icons.call_outlined,
        'Start phone calls (opens the dialer)',
        'Used by: phone_dial. Auto-answer is set up in AI call assistant.',
        true,
        null,
        null,
      ),
      _Cap(
        'screen',
        Icons.screen_share_outlined,
        'See the screen during a Live session',
        'Used by: screen_look. Needs your yes in Android\'s own dialog each session; a notification stays on while sharing.',
        share,
        share ? 'Screen sharing is ON' : 'Screen sharing is off',
        () => share
            ? ref.read(screenShareProvider.notifier).stop()
            : ref.read(screenShareProvider.notifier).start(),
      ),
      _Cap(
        'calendar',
        Icons.event_outlined,
        'Read and change calendar events',
        'Used by: calendar_events, calendar_add_event, calendar_update_event, calendar_delete_event',
        true,
        null,
        null,
      ),
      _Cap(
        'files',
        Icons.folder_outlined,
        'Files in one folder you choose',
        'Used by: files_list, files_read_text, files_create_file, files_move, files_delete…',
        folder?['granted'] == 'true',
        folder?['granted'] == 'true'
            ? 'Shared folder: ${folder?['name']}'
            : 'Shared folder (none chosen)',
        () async {
          await n.execute('system', 'files_pick_folder');
          await Future<void>.delayed(const Duration(seconds: 4));
          ref.invalidate(_filesStatus);
        },
      ),
      _Cap(
        'reminders',
        Icons.alarm,
        'Reminders and scheduled actions',
        'Used by: reminder_create, schedule_action. Scheduled actions only notify you; they never run on their own.',
        true,
        null,
        null,
      ),
      _Cap(
        'research',
        Icons.travel_explore,
        'Search and read public web pages',
        'Used by: web_search_results, web_fetch_page. Page text is treated as untrusted.',
        true,
        null,
        null,
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('PERMISSION CENTER')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Two switches protect every sensitive ability. Android\'s switch (only you can change it) and Orbive\'s switch below. Turning Orbive\'s switch off blocks the AI, typed commands and web commands immediately.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          for (final r in rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(r.icon),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            r.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Switch(
                          value: !revoked.contains(r.id),
                          onChanged: (v) => ref
                              .read(capabilityProvider.notifier)
                              .setAllowed(r.id, v),
                        ),
                      ],
                    ),
                    Text(
                      r.sub,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    if (r.systemLabel != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            r.systemOn
                                ? Icons.check_circle_outline
                                : Icons.radio_button_unchecked,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${r.systemLabel}: ${r.systemOn ? 'on' : 'off in Android'}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          if (r.open != null)
                            TextButton(
                              onPressed: r.open,
                              child: const Text('Open'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          const AppMapCard(),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Android-only permissions',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  _line(
                    Icons.bubble_chart_outlined,
                    'Floating orb (display over apps)',
                    overlay?.granted ?? false,
                  ),
                  _line(
                    Icons.phone_in_talk_outlined,
                    'Answer calls (auto-answer rules)',
                    calls?['android.permission.ANSWER_PHONE_CALLS'] ?? false,
                  ),
                  _line(
                    Icons.call_outlined,
                    'Read phone state',
                    calls?['android.permission.READ_PHONE_STATE'] ?? false,
                  ),
                  _line(
                    Icons.history,
                    'Caller number (call log)',
                    calls?['android.permission.READ_CALL_LOG'] ?? false,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Change these in Settings > AI call assistant and the floating-orb switch. Orbive can never grant them to itself.',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Activity log',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => ref.read(toolGuardProvider).audit.clear(),
                child: const Text('Clear'),
              ),
            ],
          ),
          Text(
            'Every action Orbive ran or blocked, who asked (AI, typed, web) and whether you approved. Stored on this phone only. Typed text is shortened and secrets are masked.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          const _AuditList(),
        ],
      ),
    );
  }

  Widget _line(IconData i, String t, bool on) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(i, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(t)),
        Icon(
          on ? Icons.check_circle_outline : Icons.radio_button_unchecked,
          size: 18,
        ),
      ],
    ),
  );
}

class _Cap {
  _Cap(
    this.id,
    this.icon,
    this.title,
    this.sub,
    this.systemOn,
    this.systemLabel,
    this.open,
  );
  final String id, title, sub;
  final IconData icon;
  final bool systemOn;
  final String? systemLabel;
  final VoidCallback? open;
}

class _AuditList extends ConsumerStatefulWidget {
  const _AuditList();
  @override
  ConsumerState<_AuditList> createState() => _AuditListState();
}

class _AuditListState extends ConsumerState<_AuditList> {
  @override
  Widget build(BuildContext context) {
    final audit = ref.watch(toolGuardProvider).audit;
    return StreamBuilder<void>(
      stream: audit.changes,
      builder: (_, _) {
        final items = audit.entries.take(100).toList();
        if (items.isEmpty)
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Nothing yet.'),
          );
        return Column(
          children: [
            for (final e in items)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(_icon(e), size: 20),
                title: Text(e.tool),
                subtitle: Text('${_hm(e.time)} · ${e.source} · ${e.outcome}'),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(e.tool),
                    content: Text(
                      'When: ${e.time}\nAsked by: ${e.source}\nResult: ${e.outcome}\nApproved: ${e.approved ?? 'not needed'}\nTook: ${e.ms} ms\n\nArguments:\n${e.args.isEmpty ? '(none)' : e.args.entries.map((x) => '${x.key}: ${x.value}').join('\n')}',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  IconData _icon(AuditEntry e) => e.outcome == 'ok'
      ? Icons.check_circle_outline
      : (e.outcome == 'declined'
            ? Icons.back_hand_outlined
            : (e.outcome.startsWith('blocked')
                  ? Icons.block
                  : Icons.error_outline));
  String _hm(DateTime t) =>
      '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

final _filesStatus = FutureProvider.autoDispose<Map<String, String>>((
  ref,
) async {
  final r = await ref.read(nativeGatewayProvider).execute('files', 'status');
  return r.data;
});


