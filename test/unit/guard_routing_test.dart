import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/agent/task_kind.dart';
import 'package:orbit/core/execution/tool.dart';
import 'package:orbit/core/security/tool_guard.dart';
import 'package:orbit/skills/models/skill.dart';

ToolDefinition tool(
  String id, {
  Sensitivity s = Sensitivity.low,
  int retries = 0,
  Future<ToolResult> Function(Map<String, dynamic>)? h,
  Duration? timeout,
}) => ToolDefinition(
  id: id,
  description: id,
  parameters: {'type': 'object', 'properties': <String, dynamic>{}},
  sensitivity: s,
  retries: retries,
  timeout: timeout ?? const Duration(seconds: 5),
  handler: h ?? (_) async => const ToolResult.success({}),
);

void main() {
  test(
    'revoking a capability blocks the next call immediately and is audited',
    () async {
      final g = ToolGuard();
      final t = tool('ui_click');
      expect((await g.run(t, {}, source: 'ai')).ok, isTrue);
      g.policy.set('accessibility', false);
      final r = await g.run(t, {}, source: 'ai');
      expect(r.errorCode, 'capability_revoked');
      expect(g.audit.entries.first.outcome, 'blocked:capability_revoked');
    },
  );

  test(
    'identical medium-risk action inside the window is not repeated',
    () async {
      var n = 0;
      final g = ToolGuard();
      final t = tool(
        'phone_dial',
        s: Sensitivity.medium,
        h: (_) async {
          n++;
          return const ToolResult.success({});
        },
      );
      Future<bool> yes(ToolDefinition _, Map<String, dynamic> __) async => true;
      expect(
        (await g.run(t, {'number': '1'}, source: 'ai', confirm: yes)).ok,
        isTrue,
      );
      expect(
        (await g.run(t, {'number': '1'}, source: 'ai', confirm: yes)).errorCode,
        'duplicate_action',
      );
      expect(
        (await g.run(t, {'number': '2'}, source: 'ai', confirm: yes)).ok,
        isTrue,
      );
      expect(n, 2);
    },
  );

  test('declined and unconfirmed medium actions never run', () async {
    var ran = false;
    final g = ToolGuard();
    final t = tool(
      'x',
      s: Sensitivity.medium,
      h: (_) async {
        ran = true;
        return const ToolResult.success({});
      },
    );
    expect(
      (await g.run(t, {}, source: 'local')).errorCode,
      'user_declined',
    ); // no confirm handler
    expect(
      (await g.run(
        t,
        {'a': 1},
        source: 'ai',
        confirm: (_, __) async => false,
      )).errorCode,
      'user_declined',
    );
    expect(ran, isFalse);
  });

  test('rate limit stops runaway loops', () async {
    final g = ToolGuard(callsPerMinute: 3);
    final t = tool('app_list');
    for (var i = 0; i < 3; i++) {
      expect((await g.run(t, {}, source: 'ai')).ok, isTrue);
    }
    expect((await g.run(t, {}, source: 'ai')).errorCode, 'rate_limited');
  });

  test(
    'transient failures are retried per the tool contract; timeouts reported',
    () async {
      var n = 0;
      final g = ToolGuard();
      final flaky = tool(
        'ui_type',
        retries: 2,
        h: (_) async => ++n < 3
            ? const ToolResult.failure('no_input_field', 'x')
            : const ToolResult.success({}),
      );
      expect((await g.run(flaky, {}, source: 'ai')).ok, isTrue);
      expect(n, 3);
      final slow = tool(
        'slow',
        timeout: const Duration(milliseconds: 20),
        h: (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return const ToolResult.success({});
        },
      );
      expect((await g.run(slow, {}, source: 'ai')).errorCode, 'timeout');
    },
  );

  test('audit masks secrets and shortens long values', () async {
    final g = ToolGuard();
    await g.run(tool('ui_type'), {
      'text': 'key AIzaSyA1234567890abcdefghijklmnopqrstuv ${'x' * 200}',
    }, source: 'ai');
    final v = g.audit.entries.first.args['text']!;
    expect(v.contains('AIzaSyA1234567890'), isFalse);
    expect(v.length, lessThan(70));
  });

  group('task classification', () {
    test('kinds', () {
      expect(classifyTask('open whatsapp'), TaskKind.quick);
      expect(classifyTask('summarize my messages'), TaskKind.summarize);
      expect(
        classifyTask('research flutter agent frameworks'),
        TaskKind.research,
      );
      expect(
        classifyTask(
          'check my calendar and then remind me before each meeting and then text asha',
        ),
        TaskKind.planning,
      );
      expect(
        classifyTask('what is a good way to learn kotlin this month'),
        TaskKind.general,
      );
    });
  });
}
