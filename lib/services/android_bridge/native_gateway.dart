import 'bridge.g.dart';

class NativeOutcome {
  const NativeOutcome({
    required this.ok,
    this.data = const {},
    this.errorCode,
    this.message,
  });
  final bool ok;
  final Map<String, String> data;
  final String? errorCode;
  final String? message;
}

/// What the rest of the app depends on; the Pigeon implementation is one
/// swappable binding (tests inject their own).
abstract class NativeGateway {
  Future<NativeOutcome> execute(
    String skill,
    String action, [
    Map<String, String> params = const {},
  ]);
  Future<String> ping();
}

class PigeonNativeGateway implements NativeGateway {
  PigeonNativeGateway([NativeBridge? bridge]) : _b = bridge ?? NativeBridge();
  final NativeBridge _b;

  @override
  Future<String> ping() => _b.ping();

  @override
  Future<NativeOutcome> execute(
    String skill,
    String action, [
    Map<String, String> params = const {},
  ]) async {
    try {
      final r = await _b.execute(
        NativeRequest(skill: skill, action: action, params: params),
      );
      return NativeOutcome(
        ok: r.ok,
        data: r.data,
        errorCode: r.errorCode,
        message: r.message,
      );
    } catch (e) {
      return NativeOutcome(
        ok: false,
        errorCode: 'bridge_error',
        message: e.toString(),
      );
    }
  }
}
