import 'dart:convert';

import '../../core/execution/tool.dart';
import '../../core/memory/memory_store.dart';
import '../../core/providers/ai_provider.dart';
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import 'native_gateway.dart';

Map<String, dynamic> _schema(
  Map<String, dynamic> props, [
  List<String> req = const [],
]) => {'type': 'object', 'properties': props, 'required': req};

/// Returns the notifications as plain maps, newest first.
Future<List<Map<String, dynamic>>?> readNotifications(
  NativeGateway n, {
  int limit = 20,
  String? app,
}) async {
  final r = await n.execute('notification-management', 'list', {
    'limit': '$limit',
    if (app != null && app.isNotEmpty) 'app': app,
  });
  if (!r.ok) return null;
  return [
    for (final e in jsonDecode(r.data['items'] ?? '[]') as List)
      Map<String, dynamic>.from(e as Map),
  ];
}

void registerNotificationTools(ToolRegistry r, NativeGateway n) {
  r.register(
    ToolDefinition(
      id: 'notifications_read',
      description:
          'Read the most recent notifications on the phone (app, title, text, time). Optionally filter by app name.',
      sensitivity: Sensitivity.medium,
      dataClass: DataClass.notifications,
      parameters: _schema({
        'app': {
          'type': 'string',
          'description': 'Optional app name filter, e.g. WhatsApp',
        },
        'limit': {
          'type': 'integer',
          'description': 'How many (1-50, default 20)',
        },
      }),
      handler: (a) async {
        final limit = (int.tryParse('${a['limit'] ?? 20}') ?? 20).clamp(1, 50);
        final r = await n.execute('notification-management', 'list', {
          'limit': '$limit',
          if ('${a['app'] ?? ''}'.isNotEmpty) 'app': '${a['app']}',
        });
        if (!r.ok)
          return ToolResult.failure(
            r.errorCode ?? 'native_error',
            r.message ?? 'failed',
          );
        final items = jsonDecode(r.data['items'] ?? '[]') as List;
        return ToolResult.success({
          'count': items.length,
          'notifications': items,
        });
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'notifications_dismiss',
      description:
          'Dismiss one notification by its key (from notifications_read).',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'key': {'type': 'string'},
        },
        ['key'],
      ),
      handler: (a) async {
        final r = await n.execute('notification-management', 'dismiss', {
          'key': '${a['key']}',
        });
        return r.ok
            ? ToolResult.success({'dismissed': true})
            : ToolResult.failure(
                r.errorCode ?? 'native_error',
                r.message ?? 'failed',
              );
      },
    ),
  );
}

void registerMemoryTools(
  ToolRegistry r,
  MemoryStore memory,
  void Function() onChanged,
) {
  r.register(
    ToolDefinition(
      id: 'memory_remember',
      description:
          'Save one short fact the user explicitly asked you to remember.',
      sensitivity: Sensitivity.low,
      parameters: _schema(
        {
          'note': {'type': 'string'},
          'category': {
            'type': 'string',
            'enum': ['preference', 'conversation', 'task', 'workflow'],
            'description':
                'preference = how the user likes things; conversation = a fact or instruction from chat; task = unfinished work or a correction; workflow = a routine the user approved',
          },
        },
        ['note'],
      ),
      handler: (a) async {
        final err = await memory.add(
          '${a['note']}',
          category: MemoryCategory.parse(a['category']),
        );
        if (err != null) return ToolResult.failure('not_saved', err);
        onChanged();
        return ToolResult.success({'saved': true});
      },
    ),
  );
}
