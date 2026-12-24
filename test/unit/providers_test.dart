import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' hide CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/providers/ai_provider.dart';
import 'package:orbit/core/providers/anthropic_provider.dart';
import 'package:orbit/core/providers/http_errors.dart';
import 'package:orbit/core/providers/openai_compat_provider.dart';
import 'package:orbit/core/providers/provider_config.dart';
import 'package:orbit/core/providers/provider_factory.dart';
import 'package:orbit/core/providers/provider_router.dart';

/// Records requests and returns canned responses. Test-only.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;
  final List<RequestOptions> seen = [];
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async {
    seen.add(o);
    return respond(o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(int code, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  code,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

DioException httpErr(int code, Object body) => DioException(
  requestOptions: RequestOptions(),
  type: DioExceptionType.badResponse,
  response: Response(
    requestOptions: RequestOptions(),
    statusCode: code,
    data: body,
  ),
);

class Scripted implements AiProvider {
  Scripted(this.id, this.script);
  @override
  final String id;
  final List<Object> script;
  int calls = 0;
  @override
  String get displayName => id;
  @override
  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  }) async {
    final n = script[calls < script.length ? calls : script.length - 1];
    calls++;
    if (n is AiException) throw n;
    return n as AiResponse;
  }

  @override
  Future<void> testConnection() async {}
  @override
  Future<List<String>> listModels() async => const [];
}

void main() {
  const spec = ToolSpec('app_open', 'Open', {
    'type': 'object',
    'properties': {
      'package_name': {'type': 'string'},
    },
    'required': ['package_name'],
  });
  final history = [
    const ChatMessage.user('open whatsapp'),
    const ChatMessage.model(
      '',
      toolCalls: [
        ToolCall('app_open', {'package_name': 'com.whatsapp'}, id: 'c1'),
        ToolCall('app_list', {}, id: 'c2'),
      ],
    ),
    const ChatMessage.tool('app_open', {'ok': true}, toolCallId: 'c1'),
    const ChatMessage.tool('app_list', {'ok': true}, toolCallId: 'c2'),
  ];

  group('OpenAI-compatible', () {
    test('encodes tools, tool_calls and tool results with ids', () {
      final r = OpenAiCompatProvider.encodeRequest(
        model: 'm',
        messages: history,
        systemPrompt: 'sys',
        tools: [spec],
      );
      final msgs = r['messages'] as List;
      expect(msgs.first, {'role': 'system', 'content': 'sys'});
      final assistant = msgs[2] as Map;
      expect((assistant['tool_calls'] as List).map((c) => c['id']), [
        'c1',
        'c2',
      ]);
      expect((msgs[3] as Map)['tool_call_id'], 'c1');
      expect((r['tools'] as List).single['function']['name'], 'app_open');
    });
    test('parses tool calls with JSON-string arguments and usage', () {
      final r = OpenAiCompatProvider.parseResponse({
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': null,
              'tool_calls': [
                {
                  'id': 'x',
                  'type': 'function',
                  'function': {
                    'name': 'app_open',
                    'arguments': '{"package_name":"a.b"}',
                  },
                },
              ],
            },
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 3},
      });
      expect(r.toolCalls.single.args['package_name'], 'a.b');
      expect(r.toolCalls.single.id, 'x');
      expect((r.inputTokens, r.outputTokens), (10, 3));
    });
    test('malformed arguments do not crash', () {
      final r = OpenAiCompatProvider.parseResponse({
        'choices': [
          {
            'message': {
              'content': '',
              'tool_calls': [
                {
                  'id': 'x',
                  'function': {'name': 'app_open', 'arguments': '{oops'},
                },
              ],
            },
          },
        ],
      });
      expect(r.toolCalls.single.args, isEmpty);
    });
    test('raw from another provider is NOT replayed after fallback', () {
      final msgs = [
        const ChatMessage.user('hi'),
        const ChatMessage.model(
          'hello',
          raw: {'role': 'model', 'parts': []},
          rawFrom: 'gemini',
        ),
      ];
      final r = OpenAiCompatProvider.encodeRequest(
        model: 'm',
        messages: msgs,
        providerId: 'openai',
      );
      expect((r['messages'] as List)[1], {
        'role': 'assistant',
        'content': 'hello',
      });
    });
    test('sends bearer key to the configured base URL (end to end)', () async {
      final fake = FakeAdapter(
        (o) => json(200, {
          'choices': [
            {
              'message': {'role': 'assistant', 'content': 'pong'},
            },
          ],
        }),
      );
      final dio = Dio()..httpClientAdapter = fake;
      final p = OpenAiCompatProvider(
        id: 'groq',
        displayName: 'Groq',
        baseUrl: 'https://api.groq.com/openai/v1/',
        model: 'm',
        apiKey: 'gsk_test',
        dio: dio,
      );
      final r = await p.generate(messages: const [ChatMessage.user('ping')]);
      expect(r.text, 'pong');
      expect(
        fake.seen.single.uri.toString(),
        'https://api.groq.com/openai/v1/chat/completions',
      );
      expect(fake.seen.single.headers['Authorization'], 'Bearer gsk_test');
    });
    test(
      'OpenRouter tests against /auth/key (its /models is public)',
      () async {
        final fake = FakeAdapter(
          (_) => json(401, {
            'error': {'message': 'No auth', 'code': 401},
          }),
        );
        final p = buildProvider(
          ProviderConfig.fresh(ProviderKind.openrouter, id: 'openrouter'),
          'sk-or-bad',
        );
        (p as OpenAiCompatProvider);
        final dio = Dio()..httpClientAdapter = fake;
        final probe = OpenAiCompatProvider(
          id: 'or',
          displayName: 'or',
          baseUrl: 'https://openrouter.ai/api/v1',
          model: 'm',
          apiKey: 'bad',
          testPath: '/auth/key',
          dio: dio,
        );
        await expectLater(
          probe.testConnection(),
          throwsA(
            isA<AiException>().having(
              (e) => e.kind,
              'kind',
              AiFailureKind.auth,
            ),
          ),
        );
        expect(fake.seen.single.uri.path, '/api/v1/auth/key');
        expect(p.testPath, '/auth/key');
      },
    );
    test('listModels reads data[].id', () async {
      final dio = Dio()
        ..httpClientAdapter = FakeAdapter(
          (_) => json(200, {
            'data': [
              {'id': 'b'},
              {'id': 'a'},
            ],
          }),
        );
      final p = OpenAiCompatProvider(
        id: 'o',
        displayName: 'o',
        baseUrl: 'http://x/v1',
        model: 'm',
        dio: dio,
      );
      expect(await p.listModels(), ['a', 'b']);
    });
    test('custom endpoint works without a key (no auth header)', () async {
      final fake = FakeAdapter(
        (_) => json(200, {
          'choices': [
            {
              'message': {'content': 'ok'},
            },
          ],
        }),
      );
      final p = OpenAiCompatProvider(
        id: 'c',
        displayName: 'c',
        baseUrl: 'http://localhost:11434/v1',
        model: 'llama',
        dio: Dio()..httpClientAdapter = fake,
      );
      await p.generate(messages: const [ChatMessage.user('x')]);
      expect(fake.seen.single.headers.containsKey('Authorization'), isFalse);
    });
  });

  group('Anthropic', () {
    test('merges consecutive tool results into one user message', () {
      final r = AnthropicProvider.encodeRequest(
        model: 'm',
        maxTokens: 100,
        messages: history,
        systemPrompt: 'sys',
        tools: [spec],
      );
      final msgs = r['messages'] as List;
      expect(
        msgs.length,
        3,
      ); // user, assistant(tool_use x2), user(tool_result x2)
      expect(
        (msgs[1]['content'] as List)
            .where((b) => b['type'] == 'tool_use')
            .length,
        2,
      );
      final results = msgs[2]['content'] as List;
      expect(results.map((b) => b['tool_use_id']), ['c1', 'c2']);
      expect(r['system'], 'sys');
      expect((r['tools'] as List).single['input_schema'], isNotNull);
    });
    test('parses text + tool_use + usage', () {
      final r = AnthropicProvider.parseResponse({
        'content': [
          {'type': 'text', 'text': 'Opening'},
          {
            'type': 'tool_use',
            'id': 'tu1',
            'name': 'app_open',
            'input': {'package_name': 'a.b'},
          },
        ],
        'usage': {'input_tokens': 7, 'output_tokens': 2},
      });
      expect(r.text, 'Opening');
      expect(r.toolCalls.single.id, 'tu1');
      expect(r.inputTokens, 7);
    });
    test('sends x-api-key and version headers (end to end)', () async {
      final fake = FakeAdapter(
        (_) => json(200, {
          'content': [
            {'type': 'text', 'text': 'hi'},
          ],
        }),
      );
      final p = AnthropicProvider(
        id: 'anthropic',
        displayName: 'Claude',
        baseUrl: 'https://api.anthropic.com/v1',
        model: 'm',
        apiKey: 'sk-ant-test',
        dio: Dio()..httpClientAdapter = fake,
      );
      expect(
        (await p.generate(messages: const [ChatMessage.user('x')])).text,
        'hi',
      );
      final h = fake.seen.single.headers;
      expect(h['x-api-key'], 'sk-ant-test');
      expect(h['anthropic-version'], '2023-06-01');
      expect(fake.seen.single.uri.path, '/v1/messages');
    });
  });

  group('error classification', () {
    test('maps statuses', () {
      expect(
        classifyHttpError(
          httpErr(401, {
            'error': {'message': 'bad key'},
          }),
        ).kind,
        AiFailureKind.auth,
      );
      expect(
        classifyHttpError(
          httpErr(429, {
            'error': {'message': 'Rate limit reached'},
          }),
        ).kind,
        AiFailureKind.rateLimit,
      );
      expect(
        classifyHttpError(
          httpErr(429, {
            'error': {
              'message': 'You exceeded your current quota',
              'code': 'insufficient_quota',
            },
          }),
        ).kind,
        AiFailureKind.quota,
      );
      expect(
        classifyHttpError(httpErr(402, {'error': 'credits'})).kind,
        AiFailureKind.quota,
      );
      expect(
        classifyHttpError(
          httpErr(404, {
            'error': {'message': 'model not found'},
          }),
        ).kind,
        AiFailureKind.badRequest,
      );
      expect(
        classifyHttpError(
          httpErr(529, {
            'error': {'message': 'overloaded'},
          }),
        ).kind,
        AiFailureKind.server,
      );
    });
    test('error text never contains request headers/keys', () {
      final e = DioException(
        requestOptions: RequestOptions(
          headers: {'Authorization': 'Bearer sk-secret-secret-secret-1234'},
        ),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(),
          statusCode: 500,
          data: 'boom',
        ),
      );
      expect(classifyHttpError(e).message, isNot(contains('sk-secret')));
    });
  });

  group('router backoff, health, fallback chain', () {
    const ok = AiResponse(text: 'ok', inputTokens: 5, outputTokens: 1);
    test(
      'exponential backoff 1x,2x then falls back after maxRetries',
      () async {
        final delays = <Duration>[];
        final a = Scripted('a', [AiException(AiFailureKind.rateLimit, 'slow')]);
        final b = Scripted('b', [ok]);
        final r = ProviderRouter(
          [a, b],
          baseDelay: const Duration(seconds: 1),
          maxRetries: 2,
          sleep: (d) async => delays.add(d),
        );
        await r.generate(messages: const []);
        expect(delays, [
          const Duration(seconds: 1),
          const Duration(seconds: 2),
        ]);
        expect(a.calls, 3);
        expect(b.calls, 1);
      },
    );
    test('events report failures, fallbacks and tokens', () async {
      final events = <ProviderEvent>[];
      final a = Scripted('a', [AiException(AiFailureKind.server, 'down')]);
      final b = Scripted('b', [ok]);
      await ProviderRouter(
        [a, b],
        onEvent: events.add,
        sleep: (_) async {},
      ).generate(messages: const []);
      expect(events.first.success, isFalse);
      expect(events.first.fellBack, isTrue);
      expect(events.last.success, isTrue);
      expect(events.last.inputTokens, 5);
    });
    test('quota error falls straight through a 3-provider chain', () async {
      final a = Scripted('a', [AiException(AiFailureKind.quota, 'q')]);
      final b = Scripted('b', [AiException(AiFailureKind.network, 'n')]);
      final c = Scripted('c', [ok]);
      expect(
        (await ProviderRouter([
          a,
          b,
          c,
        ], sleep: (_) async {}).generate(messages: const [])).text,
        'ok',
      );
      expect([a.calls, b.calls, c.calls], [1, 1, 1]);
    });
    test('all providers failing throws the last error', () async {
      final a = Scripted('a', [AiException(AiFailureKind.server, 'x')]);
      await expectLater(
        ProviderRouter([a], sleep: (_) async {}).generate(messages: const []),
        throwsA(isA<AiException>()),
      );
    });
  });

  group('config', () {
    test('json round trip keeps data-sharing and never includes a key', () {
      final c = ProviderConfig.fresh(ProviderKind.openai, id: 'openai')
          .copyWith(
            model: 'gpt-4o',
            allowedData: {DataClass.contacts},
            timeoutSeconds: 30,
          );
      final j = jsonEncode(c.toJson());
      expect(j.toLowerCase(), isNot(contains('apikey')));
      final back = ProviderConfig.fromJson(
        jsonDecode(j) as Map<String, dynamic>,
      );
      expect(back.model, 'gpt-4o');
      expect(back.timeoutSeconds, 30);
      expect(back.allowedData, {DataClass.contacts});
    });
    test('factory returns the right adapter per kind', () {
      expect(
        buildProvider(
          ProviderConfig.fresh(ProviderKind.anthropic, id: 'anthropic'),
          'k',
        ),
        isA<AnthropicProvider>(),
      );
      for (final k in [
        ProviderKind.openai,
        ProviderKind.groq,
        ProviderKind.openrouter,
        ProviderKind.custom,
      ]) {
        expect(
          buildProvider(ProviderConfig.fresh(k, id: k.name), 'k'),
          isA<OpenAiCompatProvider>(),
        );
      }
    });
  });
}
