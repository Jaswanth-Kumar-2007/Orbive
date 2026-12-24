import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'ai_provider.dart';

/// Receives text as the model writes it. [onReset] fires when an attempt is
/// restarted (retry / fallback) so the UI can drop the partial text.
class AiStreamListener {
  AiStreamListener({required this.onText, this.onReset, this.cancel});
  final void Function(String delta) onText;
  final void Function()? onReset;

  /// Completes when the user presses stop: the HTTP stream is aborted.
  final Future<void>? cancel;
}

/// Providers that can stream implement this in addition to [AiProvider].
abstract interface class StreamingProvider {
  Future<AiResponse> generateStreaming({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools,
    required AiStreamListener listener,
  });
}

/// Yields each SSE `data:` payload.
Stream<String> sseData(Stream<List<int>> bytes) async* {
  await for (final line
      in utf8.decoder.bind(bytes).transform(const LineSplitter())) {
    if (!line.startsWith('data:')) continue;
    final d = line.substring(5).trim();
    if (d.isNotEmpty) yield d;
  }
}

/// POSTs [body] and feeds every SSE JSON event to [onEvent]. Cancels the
/// connection when [cancel] completes. HTTP errors carry their JSON body so
/// the normal classification (auth / quota / rate limit) works.
Future<void> postSse(
  Dio dio,
  String url,
  Map<String, dynamic> body,
  Options options,
  void Function(Map<String, dynamic> event) onEvent, {
  Future<void>? cancel,
  bool stopAtDone = true,
}) async {
  final token = CancelToken();
  cancel?.then((_) {
    if (!token.isCancelled) token.cancel('user stopped');
  });
  final Response<ResponseBody> r;
  try {
    r = await dio.post<ResponseBody>(
      url,
      data: body,
      cancelToken: token,
      options: options.copyWith(
        responseType: ResponseType.stream,
        headers: {...?options.headers, 'Accept': 'text/event-stream'},
      ),
    );
  } on DioException catch (e) {
    final data = e.response?.data;
    if (data is ResponseBody) {
      final text = await utf8.decoder.bind(data.stream).join();
      try {
        e.response!.data = jsonDecode(text);
      } catch (_) {
        e.response!.data = {
          'message': text.length > 300 ? text.substring(0, 300) : text,
        };
      }
    }
    rethrow;
  }
  try {
    await for (final d in sseData(r.data!.stream)) {
      if (stopAtDone && d == '[DONE]') break;
      Object? j;
      try {
        j = jsonDecode(d);
      } catch (_) {
        continue; // ignore keep-alives / partial junk
      }
      if (j is Map<String, dynamic>) onEvent(j);
    }
  } on DioException {
    rethrow;
  } catch (e) {
    if (token.isCancelled) rethrow;
    throw AiException(
      AiFailureKind.network,
      'The connection dropped while the answer was streaming.',
    );
  }
}

// ---- OpenAI-compatible -------------------------------------------------------

class OpenAiStreamAccumulator {
  final _text = StringBuffer();
  final _calls = <int, Map<String, dynamic>>{};
  Map<String, dynamic>? usage;

  /// Returns the visible text delta, if any.
  String? add(Map<String, dynamic> chunk) {
    if (chunk['usage'] is Map)
      usage = Map<String, dynamic>.from(chunk['usage'] as Map);
    final choices = chunk['choices'] as List?;
    if (choices == null || choices.isEmpty) return null;
    final delta = (choices.first as Map)['delta'] as Map? ?? const {};
    for (final tc in (delta['tool_calls'] as List? ?? const [])) {
      final i = (tc['index'] as num?)?.toInt() ?? 0;
      final slot = _calls.putIfAbsent(
        i,
        () => {'id': null, 'name': '', 'args': StringBuffer()},
      );
      if (tc['id'] is String) slot['id'] = tc['id'];
      final fn = tc['function'] as Map?;
      if (fn?['name'] is String)
        slot['name'] = (slot['name'] as String) + (fn!['name'] as String);
      if (fn?['arguments'] is String)
        (slot['args'] as StringBuffer).write(fn!['arguments']);
    }
    final t = delta['content'];
    if (t is String && t.isNotEmpty) {
      _text.write(t);
      return t;
    }
    return null;
  }

