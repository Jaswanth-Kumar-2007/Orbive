import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';

/// Whether the user has approved screen sharing for the current Live session.
/// Starting opens Android's own consent dialog; nothing is captured before
/// the user accepts it, and [stop] ends it immediately.
class ScreenShareNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(refresh);
    return false;
  }

  Future<void> refresh() async {
    final r = await ref.read(nativeGatewayProvider).execute('screen', 'status');
    state = r.data['sharing'] == 'true';
  }

  Future<void> start() async {
    if (state) return;
    await ref
        .read(nativeGatewayProvider)
        .execute('system', 'screen_share_start');
    // The user answers the system dialog; wait for the service to report.
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await refresh();
      if (state) return;
    }
  }

  Future<void> stop() async {
    await ref
        .read(nativeGatewayProvider)
        .execute('system', 'screen_share_stop');
    state = false;
  }
}

final screenShareProvider = NotifierProvider<ScreenShareNotifier, bool>(
  ScreenShareNotifier.new,
);
