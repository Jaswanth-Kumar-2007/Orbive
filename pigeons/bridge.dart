// Pigeon schema for the Dart <-> Kotlin bridge.
// Regenerate with:  dart run pigeon --input pigeons/bridge.dart
//
// Design: ONE envelope (skill, action, params) -> result. The native side
// holds an allowlist of (skill, action) pairs and rejects everything else, so
// the AI can never reach an arbitrary native method.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/services/android_bridge/bridge.g.dart',
    kotlinOut: 'android/app/src/main/kotlin/com/kjk/orbit/bridge/Bridge.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.kjk.orbit.bridge'),
  ),
)
class NativeRequest {
  NativeRequest({
    required this.skill,
    required this.action,
    required this.params,
  });
  String skill;
  String action;
  Map<String, String> params;
}

class NativeResult {
  NativeResult({
    required this.ok,
    required this.data,
    this.errorCode,
    this.message,
  });
  bool ok;

  /// Machine-readable failure reason, e.g. `unknown_action`, `app_not_found`.
  String? errorCode;
  String? message;
  Map<String, String> data;
}

@HostApi()
abstract class NativeBridge {
  /// Health check used by diagnostics.
  String ping();

  NativeResult execute(NativeRequest request);
}
