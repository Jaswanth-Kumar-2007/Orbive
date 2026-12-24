import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/providers/anthropic_provider.dart';
import 'package:orbit/core/providers/gemini_provider.dart';
import 'package:orbit/core/providers/openai_compat_provider.dart';
import 'package:orbit/core/providers/streaming.dart';

void main() {
  test('SSE lines are split into data payloads', () async {
    final bytes = Stream.fromIterable([
      utf8.encode('data: {"a":1}\n\nevent: x\nda'),
      utf8.encode('ta: [DONE]\n\n'),
    ]);
    expect(await sseData(bytes).toList(), ['{"a":1}', '[DONE]']);
  });

  test('OpenAI stream: text deltas and a tool call split across chunks', () {
    final acc = OpenAiStreamAccumulator();
    final deltas = <String>[];
    for (final c in [
      {
        'choices': [
          {
            'delta': {'content': 'Hel'},
          },
        ],
      },
      {
        'choices': [
          {
            'delta': {'content': 'lo'},
          },
        ],
      },
      {
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'c1',
                  'function': {'name': 'app_open', 'arguments': '{"package'},
                },
              ],
            },
          },
        ],
      },
      {
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'function': {'arguments': '_name":"a.b"}'},
                },
              ],
            },
          },
        ],
      },
    ]) {
      final d = acc.add(c);
      if (d != null) deltas.add(d);
    }
    expect(deltas.join(), 'Hello');
    final r = OpenAiCompatProvider.parseResponse(acc.build());
    expect(r.text, 'Hello');
    expect(r.toolCalls.single.name, 'app_open');
    expect(r.toolCalls.single.args, {'package_name': 'a.b'});
    expect(r.toolCalls.single.id, 'c1');
  });

  test('Anthropic stream: text + tool_use with partial json, usage kept', () {
    final acc = AnthropicStreamAccumulator();
    final out = StringBuffer();
    for (final e in [
      {
        'type': 'message_start',
        'message': {
          'usage': {'input_tokens': 11},
        },
      },
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'Opening '},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'it'},
      },
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {
          'type': 'tool_use',
          'id': 't1',
          'name': 'app_open',
          'input': {},
        },
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': '{"package_name":',
        },
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '"x.y"}'},
      },
      {
        'type': 'message_delta',
        'usage': {'output_tokens': 7},
      },
    ]) {
      final d = acc.add(e);
      if (d != null) out.write(d);
    }
    expect(out.toString(), 'Opening it');
    final r = AnthropicProvider.parseResponse(acc.build());
    expect(r.text, 'Opening it');
    expect(r.toolCalls.single.args, {'package_name': 'x.y'});
    expect(r.inputTokens, 11);
    expect(r.outputTokens, 7);
  });

  test(
    'Gemini stream: merges text parts, hides thoughts, keeps function calls',
    () {
      final acc = GeminiStreamAccumulator();
      final out = StringBuffer();
      for (final c in [
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'thinking', 'thought': true},
                ],
              },
            },
          ],
        },
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Hi '},
                ],
              },
            },
          ],
        },
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'there'},
                ],
              },
            },
          ],
        },
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'functionCall': {
                      'name': 'app_open',
                      'args': {'package_name': 'a.b'},
                    },
                  },
                ],
              },
            },
          ],
          'usageMetadata': {'promptTokenCount': 5, 'candidatesTokenCount': 3},
        },
      ]) {
        final d = acc.add(c);
        if (d != null) out.write(d);
      }
      expect(out.toString(), 'Hi there');
      final r = GeminiProvider.parseResponse(acc.build());
      expect(r.text, 'Hi there');
      expect(r.toolCalls.single.name, 'app_open');
    },
  );
}
