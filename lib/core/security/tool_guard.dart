import 'dart:async';
import 'dart:convert';

import '../../skills/models/skill.dart';
import '../execution/tool.dart';
import 'secure_store.dart' show redactSecrets;

typedef Confirm = Future<bool> Function(ToolDefinition, Map<String, dynamic>);

/// One line in the audit trail (what ran, who asked, what happened).
class AuditEntry {
  AuditEntry({
    required this.time,
    required this.tool,
    required this.source,
    required this.outcome,
    this.args = const {},
    this.approved,
    this.ms = 0,
  });
  final DateTime time;
  final String tool;
  final String source; // ai | local | remote
  final String outcome; // ok | failed:<code> | declined | blocked:<code>
  final Map<String, String> args;
  final bool? approved;
  final int ms;

  Map<String, dynamic> toJson() => {
    't': time.toIso8601String(),
    'tool': tool,
    'src': source,
    'out': outcome,
    'args': args,
    if (approved != null) 'ok': approved,
    'ms': ms,
  };

  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
    time: DateTime.tryParse('${j['t']}') ?? DateTime.now(),
    tool: '${j['tool']}',
    source: '${j['src']}',
    outcome: '${j['out']}',
    args: {
      for (final e in (j['args'] as Map? ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    approved: j['ok'] as bool?,
    ms: (j['ms'] as num?)?.toInt() ?? 0,
  );
}

abstract class AuditSink {
  Future<List<Map<String, dynamic>>> load();
  Future<void> save(List<Map<String, dynamic>> entries);
}

class AuditLog {
  AuditLog({this.sink, this.max = 500});
  final AuditSink? sink;
  final int max;
  final List<AuditEntry> _e = [];
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  Timer? _flush;

  List<AuditEntry> get entries => List.unmodifiable(_e.reversed);

  Future<void> restore() async {
    final s = sink;
    if (s == null) return;
    try {
      _e
        ..clear()
        ..addAll((await s.load()).map(AuditEntry.fromJson));
      _changes.add(null);
    } catch (_) {}
  }

  void add(AuditEntry e) {
    _e.add(e);
    while (_e.length > max) {
      _e.removeAt(0);
    }
    _changes.add(null);
    _flush?.cancel();
    _flush = Timer(
      const Duration(seconds: 2),
      () => sink?.save([for (final x in _e) x.toJson()]),
    );
  }

  Future<void> clear() async {
    _e.clear();
    _changes.add(null);
    await sink?.save(const []);
  }
}

/// What the USER has switched off. Revoking takes effect on the very next call.
class CapabilityPolicy {
  CapabilityPolicy([Set<String>? revoked]) : _revoked = {...?revoked};
  final Set<String> _revoked;
  Set<String> get revoked => {..._revoked};
  bool allowed(String? capability) =>
      capability == null || !_revoked.contains(capability);
  void set(String capability, bool allow) =>
      allow ? _revoked.remove(capability) : _revoked.add(capability);
}

/// Capabilities a tool needs, inferred from its id unless it declares one.
String? capabilityOf(ToolDefinition t) {
  if (t.capability != null) return t.capability;
  final id = t.id;
  if (id.startsWith('ui_') || id == 'app_do' || id.startsWith('app_map_')) {
    return 'accessibility';
  }
  if (id.startsWith('reflex_') && id != 'reflex_volume' && id != 'reflex_ringer') return 'accessibility';
  if (id.startsWith('notifications_')) return 'notifications';
  if (id == 'phone_dial') return 'calls';
  if (id.startsWith('screen_')) return 'screen';
  if (id.startsWith('calendar_')) return 'calendar';
  if (id.startsWith('files_')) return 'files';
  if (id.startsWith('gmail_')) return 'gmail';
  if (id == 'web_search_results' || id == 'web_fetch_page') return 'research';
  if (id.startsWith('reminder_') ||
      id.startsWith('automation_') ||
      id == 'schedule_action')
    return 'reminders';
  return null;
}

/// The single gate every tool call passes through (AI, local command, web).
/// Order: capability -> rate limit -> duplicate guard -> confirmation ->
/// execute (timeout + retry) -> audit.
class ToolGuard {
  ToolGuard({
    AuditLog? audit,
    CapabilityPolicy? policy,
    DateTime Function()? now,
    this.callsPerMinute = 20,
    this.confirmEverything,
  }) : audit = audit ?? AuditLog(),
       policy = policy ?? CapabilityPolicy(),
       _now = now ?? DateTime.now;

  /// Set while a command from the website runs, so the activity log shows who asked.
  String? origin;

  final AuditLog audit;
  final CapabilityPolicy policy;
  final DateTime Function() _now;
  final int callsPerMinute;

  /// True when the user wants a confirmation for every tap and keystroke.
  final bool Function()? confirmEverything;
  final Map<String, List<DateTime>> _calls = {};
  final Map<String, DateTime> _recentOk = {};

  static const _transient = {
    'no_input_field',
    'no_window',
    'not_found',
    'timeout',
    'tool_exception',
  };

  Future<ToolResult> run(
    ToolDefinition tool,
    Map<String, dynamic> args, {
    required String source,
    Confirm? confirm,
  }) async {
    final sw = Stopwatch()..start();
    ToolResult done(ToolResult r, String outcome, {bool? approved}) {
      audit.add(
        AuditEntry(
          time: _now(),
          tool: tool.id,
          source: origin ?? source,
          outcome: outcome,
          args: _safe(args),
          approved: approved,
          ms: sw.elapsedMilliseconds,
        ),
      );
      return r;
    }

    final cap = capabilityOf(tool);
    if (!policy.allowed(cap)) {
      return done(
        ToolResult.failure(
          'capability_revoked',
          'You switched off "$cap" for Orbive (Settings > Permission center).',
        ),
        'blocked:capability_revoked',
      );
    }

    // Per-call risk. "Confirm everything" restores the tool's own (higher) level.
    var sens = tool.sensitivityFor?.call(args) ?? tool.sensitivity;
    if (confirmEverything?.call() == true &&
        tool.sensitivity.index > sens.index) {
      sens = tool.sensitivity;
    }
    final now = _now();
    final window = _calls.putIfAbsent(tool.id, () => []);
    window.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    final limit = sens == Sensitivity.low
        ? callsPerMinute
        : (callsPerMinute ~/ 2);
    if (window.length >= limit) {
      return done(
        const ToolResult.failure(
          'rate_limited',
          'Too many calls to this action in a minute. Wait a moment.',
        ),
        'blocked:rate_limited',
      );
    }
    window.add(now);

    final key = '${tool.id}:${jsonEncode(args)}';
    if (sens != Sensitivity.low) {
      final last = _recentOk[key];
      if (last != null && now.difference(last) < tool.dedupeWindow) {
        return done(
          const ToolResult.failure(
            'duplicate_action',
            'That exact action was just completed, so I did not repeat it.',
          ),
          'blocked:duplicate_action',
        );
      }
    }

    bool? approved;
    if (sens != Sensitivity.low) {
      final ok = await (confirm?.call(tool, args) ?? Future.value(false));
      approved = ok;
      if (!ok) {
        return done(
          const ToolResult.failure(
            'user_declined',
            'The user declined this action.',
          ),
          'declined',
          approved: false,
        );
      }
    }

    ToolResult res = const ToolResult.failure('tool_exception', 'not run');
    for (var attempt = 0; attempt <= tool.retries; attempt++) {
      try {
        res = await tool.handler(args).timeout(tool.timeout);
      } on TimeoutException {
        res = const ToolResult.failure('timeout', 'The action took too long.');
      } catch (e) {
        res = ToolResult.failure('tool_exception', e.toString());
      }
      if (res.ok || !_transient.contains(res.errorCode)) break;
      if (attempt < tool.retries)
        await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    if (res.ok && sens != Sensitivity.low) _recentOk[key] = _now();
    return done(
      res,
      res.ok ? 'ok' : 'failed:${res.errorCode}',
      approved: approved,
    );
  }

  Map<String, String> _safe(Map<String, dynamic> a) => {
    for (final e in a.entries)
      e.key: () {
        final v = redactSecrets('${e.value}');
        return v.length > 60 ? '${v.substring(0, 60)}…' : v;
      }(),
  };
}
