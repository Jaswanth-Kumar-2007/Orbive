import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/agent/agent_engine.dart';
import 'package:orbit/core/execution/tool.dart';
import 'package:orbit/core/memory/memory_store.dart';
import 'package:orbit/core/providers/ai_provider.dart';
import 'package:orbit/core/providers/provider_router.dart';
import 'package:orbit/core/security/secure_store.dart';
import 'package:orbit/core/security/tool_registry.dart';
import 'package:orbit/core/storage/conversation_store.dart';
import 'package:orbit/features/command_terminal/term_items.dart';
import 'package:orbit/skills/registry/skill_registry.dart';
import 'package:orbit/skills/validator/skill_validator.dart';

import 'core_test.dart';

class _Mem implements SecureStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String k) async => m[k];
  @override
  Future<void> write(String k, String v) async => m[k] = v;
  @override
  Future<void> delete(String k) async => m.remove(k);
}

/// Records what the router was asked for.
class _Spy extends ScriptedProvider {
  _Spy(super.id, super.script);
  final prompts = <String?>[];
  @override
  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  }) {
    prompts.add(systemPrompt);
    return super.generate(
      messages: messages,
      systemPrompt: systemPrompt,
      tools: tools,
    );
  }
}

void main() {
  group('conversation store', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('orbit_conv'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('round-trips every item type, newest first', () async {
      final repo = FileConversationRepository(dir);
      await repo.save(
        Conversation(
          id: 'a1',
          title: 'First',
          updatedAt: DateTime(2026, 1, 1),
          items: [
            const UserItem('open x'),
            const ToolItem('app_open', {
              'package_name': 'a.b',
            }, result: ToolResult.success({'opened': 'X'})),
            const ToolItem(
              'app_open',
              {},
              result: ToolResult.failure('not_found', 'nope'),
            ),
            const AssistantItem('boom', isError: true),
          ],
        ),
      );
      await repo.save(
        Conversation(
          id: 'b2',
          title: 'Second',
          updatedAt: DateTime(2026, 2, 1),
          items: const [UserItem('hi')],
        ),
      );
      final list = await repo.list();
      expect(list.map((c) => c.id), ['b2', 'a1']);
      final a = (await repo.load('a1'))!;
      expect(a.items, hasLength(4));
      expect((a.items[1] as ToolItem).result!.ok, isTrue);
      expect((a.items[2] as ToolItem).result!.errorCode, 'not_found');
      expect((a.items[3] as AssistantItem).isError, isTrue);
    });

    test(
      'corrupt files are skipped, delete works, ids cannot escape the folder',
      () async {
        final repo = FileConversationRepository(dir);
        File('${dir.path}/bad.json').writeAsStringSync('{not json');
        await repo.save(
          Conversation(
            id: '../../evil',
            title: 't',
            updatedAt: DateTime.now(),
            items: const [],
          ),
        );
        expect(await repo.list(), hasLength(1));
        expect(
          dir.parent.listSync().whereType<File>().where(
            (f) => f.path.contains('evil'),
          ),
          isEmpty,
        );
        await repo.delete('../../evil');
        expect(await repo.list(), isEmpty);
      },
    );

    test('titles are shortened', () {
      expect(Conversation.titleFrom('  hello   world '), 'hello world');
      expect(Conversation.titleFrom('x' * 100).length, 41);
    });
  });

  group('memory', () {
    test('stores notes, de-duplicates, removes', () async {
      final m = MemoryStore(_Mem());
      expect(await m.add('My sister is Asha'), isNull);
      expect(await m.add('My sister is Asha'), isNull);
      expect(await m.all(), ['My sister is Asha']);
      await m.remove('My sister is Asha');
      expect(await m.all(), isEmpty);
    });
    test('refuses secrets, empty and oversized notes', () async {
      final m = MemoryStore(_Mem());
      expect(
        await m.add('my key is AIzaSyA1234567890abcdefghijklmnop'),
        isNotNull,
      );
      expect(await m.add('password is hunter2'), isNotNull);
      expect(await m.add('card 4111111111111111'), isNotNull);
      expect(await m.add('   '), isNotNull);
      expect(await m.add('x' * 301), isNotNull);
      expect(await m.all(), isEmpty);
    });
  });

  group('privacy gate + memory prompt', () {
    ToolRegistry reg() => registryWith([
      ToolDefinition(
        id: 'notifications_read',
        description: 'read',
        parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        dataClass: DataClass.notifications,
        handler: (_) async => const ToolResult.success({'count': 1}),
      ),
    ]);

    AgentEngine engine(
      ToolRegistry t,
      ProviderRouter r, {
      String Function()? memory,
    }) {
      final s = SkillRegistry(SkillValidator(t))
        ..register(skillMd(tools: '[notifications_read]'));
      return AgentEngine(
        router: r,
        tools: t,
        skills: s,
        confirm: (_, _) async => true,
        memory: memory,
      );
    }

    test(
      'after a notifications read, a provider not allowed that data is skipped',
      () async {
        final t = reg();
        final blocked = _Spy('blocked', [
          const AiResponse(toolCalls: [ToolCall('notifications_read', {})]),
          const AiResponse(text: 'should never be reached with private data'),
        ]);
        final allowed = _Spy('allowed', [const AiResponse(text: 'summary')]);
        // Only "allowed" may see notifications.
        final router = ProviderRouter(
          [blocked, allowed],
          allowedData: {
            'blocked': <DataClass>{},
            'allowed': {DataClass.notifications},
          },
        );
        final ev = await engine(
          t,
          router,
        ).run('what are my notifications', [], CancelToken()).toList();
        expect(
          blocked.calls,
          1,
          reason: 'the first request had no private data yet',
        );
        expect(
          allowed.calls,
          1,
          reason:
              'the follow-up with notification text must go to the allowed provider',
        );
        expect((ev.last as AgentFinal).text, 'summary');
      },
    );

    test(
      'when nobody is allowed, the request fails with a clear message instead of leaking',
      () async {
        final t = reg();
        final only = _Spy('only', [
          const AiResponse(toolCalls: [ToolCall('notifications_read', {})]),
          const AiResponse(text: 'leaked'),
        ]);
        final router = ProviderRouter(
          [only],
          allowedData: {'only': <DataClass>{}},
        );
        final ev = await engine(t, router).run('x', [], CancelToken()).toList();
        expect(only.calls, 1);
        expect(ev.last, isA<AgentFailed>());
        expect((ev.last as AgentFailed).message, contains('notifications'));
      },
    );

    test('memory notes are added to the system prompt', () async {
      final t = reg();
      final p = _Spy('p', [const AiResponse(text: 'ok')]);
      await engine(
        t,
        ProviderRouter([p]),
        memory: () => '- My sister is Asha',
      ).run('hi', [], CancelToken()).toList();
      expect(p.prompts.single, contains('My sister is Asha'));
    });
  });
}
