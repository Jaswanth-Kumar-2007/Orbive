import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'ai_provider.dart';
import 'streaming.dart';
import 'vision.dart';

/// Google Gemini via the public REST API (generativelanguage.googleapis.com).
/// The key is sent in the `x-goog-api-key` header - never in the URL - and no
/// request/response logging is installed, so it cannot leak into logs.
class GeminiProvider implements AiProvider, StreamingProvider, VisionProvider {
  GeminiProvider({
    this.id = 'gemini',
    required String apiKey,
    required this.model,
    int timeoutSeconds = 60,
    Dio? dio,
  }) : _apiKey = apiKey,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: Duration(seconds: timeoutSeconds),
             ),
           );

  final String _apiKey;
  final String model;
  final Dio _dio;

  @override
  final String id;
  @override
  String get displayName => 'Google Gemini';

  Options get _opts => Options(headers: {'x-goog-api-key': _apiKey});

  @override
  Future<void> testConnection() async {
    try {
      await _dio.get('/models/$model', options: _opts);
    } on DioException catch (e) {
      throw classify(e);
    }
  }

  /// Model ids that support generateContent, for the model picker.
  @override
  Future<List<String>> listModels() async {
    try {
      final r = await _dio.get(
        '/models',
        queryParameters: {'pageSize': 200},
        options: _opts,
      );
      final models = (r.data['models'] as List? ?? const []);
      return [
        for (final m in models)
          if ((m['supportedGenerationMethods'] as List?)?.contains(
                'generateContent',
              ) ??
              false)
            (m['name'] as String).replaceFirst('models/', ''),
      ]..sort();
    } on DioException catch (e) {
      throw classify(e);
    }
  }

  @override
  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  }) async {
    final body = _body(messages, systemPrompt, tools);
    try {
      final r = await _dio.post(
        '/models/$model:generateContent',
        data: body,
        options: _opts,
      );
      return parseResponse(r.data as Map<String, dynamic>, id);
    } on DioException catch (e) {
      throw classify(e);
    }
  }

  @override
  Future<String> describeImage({
    required Uint8List jpeg,
    required String prompt,
  }) async {
    try {
      final r = await _dio.post(
        '/models/$model:generateContent',
        data: VisionCodec.gemini(jpeg, prompt),
        options: _opts,
      );
      return VisionCodec.geminiText(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw classify(e);
    }
  }

  Map<String, dynamic> _body(
    List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools,
  ) {
    return <String, dynamic>{
      'contents': messages.map((m) => _encode(m, id)).toList(),
      if (systemPrompt != null)
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
      if (tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': [
              for (final t in tools)
                {
                  'name': t.name,
                  'description': t.description,
                  if ((t.parameters['properties'] as Map?)?.isNotEmpty ?? false)
                    'parameters': t.parameters,
                },
            ],
          },
        ],
    };
  }

  @override
  Future<AiResponse> generateStreaming({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
    required AiStreamListener listener,
  }) async {
    listener.onReset?.call();
    final acc = GeminiStreamAccumulator();
    try {
      await postSse(
        _dio,
        '/models/$model:streamGenerateContent?alt=sse',
        _body(messages, systemPrompt, tools),
        _opts,
        (e) {
          final d = acc.add(e);
          if (d != null) listener.onText(d);
        },
        cancel: listener.cancel,
        stopAtDone: false,
      );
    } on DioException catch (e) {
      throw classify(e);
    }
    return parseResponse(acc.build(), id);
  }

  static Map<String, dynamic> _encode(ChatMessage m, String providerId) {
    switch (m.role) {
      case ChatRole.user:
        return {
          'role': 'user',
          'parts': [
            {'text': m.text},
          ],
        };
      case ChatRole.model:
        return (m.rawFrom == providerId ? m.raw : null) ??
            {
              'role': 'model',
              'parts': [
                if (m.text.isNotEmpty) {'text': m.text},
                for (final c in m.toolCalls)
                  {
                    'functionCall': {'name': c.name, 'args': c.args},
                  },
              ],
            };
      case ChatRole.tool:
        return {
          'role': 'user',
          'parts': [
            {
              'functionResponse': {
                'name': m.toolName,
                'response': m.toolResult,
              },
            },
          ],
        };
    }
  }

  static AiResponse parseResponse(
    Map<String, dynamic> data, [
    String providerId = 'gemini',
  ]) {
    final candidates = data['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) {
      final block = data['promptFeedback']?['blockReason'];
      throw AiException(
        AiFailureKind.badRequest,
        'No response${block != null ? ' (blocked: $block)' : ''}.',
      );
    }
    final content = Map<String, dynamic>.from(
      candidates.first['content'] ?? {'role': 'model', 'parts': []},
    );
    final parts = (content['parts'] as List? ?? const []);
    final text = StringBuffer();
    final calls = <ToolCall>[];
    for (final p in parts) {
      if (p is! Map) continue;
      if (p['functionCall'] != null) {
        final fc = p['functionCall'] as Map;
        calls.add(
          ToolCall(
            fc['name'] as String,
            Map<String, dynamic>.from(fc['args'] ?? {}),
          ),
        );
      } else if (p['text'] != null && p['thought'] != true) {
        text.write(p['text']);
      }
    }
    content['role'] = 'model';
    final usage = data['usageMetadata'] as Map?;
    return AiResponse(
      text: text.toString(),
      toolCalls: calls,
      raw: content,
      rawFrom: providerId,
      inputTokens: (usage?['promptTokenCount'] as num?)?.toInt(),
      outputTokens: (usage?['candidatesTokenCount'] as num?)?.toInt(),
    );
  }

  /// Maps transport/HTTP errors to a provider-neutral failure taxonomy. The
  /// message never includes request headers, so the key cannot leak.
  static AiException classify(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return AiException(AiFailureKind.timeout, 'The request timed out.');
      case DioExceptionType.connectionError:
        return AiException(AiFailureKind.network, 'No network connection.');
      default:
        break;
    }
    final status = e.response?.statusCode;
    final err = e.response?.data is Map
        ? (e.response!.data['error'] as Map?)
        : null;
    final msg = (err?['message'] as String?) ?? 'HTTP ${status ?? '?'}';
    final lower = msg.toLowerCase();
    if (status == 401 ||
        status == 403 ||
        lower.contains('api key not valid') ||
        lower.contains('api_key_invalid')) {
      return AiException(
        AiFailureKind.auth,
        'API key rejected: $msg',
        statusCode: status,
      );
    }
    if (status == 429) {
      final quota = lower.contains('quota') && !lower.contains('per minute');
      return AiException(
        quota ? AiFailureKind.quota : AiFailureKind.rateLimit,
        msg,
        statusCode: status,
      );
    }
    if (status == 400 || status == 404)
      return AiException(AiFailureKind.badRequest, msg, statusCode: status);
    if (status != null && status >= 500)
      return AiException(AiFailureKind.server, msg, statusCode: status);
    return AiException(AiFailureKind.unknown, msg, statusCode: status);
  }
}
