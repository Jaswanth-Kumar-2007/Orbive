import 'dart:convert';

import 'package:dio/dio.dart';

import 'dart:typed_data';

import 'ai_provider.dart';
import 'vision.dart';
import 'http_errors.dart';
import 'streaming.dart';

/// Anthropic Messages API adapter.
class AnthropicProvider
    implements AiProvider, StreamingProvider, VisionProvider {
  AnthropicProvider({
    required this.id,
    required this.displayName,
    required this.baseUrl,
    required this.model,
    required String apiKey,
    int timeoutSeconds = 60,
    this.maxTokens = 1024,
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
  final int maxTokens;
  final String _apiKey;
  final Dio _dio;

  String get _base => baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  Options get _opts => Options(
    headers: {'x-api-key': _apiKey, 'anthropic-version': '2023-06-01'},
  );

  @override
  Future<void> testConnection() async {
    try {
      await _dio.get(
        '$_base/models',
        queryParameters: {'limit': 1},
        options: _opts,
      );
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
  }

  @override
  Future<List<String>> listModels() async {
    try {
      final r = await _dio.get(
        '$_base/models',
        queryParameters: {'limit': 100},
        options: _opts,
      );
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
      maxTokens: maxTokens,
      messages: messages,
      systemPrompt: systemPrompt,
      tools: tools,
      providerId: id,
    );
    try {
      final r = await _dio.post('$_base/messages', data: body, options: _opts);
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
        '$_base/messages',
        data: VisionCodec.anthropic(model, maxTokens, jpeg, prompt),
        options: _opts,
      );
      return VisionCodec.anthropicText(r.data as Map<String, dynamic>);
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
      maxTokens: maxTokens,
      messages: messages,
      systemPrompt: systemPrompt,
      tools: tools,
      providerId: id,
    )..['stream'] = true;
    final acc = AnthropicStreamAccumulator();
    try {
      await postSse(
        _dio,
        '$_base/messages',
        body,
        _opts,
        (e) {
          final d = acc.add(e);
          if (d != null) listener.onText(d);
        },
        cancel: listener.cancel,
        stopAtDone: false,
      );
    } on DioException catch (e) {
      throw classifyHttpError(e);
    }
    return parseResponse(acc.build(), id);
  }

  static Map<String, dynamic> encodeRequest({
    required String model,
    required int maxTokens,
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
    String providerId = 'anthropic',
  }) {
    final out = <Map<String, dynamic>>[];
    for (final m in messages) {
      switch (m.role) {
        case ChatRole.user:
          out.add({'role': 'user', 'content': m.text});
        case ChatRole.model:
          if (m.rawFrom == providerId && m.raw != null) {
            out.add(m.raw!);
          } else {
            out.add({
              'role': 'assistant',
              'content': [
                if (m.text.isNotEmpty) {'type': 'text', 'text': m.text},
                for (final (i, c) in m.toolCalls.indexed)
                  {
                    'type': 'tool_use',
                    'id': c.id ?? 'call_$i',
                    'name': c.name,
                    'input': c.args,
                  },
              ],
            });
          }
        case ChatRole.tool:
          final block = {
            'type': 'tool_result',
            'tool_use_id': m.toolCallId ?? 'call_0',
            'content': jsonEncode(m.toolResult),
          };
          // All results answering one assistant turn must share ONE user message.
          final last = out.isEmpty ? null : out.last;
          if (last != null &&
              last['role'] == 'user' &&
              last['content'] is List &&
              (last['content'] as List).every(
                (b) => b is Map && b['type'] == 'tool_result',
              )) {
            (last['content'] as List).add(block);
          } else {
            out.add({
              'role': 'user',
              'content': [block],
            });
          }
      }
    }
    return {
      'model': model,
      'max_tokens': maxTokens,
      if (systemPrompt != null) 'system': systemPrompt,
      'messages': out,
      if (tools.isNotEmpty)
        'tools': [
          for (final t in tools)
            {
              'name': t.name,
              'description': t.description,
              'input_schema': t.parameters,
            },
        ],
    };
  }

  static AiResponse parseResponse(
    Map<String, dynamic> data, [
    String providerId = 'anthropic',
  ]) {
    final blocks = (data['content'] as List? ?? const []);
    final text = StringBuffer();
    final calls = <ToolCall>[];
    for (final b in blocks) {
      if (b is! Map) continue;
      if (b['type'] == 'text') text.write(b['text']);
      if (b['type'] == 'tool_use') {
        calls.add(
          ToolCall(
            b['name'] as String,
            Map<String, dynamic>.from(b['input'] as Map? ?? {}),
            id: b['id'] as String?,
          ),
        );
      }
    }
    final usage = data['usage'] as Map?;
    return AiResponse(
      text: text.toString(),
      toolCalls: calls,
      raw: {'role': 'assistant', 'content': blocks},
      rawFrom: providerId,
      inputTokens: (usage?['input_tokens'] as num?)?.toInt(),
      outputTokens: (usage?['output_tokens'] as num?)?.toInt(),
    );
  }
}
