import 'dart:convert';

import '../../core/execution/tool.dart';
import '../../core/providers/ai_provider.dart';
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import 'native_gateway.dart';

Map<String, dynamic> _schema(
  Map<String, dynamic> props, [
  List<String> req = const [],
]) => {'type': 'object', 'properties': props, 'required': req};

Future<ToolResult> _native(
  NativeGateway n,
  String skill,
  String action,
  Map<String, String> p, {
  Map<String, dynamic> Function(Map<String, String>)? map,
}) async {
  final r = await n.execute(skill, action, p);
  if (!r.ok)
    return ToolResult.failure(
      r.errorCode ?? 'native_error',
      r.message ?? 'failed',
    );
  return ToolResult.success(
    map != null ? map(r.data) : Map<String, dynamic>.from(r.data),
  );
}

int? _ms(Object? v) => DateTime.tryParse('$v'.trim())?.millisecondsSinceEpoch;

const _timeHelp =
    'Local date-time in ISO 8601, e.g. 2026-03-14T18:30:00 (no timezone).';

/// Asks Android for the permissions a tool needs; the user answers the system dialog.
Future<ToolResult> _withPermission(
  NativeGateway n,
  ToolResult r,
  String code,
  List<String> perms,
) async {
  if (r.errorCode != code) return r;
  await n.execute('system', 'request_permissions', {
    'permissions': perms.join(','),
  });
  return ToolResult.failure(
    code,
    'Orbive asked Android for permission. Allow it in the dialog, then repeat the command.',
  );
}

List<dynamic> _json(String? s) =>
    jsonDecode(s == null || s.isEmpty ? '[]' : s) as List;

