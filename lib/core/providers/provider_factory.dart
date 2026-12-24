import 'ai_provider.dart';
import 'anthropic_provider.dart';
import 'gemini_provider.dart';
import 'openai_compat_provider.dart';
import 'provider_config.dart';

/// Builds the right adapter for a config. The only place that knows which
/// class serves which provider kind.
AiProvider buildProvider(ProviderConfig c, String? apiKey) {
  final key = apiKey ?? '';
  switch (c.kind) {
    case ProviderKind.gemini:
      return GeminiProvider(
        id: c.id,
        apiKey: key,
        model: c.model,
        timeoutSeconds: c.timeoutSeconds,
      );
    case ProviderKind.anthropic:
      return AnthropicProvider(
        id: c.id,
        displayName: c.displayName,
        baseUrl: c.baseUrl,
        model: c.model,
        apiKey: key,
        timeoutSeconds: c.timeoutSeconds,
      );
    case ProviderKind.openai:
    case ProviderKind.groq:
    case ProviderKind.openrouter:
    case ProviderKind.custom:
      return OpenAiCompatProvider(
        testPath: c.kind == ProviderKind.openrouter ? '/auth/key' : '/models',
        id: c.id,
        displayName: c.displayName,
        baseUrl: c.baseUrl,
        model: c.model,
        apiKey: key,
        timeoutSeconds: c.timeoutSeconds,
      );
  }
}
