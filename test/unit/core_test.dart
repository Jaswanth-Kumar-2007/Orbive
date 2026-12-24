import 'dart:io';

import 'package:dio/dio.dart' hide CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/agent/agent_engine.dart';
import 'package:orbit/core/execution/tool.dart';
import 'package:orbit/core/providers/ai_provider.dart';
import 'package:orbit/core/providers/gemini_provider.dart';
import 'package:orbit/core/providers/provider_router.dart';
import 'package:orbit/core/security/secure_store.dart';
import 'package:orbit/core/security/tool_registry.dart';
import 'package:orbit/skills/loader/skill_parser.dart';
import 'package:orbit/skills/models/skill.dart';
import 'package:orbit/skills/registry/skill_registry.dart';
import 'package:orbit/skills/validator/skill_validator.dart';

/// Scripted provider used only in tests.
class ScriptedProvider implements AiProvider {
  ScriptedProvider(this.id, this.script);
  @override
  final String id;
  final List<Object> script; // AiResponse or AiException
  int calls = 0;
  @override
  String get displayName => id;
  @override
  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  }) async {
    final next = script[calls < script.length ? calls : script.length - 1];
    calls++;
    if (next is AiException) throw next;
    return next as AiResponse;
  }

  @override
  Future<void> testConnection() async {}
  @override
  Future<List<String>> listModels() async => const [];
}

String skillMd({
  String name = 'demo',
  String tools = '[app_open]',
  String body = 'Do things.',
  String requires = '[]',
}) =>
    '''---
name: $name
version: 1.0.0
author: test
description: Demo skill.
platforms: [android]
tools: $tools
requires: $requires
---
$body
''';

ToolRegistry registryWith(List<ToolDefinition> defs) {
  final r = ToolRegistry();
  defs.forEach(r.register);
  return r;
}

ToolDefinition tool(
  String id,
  ToolHandler h, {
  Sensitivity s = Sensitivity.low,
  List<String> req = const [],
}) => ToolDefinition(
  id: id,
  description: id,
  parameters: {
    'type': 'object',
    'properties': {
      for (final r in req) r: {'type': 'string'},
    },
    'required': req,
  },
  handler: h,
  sensitivity: s,
);

