import 'ai_provider.dart';

/// What each model family can do, so a task goes to a model that can actually do it and the
/// rest fall back by priority. Capabilities are facts about the model family; price, latency and
/// regional availability change too often to hard-code, so they are not guessed here.
enum Capability { text, vision, audioIn, audioOut, tools, structured, streaming, indic, live }

enum ModelTask { fastCommand, reasoning, vision, research, liveVoice, summarize }

class ModelEntry {
  const ModelEntry(this.provider, this.modelHint, this.tier, this.caps, {this.note = ''});

  /// Matches a configured provider by its kind (gemini, openai, anthropic, groq, openrouter).
  final String provider;
  final String modelHint;

  /// fast | standard | reasoning
  final String tier;
  final Set<Capability> caps;
  final String note;
}

class ModelRegistry {
  static const entries = <ModelEntry>[
    ModelEntry('gemini', 'flash', 'fast', {Capability.text, Capability.vision, Capability.audioIn, Capability.tools, Capability.structured, Capability.streaming, Capability.indic}),
    ModelEntry('gemini', 'pro', 'reasoning', {Capability.text, Capability.vision, Capability.audioIn, Capability.tools, Capability.structured, Capability.streaming, Capability.indic}),
    ModelEntry('gemini', 'live', 'fast', {Capability.text, Capability.audioIn, Capability.audioOut, Capability.tools, Capability.streaming, Capability.indic, Capability.live},
        note: 'Live API: a candidate for real-time voice; availability depends on your key and region.'),
    ModelEntry('openai', 'mini', 'fast', {Capability.text, Capability.vision, Capability.tools, Capability.structured, Capability.streaming}),
    ModelEntry('openai', 'reasoning', 'reasoning', {Capability.text, Capability.vision, Capability.tools, Capability.structured, Capability.streaming}),
    ModelEntry('anthropic', 'sonnet', 'reasoning', {Capability.text, Capability.vision, Capability.tools, Capability.structured, Capability.streaming}),
    ModelEntry('anthropic', 'haiku', 'fast', {Capability.text, Capability.vision, Capability.tools, Capability.structured, Capability.streaming}),
    ModelEntry('groq', 'llama', 'fast', {Capability.text, Capability.tools, Capability.streaming}),
    ModelEntry('openrouter', 'any', 'standard', {Capability.text, Capability.tools, Capability.streaming}),
  ];

  static const _need = {
    ModelTask.fastCommand: {Capability.text},
    ModelTask.summarize: {Capability.text},
    ModelTask.reasoning: {Capability.text, Capability.tools, Capability.structured},
    ModelTask.research: {Capability.text, Capability.tools},
    ModelTask.vision: {Capability.vision},
    ModelTask.liveVoice: {Capability.live},
  };

  static const _wantTier = {
    ModelTask.fastCommand: 'fast',
    ModelTask.summarize: 'fast',
    ModelTask.reasoning: 'reasoning',
    ModelTask.research: 'reasoning',
    ModelTask.vision: 'standard',
    ModelTask.liveVoice: 'fast',
  };

  /// The id of the configured provider best suited to [task], or null (the router then uses its
  /// normal priority order). Speech tasks prefer families that handle Indian languages.
  static String? pick(ModelTask task, Iterable<AiProvider> configured, {bool indic = false}) {
    final need = _need[task]!;
    final tier = _wantTier[task]!;
    String? best;
    var bestScore = -1;
    for (final p in configured) {
      for (final e in entries.where((e) => p.id.toLowerCase().startsWith(e.provider) && e.caps.containsAll(need))) {
        var sc = 1;
        if (e.tier == tier) sc += 2;
        if (indic && e.caps.contains(Capability.indic)) sc += 2;
        if (sc > bestScore) {
          bestScore = sc;
          best = p.id;
        }
      }
    }
    return best;
  }
}
