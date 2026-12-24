import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';

/// Whether the user has enabled Orbive's Accessibility service (needed for
/// typing/tapping in other apps). Only the user can enable it, in system settings.
class AccessibilityController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => _read();

  Future<bool> _read() async {
    final r = await ref
        .read(nativeGatewayProvider)
        .execute('system', 'accessibility_status');
    return r.data['enabled'] == 'true';
  }

  Future<void> refresh() async => state = AsyncData(await _read());

  Future<void> openSystemSettings() => ref
      .read(nativeGatewayProvider)
      .execute('system', 'accessibility_settings');
}

final accessibilityProvider =
    AsyncNotifierProvider<AccessibilityController, bool>(
      AccessibilityController.new,
    );
