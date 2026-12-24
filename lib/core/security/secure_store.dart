import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secret storage abstraction (Android Keystore-backed in production).
abstract class SecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class KeystoreSecureStore implements SecureStore {
  KeystoreSecureStore([FlutterSecureStorage? s])
    : _s = s ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

/// Masks anything key-shaped before text reaches logs/history/UI.
String redactSecrets(String input) => input.replaceAllMapped(
  RegExp(
    r'(AIza[0-9A-Za-z_\-]{20,}|sk-[A-Za-z0-9_\-]{20,}|gsk_[A-Za-z0-9]{20,})',
  ),
  (m) => '${m[0]!.substring(0, 4)}…[redacted]',
);
