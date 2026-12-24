import '../security/privacy_shield.dart';
import 'ai_provider.dart';
import 'streaming.dart';

/// Something the router observed; consumed by the health/usage dashboard.
class ProviderEvent {
  const ProviderEvent({
    required this.providerId,
    required this.providerName,
    required this.at,
    required this.success,
    this.failure,
    this.message,
    this.fellBack = false,
    this.inputTokens,
    this.outputTokens,
  });
  final String providerId;
  final String providerName;
  final DateTime at;
  final bool success;
  final AiFailureKind? failure;
  final String? message;

  /// True when this failure caused the router to move to the next provider.
  final bool fellBack;
  final int? inputTokens;
  final int? outputTokens;
}

/// Tries providers in priority order, applying the failure policy:
///  - auth: never retried; provider is parked until a new router is built (i.e. the user edits it)
///  - rateLimit/timeout: up to [maxRetries] retries with exponential backoff, then fall back
///  - quota/network/server/unknown: fall back immediately
///  - badRequest (incl. unsupported model): our request is wrong, falling back would not help - throw
/// Fallback never forwards personal data: a provider is skipped unless the user
/// allowed every [DataClass] the request carries.
class ProviderRouter {
  ProviderRouter(
    this.providers, {
    this.allowedData = const {},
    this.baseDelay = const Duration(seconds: 1),
    this.maxRetries = 2,
    this.onEvent,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? clock,
  }) : _sleep = sleep ?? Future.delayed,
       _now = clock ?? DateTime.now;

  final List<AiProvider> providers;

  /// providerId -> data classes the user permits that provider to receive.
  final Map<String, Set<DataClass>> allowedData;
  final Duration baseDelay;
  final int maxRetries;
  final void Function(ProviderEvent)? onEvent;
  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;
  final Set<String> _parked = {};

  /// Skipped providers and why - surfaced to the user, never silent.
  final List<String> notices = [];

  void _emit(
    AiProvider p, {
    required bool ok,
    AiException? e,
    bool fellBack = false,
    AiResponse? r,
  }) => onEvent?.call(
    ProviderEvent(
      providerId: p.id,
      providerName: p.displayName,
      at: _now(),
      success: ok,
      failure: e?.kind,
      message: e?.message,
      fellBack: fellBack,
      inputTokens: r?.inputTokens,
      outputTokens: r?.outputTokens,
    ),
  );

  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
    Set<DataClass> dataClasses = const {},
    AiStreamListener? stream,
    String? prefer,
  }) async {
    AiException? last;
    var skippedForPrivacy = false;
    // Last gate: payment and identity data are removed, phone numbers and e-mails become placeholders.
    messages = PrivacyShield.instance.shieldMessages(messages);
    if (systemPrompt != null) systemPrompt = PrivacyShield.instance.redact(systemPrompt);
    // A preferred provider (task routing) goes first; the rest keep their priority order.
    final order = [
      ...providers.where((p) => p.id == prefer),
      ...providers.where((p) => p.id != prefer),
    ];
    for (var i = 0; i < order.length; i++) {
      final p = order[i];
      final hasNext = i < order.length - 1;
      if (_parked.contains(p.id)) continue;
      final allowed = allowedData[p.id] ?? const <DataClass>{};
      if (!allowed.containsAll(dataClasses)) {
        skippedForPrivacy = true;
        notices.add(
          '${p.displayName} skipped: you have not allowed it to receive ${dataClasses.difference(allowed).map((e) => e.name).join(', ')} data.',
        );
        continue;
      }
      for (var attempt = 0; ; attempt++) {
        try {
          final r = (stream != null && p is StreamingProvider)
              ? await (p as StreamingProvider).generateStreaming(
                  messages: messages,
                  systemPrompt: systemPrompt,
                  tools: tools,
                  listener: stream,
                )
              : await p.generate(
                  messages: messages,
                  systemPrompt: systemPrompt,
                  tools: tools,
                );
          _emit(p, ok: true, r: r);
          return r;
        } on AiException catch (e) {
          last = e;
          if (e.kind == AiFailureKind.badRequest) {
            _emit(p, ok: false, e: e);
            rethrow;
          }
          if (e.kind == AiFailureKind.auth) {
            _parked.add(p.id);
            _emit(p, ok: false, e: e, fellBack: hasNext);
            notices.add(
              '${p.displayName}: authentication failed - check the API key.',
            );
            break;
          }
          final retryable =
              e.kind == AiFailureKind.rateLimit ||
              e.kind == AiFailureKind.timeout;
          if (retryable && attempt < maxRetries) {
            _emit(p, ok: false, e: e);
            await _sleep(baseDelay * (1 << attempt)); // 1x, 2x, 4x …
            continue;
          }
          _emit(p, ok: false, e: e, fellBack: hasNext);
          if (hasNext)
            notices.add(
              '${p.displayName} failed (${e.kind.name}); trying next provider.',
            );
          break;
        }
      }
    }
    if (last == null && skippedForPrivacy) {
      throw AiException(
        AiFailureKind.unknown,
        'This conversation now contains your ${dataClasses.map((e) => e.name).join(', ')} data, and no enabled provider is allowed to receive it. Allow it in Providers > (provider) > Private data, or start a new conversation.',
      );
    }
    throw last ??
        AiException(
          AiFailureKind.auth,
          'No AI provider is configured or available.',
        );
  }
}
