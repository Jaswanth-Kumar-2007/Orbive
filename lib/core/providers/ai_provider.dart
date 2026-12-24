// Provider-neutral AI types. The agent only ever sees these.

class ToolSpec {
  const ToolSpec(this.name, this.description, this.parameters);
  final String name;
  final String description;
  final Map<String, dynamic> parameters;
}

class ToolCall {
  const ToolCall(this.name, this.args, {this.id});
  final String name;
  final Map<String, dynamic> args;

  /// Provider-assigned (or engine-assigned) id that pairs a call with its result.
  final String? id;
}

enum ChatRole { user, model, tool }

class ChatMessage {
  const ChatMessage.user(this.text)
    : role = ChatRole.user,
      toolCalls = const [],
      toolName = null,
      toolCallId = null,
      toolResult = null,
      rawFrom = null,
      raw = null;

  /// A model turn. [raw] is the provider's own content object, replayed
  /// verbatim on the next request (some models require opaque fields such as
  /// thought signatures to be echoed back with function calls).
  /// [rawFrom] is the id of the provider that produced [raw]; another
  /// provider (after a fallback) must not replay it.
  const ChatMessage.model(
    this.text, {
    this.toolCalls = const [],
    this.raw,
    this.rawFrom,
  }) : role = ChatRole.model,
       toolName = null,
       toolCallId = null,
       toolResult = null;

  const ChatMessage.tool(this.toolName, this.toolResult, {this.toolCallId})
    : role = ChatRole.tool,
      text = '',
      toolCalls = const [],
      rawFrom = null,
      raw = null;

  final ChatRole role;
  final String text;
  final List<ToolCall> toolCalls;
  final String? toolName;
  final String? toolCallId;
  final Map<String, dynamic>? toolResult;
  final Map<String, dynamic>? raw;
  final String? rawFrom;
}

class AiResponse {
  const AiResponse({
    this.text = '',
    this.toolCalls = const [],
    this.raw,
    this.rawFrom,
    this.inputTokens,
    this.outputTokens,
  });
  final String text;
  final List<ToolCall> toolCalls;
  final Map<String, dynamic>? raw;
  final String? rawFrom;

  /// Reported by the provider when available; null otherwise (never guessed).
  final int? inputTokens;
  final int? outputTokens;
}

enum AiFailureKind {
  auth,
  rateLimit,
  quota,
  timeout,
  network,
  badRequest,
  server,
  unknown,
}

class AiException implements Exception {
  AiException(this.kind, this.message, {this.statusCode});
  final AiFailureKind kind;
  final String message;
  final int? statusCode;
  @override
  String toString() =>
      'AiException(${kind.name}${statusCode != null ? ' $statusCode' : ''}): $message';
}

/// Categories of personal data a request may carry. A provider only receives
/// a category the user has explicitly allowed for that provider.
enum DataClass { notifications, contacts, messages, calendar, screen, files, mail, call }

abstract class AiProvider {
  String get id;
  String get displayName;

  Future<AiResponse> generate({
    required List<ChatMessage> messages,
    String? systemPrompt,
    List<ToolSpec> tools = const [],
  });

  /// Cheap authenticated call; throws [AiException] on failure.
  Future<void> testConnection();

  /// Model ids this key can use (for the picker). May throw [AiException].
  Future<List<String>> listModels();
}