void main() {
  group('skill parser/validator/registry', () {
    final tools = registryWith([
      tool('app_open', (_) async => const ToolResult.success({})),
    ]);
    test('parses the bundled phone-control skill', () {
      final s = const SkillParser().parse(
        File('skills/phone-control/SKILL.md').readAsStringSync(),
      );
      expect(s.name, 'phone-control');
      expect(s.tools, ['app_list', 'app_open']);
    });
    test('rejects missing frontmatter', () {
      expect(
        () => const SkillParser().parse('# hi'),
        throwsA(isA<SkillParseException>()),
      );
    });
    test('unregistered tool makes skill non-functional and not enableable', () {
      final reg = SkillRegistry(SkillValidator(tools));
      final e = reg.register(skillMd(tools: '[nope]'));
      expect(e.status, SkillStatus.nonFunctional);
      expect(e.enabled, isFalse);
      expect(reg.setEnabled('demo', true), isFalse);
      expect(reg.activeToolIds, isEmpty);
    });
    test('API keys inside a skill are rejected', () {
      final reg = SkillRegistry(SkillValidator(tools));
      final e = reg.register(
        skillMd(body: 'key AIzaSyA1234567890123456789012345678901'),
      );
      expect(e.status, SkillStatus.nonFunctional);
    });
    test('missing dependency flagged; disable removes tools', () {
      final reg = SkillRegistry(SkillValidator(tools));
      expect(
        reg.register(skillMd(requires: '[ghost]')).status,
        SkillStatus.nonFunctional,
      );
      reg.register(skillMd(name: 'ok'));
      expect(reg.activeToolIds, {'app_open'});
      reg.setEnabled('ok', false);
      expect(reg.activeToolIds, isEmpty);
    });
  });

  group('provider router', () {
    const ok = AiResponse(text: 'hi');
    Future<void> noSleep(Duration _) async {}
    test('auth error parks provider and falls back without retry', () async {
      final a = ScriptedProvider('a', [AiException(AiFailureKind.auth, 'bad')]);
      final b = ScriptedProvider('b', [ok]);
      final r = ProviderRouter([a, b], sleep: noSleep);
      expect((await r.generate(messages: const [])).text, 'hi');
      expect(a.calls, 1);
      await r.generate(messages: const []);
      expect(a.calls, 1, reason: 'parked after auth failure');
    });
    test('rate limit retries once then falls back', () async {
      final a = ScriptedProvider('a', [
        AiException(AiFailureKind.rateLimit, 'slow'),
      ]);
      final b = ScriptedProvider('b', [ok]);
      await ProviderRouter(
        [a, b],
        sleep: noSleep,
        maxRetries: 1,
      ).generate(messages: const []);
      expect(a.calls, 2);
      expect(b.calls, 1);
    });
    test('badRequest does not fall back', () async {
      final a = ScriptedProvider('a', [
        AiException(AiFailureKind.badRequest, 'x'),
      ]);
      final b = ScriptedProvider('b', [ok]);
      await expectLater(
        ProviderRouter([a, b], sleep: noSleep).generate(messages: const []),
        throwsA(isA<AiException>()),
      );
      expect(b.calls, 0);
    });
    test('fallback never receives private data it was not allowed', () async {
      final a = ScriptedProvider('a', [
        AiException(AiFailureKind.server, 'down'),
      ]);
      final b = ScriptedProvider('b', [ok]);
      final r = ProviderRouter(
        [a, b],
        allowedData: {
          'a': {DataClass.notifications},
        },
        sleep: noSleep,
      );
      await expectLater(
        r.generate(messages: const [], dataClasses: {DataClass.notifications}),
        throwsA(isA<AiException>()),
      );
      expect(b.calls, 0);
      expect(r.notices.any((n) => n.contains('not allowed')), isTrue);
    });
  });

  group('gemini mapping', () {
    DioException http(int code, String msg) => DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: RequestOptions(),
        statusCode: code,
        data: {
          'error': {'message': msg},
        },
      ),
    );
    test('classifies errors', () {
      expect(
        GeminiProvider.classify(http(400, 'API key not valid')).kind,
        AiFailureKind.auth,
      );
      expect(
        GeminiProvider.classify(http(403, 'denied')).kind,
        AiFailureKind.auth,
      );
      expect(
        GeminiProvider.classify(
          http(429, 'Resource has been exhausted (e.g. check quota).'),
        ).kind,
        AiFailureKind.quota,
      );
      expect(
        GeminiProvider.classify(http(503, 'busy')).kind,
        AiFailureKind.server,
      );
      expect(
        GeminiProvider.classify(
          DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.receiveTimeout,
          ),
        ).kind,
        AiFailureKind.timeout,
      );
    });
    test('parses function calls and keeps raw content', () {
      final r = GeminiProvider.parseResponse({
        'candidates': [
          {
            'content': {
              'role': 'model',
              'parts': [
                {
                  'functionCall': {
                    'name': 'app_open',
                    'args': {'package_name': 'a.b'},
                  },
                  'thoughtSignature': 'sig',
                },
              ],
            },
          },
        ],
      });
      expect(r.toolCalls.single.name, 'app_open');
      expect((r.raw!['parts'] as List).first['thoughtSignature'], 'sig');
    });
  });

  group('agent engine', () {
    SkillRegistry skillsFor(ToolRegistry t) {
      final s = SkillRegistry(SkillValidator(t))
        ..register(skillMd(tools: '[app_open]'));
      return s;
    }

    Future<List<AgentEvent>> run(AgentEngine e, [CancelToken? c]) =>
        e.run('open x', [], c ?? CancelToken()).toList();

    test('executes tool then reports final text', () async {
      var opened = '';
      final t = registryWith([
        tool('app_open', (a) async {
          opened = a['package_name'];
          return const ToolResult.success({'opened': 'X'});
        }, req: ['package_name']),
      ]);
      final p = ScriptedProvider('p', [
        const AiResponse(
          toolCalls: [
            ToolCall('app_open', {'package_name': 'a.b'}),
          ],
        ),
        const AiResponse(text: 'Opened X'),
      ]);
      final ev = await run(
        AgentEngine(
          router: ProviderRouter([p]),
          tools: t,
          skills: skillsFor(t),
          confirm: (_, _) async => true,
        ),
      );
      expect(opened, 'a.b');
      expect(ev.last, isA<AgentFinal>());
    });
    test('tool not exposed by an enabled skill is refused', () async {
      var ran = false;
      final t = registryWith([
        tool('app_open', (_) async => const ToolResult.success({})),
        tool('secret', (_) async {
          ran = true;
          return const ToolResult.success({});
        }),
      ]);
      final p = ScriptedProvider('p', [
        const AiResponse(toolCalls: [ToolCall('secret', {})]),
        const AiResponse(text: 'x'),
      ]);
      final ev = await run(
        AgentEngine(
          router: ProviderRouter([p]),
          tools: t,
          skills: skillsFor(t),
          confirm: (_, _) async => true,
        ),
      );
      expect(ran, isFalse);
      expect(
        (ev.whereType<ToolFinished>().single.result.errorCode),
        'tool_not_allowed',
      );
    });
    test('missing required arg is rejected before the handler', () async {
      var ran = false;
      final t = registryWith([
        tool('app_open', (_) async {
          ran = true;
          return const ToolResult.success({});
        }, req: ['package_name']),
      ]);
      final p = ScriptedProvider('p', [
        const AiResponse(toolCalls: [ToolCall('app_open', {})]),
        const AiResponse(text: 'x'),
      ]);
      final ev = await run(
        AgentEngine(
          router: ProviderRouter([p]),
          tools: t,
          skills: skillsFor(t),
          confirm: (_, _) async => true,
        ),
      );
      expect(ran, isFalse);
      expect(
        ev.whereType<ToolFinished>().single.result.errorCode,
        'invalid_arguments',
      );
    });
    test('sensitive tool needs confirmation; decline blocks it', () async {
      var ran = false;
      final t = registryWith([
        tool('app_open', (_) async {
          ran = true;
          return const ToolResult.success({});
        }, s: Sensitivity.high),
      ]);
      final p = ScriptedProvider('p', [
        const AiResponse(toolCalls: [ToolCall('app_open', {})]),
        const AiResponse(text: 'x'),
      ]);
      final ev = await run(
        AgentEngine(
          router: ProviderRouter([p]),
          tools: t,
          skills: skillsFor(t),
          confirm: (_, _) async => false,
        ),
      );
      expect(ran, isFalse);
      expect(
        ev.whereType<ToolFinished>().single.result.errorCode,
        'user_declined',
      );
    });
    test('cancel stops the loop', () async {
      final t = registryWith([
        tool('app_open', (_) async => const ToolResult.success({})),
      ]);
      final p = ScriptedProvider('p', [const AiResponse(text: 'x')]);
      final c = CancelToken()..cancel();
      final ev = await run(
        AgentEngine(
          router: ProviderRouter([p]),
          tools: t,
          skills: skillsFor(t),
          confirm: (_, _) async => true,
        ),
        c,
      );
      expect(ev.single, isA<AgentCancelled>());
    });
  });

  test('redaction masks key-shaped strings', () {
    expect(
      redactSecrets('k=AIzaSyA1234567890123456789012345678901'),
      isNot(contains('1234567890')),
    );
  });
}