Map<String, dynamic> _humanEvent(Map e) {
  String t(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String();
  return {
    'id': e['id'],
    'title': e['title'],
    'start': t(e['begin'] as int),
    'end': t(e['end'] as int),
    'location': e['location'],
    'all_day': e['all_day'],
    'calendar': e['calendar'],
  };
}

void registerLifeTools(ToolRegistry r, NativeGateway n) {
  String idFor(String a, int at) =>
      'r${(a.hashCode ^ at).toUnsigned(32).toRadixString(36)}$at';

  // ---------------- reminders & scheduled actions ----------------
  r.register(
    ToolDefinition(
      id: 'reminder_create',
      description:
          'Set a reminder notification at a future time, optionally repeating daily or weekly.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'title': {'type': 'string'},
          'at': {'type': 'string', 'description': _timeHelp},
          'body': {'type': 'string'},
          'repeat': {
            'type': 'string',
            'enum': ['none', 'daily', 'weekly'],
          },
        },
        ['title', 'at'],
      ),
      handler: (a) async {
        final at = _ms(a['at']);
        if (at == null)
          return const ToolResult.failure(
            'invalid_time',
            'Could not read that time.',
          );
        final id = idFor(
          '${a['title']}',
          at,
        ); // the same reminder twice has the same id: never duplicated
        final res = await _native(n, 'reminders', 'schedule', {
          'id': id,
          'title': '${a['title']}',
          'body': '${a['body'] ?? ''}',
          'at_ms': '$at',
          'repeat': '${a['repeat'] ?? 'none'}',
        });
        if (res.ok && res.data['notifications_allowed'] == 'false') {
          await n.execute('system', 'request_permissions', {
            'permissions': 'android.permission.POST_NOTIFICATIONS',
          });
          return ToolResult.success({
            ...res.data,
            'warning':
                'Scheduled, but notifications are not allowed for Orbive yet. Allow them in the dialog or the reminder will be silent.',
          });
        }
        return res;
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'reminder_list',
      description: 'List scheduled reminders and scheduled actions.',
      parameters: _schema({}),
      handler: (_) => _native(
        n,
        'reminders',
        'list',
        {},
        map: (d) => {'items': _json(d['items'])},
      ),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'reminder_cancel',
      description:
          'Cancel a reminder or scheduled action by id (from reminder_list).',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'id': {'type': 'string'},
        },
        ['id'],
      ),
      handler: (a) => _native(n, 'reminders', 'cancel', {'id': '${a['id']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'schedule_action',
      description:
          'Schedule a command for Orbive to offer at a future time. At that time a notification appears; tapping it runs the command (with the usual confirmations). Nothing runs unattended.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'command': {
            'type': 'string',
            'description':
                'What to do, in plain words, e.g. "summarize my notifications"',
          },
          'at': {'type': 'string', 'description': _timeHelp},
          'repeat': {
            'type': 'string',
            'enum': ['none', 'daily', 'weekly'],
          },
          'title': {'type': 'string'},
        },
        ['command', 'at'],
      ),
      handler: (a) async {
        final at = _ms(a['at']);
        if (at == null)
          return const ToolResult.failure(
            'invalid_time',
            'Could not read that time.',
          );
        final id = idFor('${a['command']}', at);
        return _native(n, 'reminders', 'schedule', {
          'id': id,
          'title': '${a['title'] ?? 'Orbive: scheduled action'}',
          'body': '',
          'at_ms': '$at',
          'repeat': '${a['repeat'] ?? 'none'}',
          'command': '${a['command']}',
        });
      },
    ),
  );

  // ---------------- calendar (on-device provider) ----------------
  const calPerms = [
    'android.permission.READ_CALENDAR',
    'android.permission.WRITE_CALENDAR',
  ];
  r.register(
    ToolDefinition(
      id: 'calendar_events',
      description:
          'Read calendar events between two times (all calendars on this phone). Optional title filter.',
      dataClass: DataClass.calendar,
      parameters: _schema(
        {
          'from': {'type': 'string', 'description': _timeHelp},
          'to': {'type': 'string', 'description': _timeHelp},
          'query': {'type': 'string'},
        },
        ['from', 'to'],
      ),
      handler: (a) async {
        final f = _ms(a['from']), t = _ms(a['to']);
        if (f == null || t == null || t <= f)
          return const ToolResult.failure(
            'invalid_time',
            'from/to must be valid and to must be after from.',
          );
        final res = await _native(
          n,
          'calendar',
          'events',
          {
            'from_ms': '$f',
            'to_ms': '$t',
            if ('${a['query'] ?? ''}'.isNotEmpty) 'query': '${a['query']}',
          },
          map: (d) => {
            'count': d['count'],
            'events': [
              for (final e in _json(d['events'])) _humanEvent(e as Map),
            ],
          },
        );
        return _withPermission(n, res, 'calendar_permission_denied', calPerms);
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'calendar_find_free_time',
      description:
          'Find free slots on one day between working hours, around existing events.',
      dataClass: DataClass.calendar,
      parameters: _schema(
        {
          'date': {'type': 'string', 'description': 'YYYY-MM-DD'},
          'duration_minutes': {'type': 'integer'},
          'day_start': {
            'type': 'string',
            'description': 'HH:MM, default 09:00',
          },
          'day_end': {'type': 'string', 'description': 'HH:MM, default 18:00'},
        },
        ['date', 'duration_minutes'],
      ),
      handler: (a) async {
        final day = DateTime.tryParse('${a['date']}');
        final dur = int.tryParse('${a['duration_minutes']}') ?? 0;
        if (day == null || dur <= 0)
          return const ToolResult.failure(
            'invalid_arguments',
            'Need a valid date and duration.',
          );
        DateTime at(String hm, String def) {
          final p = (hm.isEmpty ? def : hm).split(':');
          return DateTime(
            day.year,
            day.month,
            day.day,
            int.tryParse(p[0]) ?? 9,
            int.tryParse(p.length > 1 ? p[1] : '0') ?? 0,
          );
        }

        final start = at('${a['day_start'] ?? ''}', '09:00'),
            end = at('${a['day_end'] ?? ''}', '18:00');
        final res = await _native(n, 'calendar', 'events', {
          'from_ms': '${start.millisecondsSinceEpoch}',
          'to_ms': '${end.millisecondsSinceEpoch}',
          'limit': '200',
        });
        if (!res.ok)
          return _withPermission(
            n,
            res,
            'calendar_permission_denied',
            calPerms,
          );
        final busy = [
          for (final e in _json(res.data['events']))
            (
              DateTime.fromMillisecondsSinceEpoch((e as Map)['begin'] as int),
              DateTime.fromMillisecondsSinceEpoch(e['end'] as int),
            ),
        ]..sort((x, y) => x.$1.compareTo(y.$1));
        final free = <Map<String, String>>[];
        var cur = start;
        for (final b in busy) {
          if (b.$1.difference(cur).inMinutes >= dur)
            free.add({
              'from': cur.toIso8601String(),
              'to': b.$1.toIso8601String(),
            });
          if (b.$2.isAfter(cur)) cur = b.$2;
        }
        if (end.difference(cur).inMinutes >= dur)
          free.add({
            'from': cur.toIso8601String(),
            'to': end.toIso8601String(),
          });
        return ToolResult.success({
          'busy_count': busy.length,
          'free_slots': free,
        });
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'calendar_add_event',
      description: 'Add an event directly to the phone calendar.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'title': {'type': 'string'},
          'start': {'type': 'string', 'description': _timeHelp},
          'end': {'type': 'string', 'description': _timeHelp},
          'location': {'type': 'string'},
          'description': {'type': 'string'},
        },
        ['title', 'start', 'end'],
      ),
      handler: (a) async {
        final b = _ms(a['start']), e = _ms(a['end']);
        if (b == null || e == null || e <= b)
          return const ToolResult.failure(
            'invalid_time',
            'start/end must be valid and end after start.',
          );
        final res = await _native(n, 'calendar', 'create', {
          'title': '${a['title']}',
          'begin_ms': '$b',
          'end_ms': '$e',
          'location': '${a['location'] ?? ''}',
          'description': '${a['description'] ?? ''}',
        });
        return _withPermission(n, res, 'calendar_permission_denied', calPerms);
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'calendar_update_event',
      description:
          'Change the title, time or location of an event (id from calendar_events).',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'id': {'type': 'string'},
          'title': {'type': 'string'},
          'start': {'type': 'string'},
          'end': {'type': 'string'},
          'location': {'type': 'string'},
        },
        ['id'],
      ),
      handler: (a) async {
        final res = await _native(n, 'calendar', 'update', {
          'id': '${a['id']}',
          if (a['title'] != null) 'title': '${a['title']}',
          if (_ms(a['start']) != null) 'begin_ms': '${_ms(a['start'])}',
          if (_ms(a['end']) != null) 'end_ms': '${_ms(a['end'])}',
          if (a['location'] != null) 'location': '${a['location']}',
        });
        return _withPermission(n, res, 'calendar_permission_denied', calPerms);
      },
    ),
  );
  r.register(
    ToolDefinition(
      id: 'calendar_delete_event',
      description:
          'Delete a calendar event by id. Always confirmed with the user.',
      sensitivity: Sensitivity.high,
      parameters: _schema(
        {
          'id': {'type': 'string'},
        },
        ['id'],
      ),
      handler: (a) async => _withPermission(
        n,
        await _native(n, 'calendar', 'delete', {'id': '${a['id']}'}),
        'calendar_permission_denied',
        calPerms,
      ),
    ),
  );

  // ---------------- media & maps ----------------
  r.register(
    ToolDefinition(
      id: 'media_control',
      description:
          'Control whatever media app is playing: play_pause, play, pause, next, previous.',
      parameters: _schema(
        {
          'action': {
            'type': 'string',
            'enum': ['play_pause', 'play', 'pause', 'next', 'previous'],
          },
        },
        ['action'],
      ),
      handler: (a) => _native(n, 'media', 'key', {'action': '${a['action']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'media_now_playing',
      description:
          'What is playing right now (title, artist, app). Needs Notification access.',
      parameters: _schema({}),
      handler: (_) => _native(n, 'media', 'now_playing', {}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'spotify_search',
      description:
          'Open Spotify on a search. Use ONLY when the user asks for Spotify, never for YouTube or generic music requests.',
      parameters: _schema(
        {
          'query': {'type': 'string'},
        },
        ['query'],
      ),
      handler: (a) =>
          _native(n, 'media', 'spotify_search', {'query': '${a['query']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'maps_search',
      description:
          'Show a place or search (for example "pharmacy near me") in Google Maps.',
      parameters: _schema(
        {
          'query': {'type': 'string'},
        },
        ['query'],
      ),
      handler: (a) => _native(n, 'maps', 'search', {'query': '${a['query']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'maps_directions',
      description:
          'Start turn-by-turn navigation to a destination in Google Maps.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'destination': {'type': 'string'},
          'mode': {
            'type': 'string',
            'enum': ['drive', 'walk', 'bike', 'transit'],
          },
        },
        ['destination'],
      ),
      handler: (a) => _native(n, 'maps', 'directions', {
        'destination': '${a['destination']}',
        'mode': '${a['mode'] ?? 'drive'}',
      }),
    ),
  );

  // ---------------- files (one user-picked folder) ----------------
  r.register(
    ToolDefinition(
      id: 'files_list',
      description:
          'List files and folders inside the folder the user shared with Orbive. Paths are relative to it.',
      dataClass: DataClass.files,
      parameters: _schema({
        'path': {
          'type': 'string',
          'description': 'Relative folder path, empty for the top',
        },
      }),
      handler: (a) => _native(n, 'files', 'list', {
        'path': '${a['path'] ?? ''}',
      }, map: (d) => {'count': d['count'], 'items': _json(d['items'])}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_search',
      description:
          'Search file and folder names (recursively) in the shared folder.',
      dataClass: DataClass.files,
      parameters: _schema(
        {
          'query': {'type': 'string'},
        },
        ['query'],
      ),
      handler: (a) => _native(n, 'files', 'search', {
        'query': '${a['query']}',
      }, map: (d) => {'count': d['count'], 'items': _json(d['items'])}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_read_text',
      description:
          'Read a plain-text file (txt, md, csv, json…) from the shared folder, up to about 12000 characters.',
      sensitivity: Sensitivity.medium,
      dataClass: DataClass.files,
      parameters: _schema(
        {
          'path': {'type': 'string'},
        },
        ['path'],
      ),
      handler: (a) =>
          _native(n, 'files', 'read_text', {'path': '${a['path']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_create_folder',
      description: 'Create a folder in the shared folder.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'parent': {'type': 'string'},
          'name': {'type': 'string'},
        },
        ['name'],
      ),
      handler: (a) => _native(n, 'files', 'create_folder', {
        'parent': '${a['parent'] ?? ''}',
        'name': '${a['name']}',
      }),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_create_file',
      description: 'Create a new text file with the given content.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'parent': {'type': 'string'},
          'name': {'type': 'string'},
          'content': {'type': 'string'},
        },
        ['name', 'content'],
      ),
      handler: (a) => _native(n, 'files', 'create_file', {
        'parent': '${a['parent'] ?? ''}',
        'name': '${a['name']}',
        'content': '${a['content']}',
      }),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_rename',
      description: 'Rename a file or folder.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'path': {'type': 'string'},
          'new_name': {'type': 'string'},
        },
        ['path', 'new_name'],
      ),
      handler: (a) => _native(n, 'files', 'rename', {
        'path': '${a['path']}',
        'new_name': '${a['new_name']}',
      }),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_move',
      description:
          'Move a file or folder into another folder of the shared folder.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'path': {'type': 'string'},
          'destination': {
            'type': 'string',
            'description': 'Destination folder path',
          },
        },
        ['path', 'destination'],
      ),
      handler: (a) => _native(n, 'files', 'move', {
        'path': '${a['path']}',
        'destination': '${a['destination']}',
      }),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_delete',
      description:
          'Delete a file or folder permanently. Always confirmed with the user.',
      sensitivity: Sensitivity.high,
      parameters: _schema(
        {
          'path': {'type': 'string'},
        },
        ['path'],
      ),
      handler: (a) => _native(n, 'files', 'delete', {'path': '${a['path']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_open',
      description: 'Open a file in the app that handles it.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'path': {'type': 'string'},
        },
        ['path'],
      ),
      handler: (a) => _native(n, 'files', 'open', {'path': '${a['path']}'}),
    ),
  );
  r.register(
    ToolDefinition(
      id: 'files_share',
      description:
          'Open the Android share sheet for a file. The user chooses where it goes.',
      sensitivity: Sensitivity.medium,
      parameters: _schema(
        {
          'path': {'type': 'string'},
        },
        ['path'],
      ),
      handler: (a) => _native(n, 'files', 'share', {'path': '${a['path']}'}),
    ),
  );
}
