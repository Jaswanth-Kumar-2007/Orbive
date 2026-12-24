import 'dart:convert';

import 'package:dio/dio.dart';

import 'dart:typed_data';

import 'ai_provider.dart';
import 'vision.dart';
import 'http_errors.dart';
import 'streaming.dart';

/// Chat Completions adapter. One implementation serves OpenAI, Groq,
/// OpenRouter and any custom OpenAI-compatible endpoint (only baseUrl/key differ).
class OpenAiCompatProvider
    implements AiProvider, StreamingProvider, VisionProvider {
  OpenAiCompatProvider({
    required this.id,
    required this.displayName,
    required this.baseUrl,
    required this.model,
    String? apiKey,
    int timeoutSeconds = 60,
    this.testPath = '/models',
    Dio? dio,
  }) : _apiKey = apiKey,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: Duration(seconds: timeoutSeconds),
             ),
           );

  @override
  final String id;
  @override
  final String displayName;
  final String baseUrl;
  final String model;

  /// Authenticated endpoint used by [testConnection]. OpenRouter's /models is
  /// public, so it must use /auth/key or a wrong key would look fine.
  final String testPath;
  final String? _apiKey;
  final Dio _dio;

  String get _base => baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  Options get _opts => Options(
    headers: {
      if (_apiKey != null && _apiKey.isNotEmpty)
        'Authorization': 'Bearer $_apiKey',
    },
  );

  @override
  Future<void> testConnection() async {
    try {
      await _dio.get('$_base$testPath', options: _opts);
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
  }

  @override
  Future<List<String>> listModels() async {
    try {
      final r = await _dio.get('$_base/models', options: _opts);
      final data = (r.data is Map ? r.data['data'] : null) as List? ?? const [];
      return [
        for (final m in data)
          if (m is Map && m['id'] is String) m['id'] as String,
      ]..sort();
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
  }

  @override
  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  }) async {
    final body = encodeRequest(
      model: model,
      messages: messages,
      systemPrompt: systemPrompt,
      tools: tools,
      providerId: id,
    );
    try {
      final r = await _dio.post(
        '$_base/chat/completions',
        data: body,
        options: _opts,
      );
      return parseResponse(r.data as Map<String, dynamic>, id);
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
  }

  @override
  Future<String> describeImage({
    required Uint8List jpeg,
    required String prompt,
  }) async {
    try {
      final r = await _dio.post(
        '$_base/chat/completions',
        data: VisionCodec.openAi(model, jpeg, prompt),
        options: _opts,
      );
      return VisionCodec.openAiText(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
  }

  @override
  Future<AiResponse> generateStreaming({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
    required AiStreamListener listener,
  }) async {
    listener.onReset?.call();
    final body = encodeRequest(
      model: model,
      messages: messages,
      systemPrompt: systemPrompt,
      tools: tools,
      providerId: id,
    )..['stream'] = true;
    final acc = OpenAiStreamAccumulator();
    try {
      await postSse(_dio, '$_base/chat/completions', body, _opts, (e) {
        final d = acc.add(e);
        if (d != null) listener.onText(d);
      }, cancel: listener.cancel);
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
    return parseResponse(acc.build(), id);
  }

  static Map<String, dynamic> encodeRequest({
    required String model,
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
    String providerId = 'openai',
  }) => {
    'model': model,
    'messages': [
      if (systemPrompt != null) {'role': 'system', 'content': systemPrompt},
      for (final m in messages) ..._encode(m, providerId),
    ],
    if (tools.isNotEmpty)
      'tools': [
        for (final t in tools)
          {
            'type': 'function',
            'function': {
              'name': t.name,
              'description': t.description,
              'parameters': t.parameters,
            },
          },
      ],
  };

  static List<Map<String, dynamic>> _encode(ChatMessage m, String providerId) {
    switch (m.role) {
      case ChatRole.user:
        return [
          {'role': 'user', 'content': m.text},
        ];
      case ChatRole.model:
        if (m.rawFrom == providerId && m.raw != null) return [m.raw!];
        return [
          {
            'role': 'assistant',
            'content': m.text.isEmpty ? null : m.text,
            if (m.toolCalls.isNotEmpty)
              'tool_calls': [
                for (final (i, c) in m.toolCalls.indexed)
                  {
                    'id': c.id ?? 'call_$i',
                    'type': 'function',
                    'function': {
                      'name': c.name,
                      'arguments': jsonEncode(c.args),
                    },
                  },
              ],
          },
        ];
      case ChatRole.tool:
        return [
          {
            'role': 'tool',
            'tool_call_id': m.toolCallId ?? 'call_0',
            'content': jsonEncode(m.toolResult),
          },
        ];
    }
  }

  static AiResponse parseResponse(
    Map<String, dynamic> data, [
    String providerId = 'openai',
  ]) {
    final choices = data['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw AiException(
        AiFailureKind.badRequest,
        'The provider returned no choices.',
      );
    }
    final msg = Map<String, dynamic>.from(choices.first['message'] as Map);
    final calls = <ToolCall>[];
    for (final tc in (msg['tool_calls'] as List? ?? const [])) {
      final fn = tc['function'] as Map;
      Map<String, dynamic> args = {};
      try {
        final raw = fn['arguments'];
        if (raw is String && raw.trim().isNotEmpty)
          args = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        if (raw is Map) args = Map<String, dynamic>.from(raw);
      } catch (_) {
        // Malformed arguments: pass empty; the engine's validation will report missing params.
      }
      calls.add(ToolCall(fn['name'] as String, args, id: tc['id'] as String?));
    }
    final usage = data['usage'] as Map?;
    return AiResponse(
      text: (msg['content'] as String?) ?? '',
      toolCalls: calls,
      raw: msg,
      rawFrom: providerId,
      inputTokens: (usage?['prompt_tokens'] as num?)?.toInt(),
      outputTokens: (usage?['completion_tokens'] as num?)?.toInt(),
    );
  }
}
