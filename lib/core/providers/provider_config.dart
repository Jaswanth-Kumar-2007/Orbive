import 'ai_provider.dart';

enum ProviderKind { gemini, openai, anthropic, groq, openrouter, custom }

/// Static facts about each provider type. Kept as data so new providers are
/// additions here + an adapter, not changes to the agent.
class ProviderSpec {
  const ProviderSpec({
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    required this.suggestedModels,
    required this.keyHint,
    this.baseUrlEditable = false,
    this.keyOptional = false,
  });
  final String label;
  final String baseUrl;
  final String defaultModel;
  final List<String> suggestedModels;
  final String keyHint;
  final bool baseUrlEditable;
  final bool keyOptional;
}

const providerSpecs = <ProviderKind, ProviderSpec>{
  ProviderKind.gemini: ProviderSpec(
    label: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    defaultModel: 'gemini-flash-latest',
    suggestedModels: [
      'gemini-flash-latest',
      'gemini-flash-lite-latest',
      'gemini-2.5-flash',
      'gemini-2.5-pro',
    ],
    keyHint: 'Key from aistudio.google.com',
  ),
  ProviderKind.openai: ProviderSpec(
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    suggestedModels: ['gpt-4o-mini', 'gpt-4o', 'gpt-4.1-mini', 'gpt-4.1'],
    keyHint: 'sk-… from platform.openai.com',
  ),
  ProviderKind.anthropic: ProviderSpec(
    label: 'Anthropic Claude',
    baseUrl: 'https://api.anthropic.com/v1',
    defaultModel: 'claude-sonnet-4-5',
    suggestedModels: [
      'claude-sonnet-4-5',
      'claude-haiku-4-5',
      'claude-opus-4-1',
    ],
    keyHint: 'sk-ant-… from console.anthropic.com',
  ),
  ProviderKind.groq: ProviderSpec(
    label: 'Groq',
    baseUrl: 'https://api.groq.com/openai/v1',
    defaultModel: 'llama-3.3-70b-versatile',
    suggestedModels: ['llama-3.3-70b-versatile', 'llama-3.1-8b-instant'],
    keyHint: 'gsk_… from console.groq.com',
  ),
  ProviderKind.openrouter: ProviderSpec(
    label: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'openai/gpt-4o-mini',
    suggestedModels: [
      'openai/gpt-4o-mini',
      'anthropic/claude-sonnet-4.5',
      'google/gemini-2.5-flash',
    ],
    keyHint: 'sk-or-… from openrouter.ai',
  ),
  ProviderKind.custom: ProviderSpec(
    label: 'Custom (OpenAI-compatible)',
    baseUrl: 'http://localhost:11434/v1',
    defaultModel: '',
    suggestedModels: [],
    keyHint: 'Key, if your endpoint needs one',
    baseUrlEditable: true,
    keyOptional: true,
  ),
};

/// Non-secret provider settings. The API key is stored separately in the
/// Keystore-backed secure store and never serialized here.
class ProviderConfig {
  const ProviderConfig({
    required this.id,
    required this.kind,
    required this.model,
    required this.baseUrl,
    this.name,
    this.enabled = true,
    this.timeoutSeconds = 60,
    this.allowedData = const {},
  });

  final String id;
  final ProviderKind kind;
  final String? name;
  final String model;
  final String baseUrl;
  final bool enabled;
  final int timeoutSeconds;

  /// Personal-data categories this provider may receive (default: none).
  final Set<DataClass> allowedData;

  String get displayName => name ?? providerSpecs[kind]!.label;

  ProviderConfig copyWith({
    String? name,
    String? model,
    String? baseUrl,
    bool? enabled,
    int? timeoutSeconds,
    Set<DataClass>? allowedData,
  }) => ProviderConfig(
    id: id,
    kind: kind,
    name: name ?? this.name,
    model: model ?? this.model,
    baseUrl: baseUrl ?? this.baseUrl,
    enabled: enabled ?? this.enabled,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    allowedData: allowedData ?? this.allowedData,
  );

  factory ProviderConfig.fresh(ProviderKind kind, {required String id}) {
    final s = providerSpecs[kind]!;
    return ProviderConfig(
      id: id,
      kind: kind,
      model: s.defaultModel,
      baseUrl: s.baseUrl,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'model': model,
    'baseUrl': baseUrl,
    'enabled': enabled,
    'timeoutSeconds': timeoutSeconds,
    'allowedData': allowedData.map((e) => e.name).toList(),
  };

  factory ProviderConfig.fromJson(Map<String, dynamic> j) {
    final kind = ProviderKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => ProviderKind.custom,
    );
    final spec = providerSpecs[kind]!;
    return ProviderConfig(
      id: j['id'] as String,
      kind: kind,
      name: j['name'] as String?,
      model: (j['model'] as String?) ?? spec.defaultModel,
      baseUrl: (j['baseUrl'] as String?) ?? spec.baseUrl,
      enabled: (j['enabled'] as bool?) ?? true,
      timeoutSeconds: (j['timeoutSeconds'] as num?)?.toInt() ?? 60,
      allowedData: {
        for (final n in (j['allowedData'] as List? ?? const []))
          ...DataClass.values.where((d) => d.name == n),
      },
    );
  }
}
