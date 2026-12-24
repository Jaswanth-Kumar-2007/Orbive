import 'package:dio/dio.dart';

import 'ai_provider.dart';

/// Maps transport/HTTP failures to the provider-neutral taxonomy. Messages
/// come from the response body only - never request headers - so a key cannot
/// leak into errors, logs or history.
AiException classifyHttpError(
  DioException e, {
  String? Function(dynamic body)? messageOf,
}) {
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return AiException(AiFailureKind.timeout, 'The request timed out.');
    case DioExceptionType.connectionError:
      return AiException(
        AiFailureKind.network,
        'No network connection to the provider.',
      );
    default:
      break;
  }
  final status = e.response?.statusCode;
  final body = e.response?.data;
  final msg =
      messageOf?.call(body) ?? _defaultMessage(body) ?? 'HTTP ${status ?? '?'}';
  final lower = msg.toLowerCase();

  if (status == 401 || status == 403) {
    return AiException(
      AiFailureKind.auth,
      'API key rejected: $msg',
      statusCode: status,
    );
  }
  if (status == 429) {
    final quota =
        lower.contains('insufficient_quota') ||
        lower.contains('exceeded your current quota') ||
        lower.contains('billing') ||
        lower.contains('credit');
    return AiException(
      quota ? AiFailureKind.quota : AiFailureKind.rateLimit,
      msg,
      statusCode: status,
    );
  }
  if (status == 402)
    return AiException(AiFailureKind.quota, msg, statusCode: status);
  if (status == 400 || status == 404 || status == 422) {
    return AiException(AiFailureKind.badRequest, msg, statusCode: status);
  }
  if (status != null && status >= 500)
    return AiException(
      AiFailureKind.server,
      msg,
      statusCode: status,
    ); // incl. 529 overloaded
  return AiException(AiFailureKind.unknown, msg, statusCode: status);
}

String? _defaultMessage(dynamic body) {
  if (body is Map) {
    final err = body['error'];
    if (err is Map && err['message'] is String) return err['message'] as String;
    if (err is String) return err;
    if (body['message'] is String) return body['message'] as String;
  }
  return null;
}
