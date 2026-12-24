import 'package:orbit/skills/models/skill.dart';

import '../providers/ai_provider.dart' show DataClass;

/// Structured outcome of a tool. Success is decided here, never by LLM text.
class ToolResult {
  const ToolResult.success(this.data)
    : ok = true,
      errorCode = null,
      message = null;
  const ToolResult.failure(this.errorCode, this.message)
    : ok = false,
      data = const {};

  final bool ok;
  final Map<String, dynamic> data;
  final String? errorCode;
  final String? message;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    if (ok) ...data,
    if (!ok) 'error': errorCode,
    if (!ok) 'message': message,
  };
}

typedef ToolHandler = Future<ToolResult> Function(Map<String, dynamic> args);

/// A capability the model may call. Registered in Dart by the app; skills
/// only reference tools by id.
class ToolDefinition {
  const ToolDefinition({
    required this.id,
    required this.description,
    required this.parameters,
    required this.handler,
    this.sensitivity = Sensitivity.low,
    this.dataClass,
    this.capability,
    this.outputSchema,
    this.timeout = const Duration(seconds: 20),
    this.retries = 0,
    this.dedupeWindow = const Duration(seconds: 10),
    this.sensitivityFor,
  });

  final String id;
  final String description;

  /// JSON-schema object (`type: object`, `properties`, `required`).
  final Map<String, dynamic> parameters;
  final Sensitivity sensitivity;

  /// Risk of one specific call (e.g. tapping "Delete" is high, tapping "Search" is low).
  /// [sensitivity] stays the ceiling used when the user asks to confirm everything.
  final Sensitivity Function(Map<String, dynamic> args)? sensitivityFor;

  /// Set when the tool's RESULT contains personal data. Once such a result is
  /// in the conversation, only providers the user allowed for that data class
  /// may receive further requests.
  final DataClass? dataClass;

  /// What the user can switch off in the Permission center (null = nothing special).
  final String? capability;

  /// Documents the shape of a successful result (informational; shown in tool details).
  final Map<String, dynamic>? outputSchema;

  /// Hard limit for one execution, and how many times transient failures are retried.
  final Duration timeout;
  final int retries;

  /// A medium/high-risk call with identical arguments inside this window is not repeated.
  final Duration dedupeWindow;
  final ToolHandler handler;

  List<String> get requiredParams =>
      ((parameters['required'] as List?) ?? const []).cast<String>();
}
