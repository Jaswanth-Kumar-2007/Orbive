import 'dart:convert';
import 'dart:typed_data';

import 'ai_provider.dart';
import 'provider_config.dart';

/// A provider that can look at one image and answer a question about it.
/// Kept separate from the chat loop: the agent calls it through the
/// `screen_look` tool, so no provider's message format has to change.
abstract class VisionProvider {
  Future<String> describeImage({
    required Uint8List jpeg,
    required String prompt,
  });
}

String b64(Uint8List b) => base64Encode(b);

/// Request/response shapes, pure so they can be checked without a network.
class VisionCodec {
  static Map<String, dynamic> openAi(
    String model,
    Uint8List jpeg,
    String prompt,
  ) => {
    'model': model,
    'max_tokens': 700,
    'messages': [
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': prompt},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/jpeg;base64,${b64(jpeg)}'},
          },
        ],
      },
    ],
  };

  static String openAiText(Map<String, dynamic> r) {
    final c =
        ((r['choices'] as List?)?.firstOrNull as Map?)?['message']?['content'];
    return c is String ? c.trim() : '';
  }

  static Map<String, dynamic> anthropic(
    String model,
    int maxTokens,
    Uint8List jpeg,
    String prompt,
  ) => {
    'model': model,
    'max_tokens': maxTokens < 700 ? maxTokens : 700,
    'messages': [
      {
        'role': 'user',
        'content': [
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': 'image/jpeg',
              'data': b64(jpeg),
            },
          },
          {'type': 'text', 'text': prompt},
        ],
      },
    ],
  };

  static String anthropicText(Map<String, dynamic> r) => [
    for (final p in (r['content'] as List? ?? const []))
      if (p is Map && p['type'] == 'text') '${p['text']}',
  ].join('\n').trim();

  static Map<String, dynamic> gemini(Uint8List jpeg, String prompt) => {
    'contents': [
      {
        'role': 'user',
        'parts': [
          {'text': prompt},
          {
            'inlineData': {'mimeType': 'image/jpeg', 'data': b64(jpeg)},
          },
        ],
      },
    ],
    'generationConfig': {'maxOutputTokens': 700},
  };

  static String geminiText(Map<String, dynamic> r) {
    final parts =
        (((r['candidates'] as List?)?.firstOrNull as Map?)?['content']
                as Map?)?['parts']
            as List? ??
        const [];
    return [
      for (final p in parts)
        if (p is Map && p['text'] is String) p['text'],
    ].join('\n').trim();
  }
}

/// Tries vision-capable providers in order, honouring the privacy gate: a
/// provider only sees a screenshot if the user allowed the "screen" data class.
class VisionRouter {
  VisionRouter(this.candidates, this.allowedData);
  final List<(String id, String name, VisionProvider p)> candidates;
  final Map<String, Set<DataClass>> allowedData;

  /// Providers that handle images reliably come first; others are a last resort.
  static int rank(ProviderKind k) => switch (k) {
    ProviderKind.gemini || ProviderKind.openai || ProviderKind.anthropic => 0,
    _ => 1,
  };

  Future<({String text, String provider})> describe(
    Uint8List jpeg,
    String prompt,
  ) async {
    final allowed = candidates
        .where((c) => allowedData[c.$1]?.contains(DataClass.screen) ?? false)
        .toList();
    if (candidates.isEmpty)
      throw AiException(AiFailureKind.badRequest, 'No AI provider is set up.');
    if (allowed.isEmpty) {
      throw AiException(
        AiFailureKind.badRequest,
        'No provider is allowed to receive screen data. Allow "screen" for a vision-capable provider in Providers.',
      );
    }
    AiException? last;
    for (final c in allowed) {
      try {
        final t = await c.$3.describeImage(jpeg: jpeg, prompt: prompt);
        if (t.isNotEmpty) return (text: t, provider: c.$2);
      } on AiException catch (e) {
        last = e;
      }
    }
    throw last ??
        AiException(
          AiFailureKind.unknown,
          'The model returned no description.',
        );
  }
}