  /// Same shape as a non-streaming response, so the existing parser is reused.
  Map<String, dynamic> build() {
    final keys = _calls.keys.toList()..sort();
    return {
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': _text.isEmpty ? null : _text.toString(),
            if (keys.isNotEmpty)
              'tool_calls': [
                for (final k in keys)
                  {
                    'id': _calls[k]!['id'] ?? 'call_$k',
                    'type': 'function',
                    'function': {
                      'name': _calls[k]!['name'],
                      'arguments': (_calls[k]!['args'] as StringBuffer)
                          .toString(),
                    },
                  },
              ],
          },
        },
      ],
      if (usage != null) 'usage': usage,
    };
  }
}

// ---- Anthropic ---------------------------------------------------------------

class AnthropicStreamAccumulator {
  final _blocks = <int, Map<String, dynamic>>{};
  final _json = <int, StringBuffer>{};
  int? inputTokens, outputTokens;

  String? add(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'message_start':
        inputTokens =
            ((e['message'] as Map?)?['usage'] as Map?)?['input_tokens'] as int?;
      case 'content_block_start':
        final i = (e['index'] as num).toInt();
        _blocks[i] = Map<String, dynamic>.from(e['content_block'] as Map);
        if (_blocks[i]!['type'] == 'tool_use') _json[i] = StringBuffer();
      case 'content_block_delta':
        final i = (e['index'] as num).toInt();
        final d = e['delta'] as Map;
        if (d['type'] == 'text_delta') {
          final t = d['text'] as String? ?? '';
          final b = _blocks[i]!;
          b['text'] = '${b['text'] ?? ''}$t';
          return t.isEmpty ? null : t;
        }
        if (d['type'] == 'input_json_delta')
          _json[i]?.write(d['partial_json'] ?? '');
      case 'message_delta':
        outputTokens =
            ((e['usage'] as Map?)?['output_tokens'] as num?)?.toInt() ??
            outputTokens;
      case 'error':
        final m = (e['error'] as Map?)?['message'] ?? 'stream error';
        final overloaded = (e['error'] as Map?)?['type'] == 'overloaded_error';
        throw AiException(
          overloaded ? AiFailureKind.server : AiFailureKind.unknown,
          '$m',
        );
    }
    return null;
  }

  Map<String, dynamic> build() {
    final keys = _blocks.keys.toList()..sort();
    return {
      'content': [
        for (final k in keys)
          () {
            final b = Map<String, dynamic>.from(_blocks[k]!);
            if (b['type'] == 'tool_use') {
              final s = _json[k]?.toString() ?? '';
              try {
                b['input'] = s.trim().isEmpty
                    ? <String, dynamic>{}
                    : jsonDecode(s);
              } catch (_) {
                b['input'] = <String, dynamic>{};
              }
            }
            return b;
          }(),
      ],
      'usage': {'input_tokens': inputTokens, 'output_tokens': outputTokens},
    };
  }
}

// ---- Gemini ------------------------------------------------------------------

class GeminiStreamAccumulator {
  final parts = <Map<String, dynamic>>[];
  Map<String, dynamic>? usage;

  String? add(Map<String, dynamic> chunk) {
    if (chunk['usageMetadata'] is Map)
      usage = Map<String, dynamic>.from(chunk['usageMetadata'] as Map);
    final cands = chunk['candidates'] as List?;
    if (cands == null || cands.isEmpty) return null;
    final content = (cands.first as Map)['content'] as Map?;
    final out = StringBuffer();
    for (final p in (content?['parts'] as List? ?? const [])) {
      final part = Map<String, dynamic>.from(p as Map);
      final isText =
          part['text'] is String && !part.containsKey('functionCall');
      final thought = part['thought'] == true;
      if (isText &&
          parts.isNotEmpty &&
          parts.last['text'] is String &&
          (parts.last['thought'] == true) == thought &&
          !parts.last.containsKey('functionCall')) {
        parts.last['text'] = '${parts.last['text']}${part['text']}';
        if (part['thoughtSignature'] != null)
          parts.last['thoughtSignature'] = part['thoughtSignature'];
      } else {
        parts.add(part);
      }
      if (isText && !thought) out.write(part['text']);
    }
    return out.isEmpty ? null : out.toString();
  }

  Map<String, dynamic> build() => {
    'candidates': [
      {
        'content': {'role': 'model', 'parts': parts},
        'finishReason': 'STOP',
      },
    ],
    if (usage != null) 'usageMetadata': usage,
  };
}
