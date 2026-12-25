import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/privacy_flag.dart';
import '../../services/cloud/remote_link.dart';
import '../command_terminal/voice_controller.dart';
import 'overlay_controller.dart';

/// Privacy mode: stops the cursor, the microphone, notification reading, the call assistant, screen sharing, the website
/// link and every background service, until you switch it off. See the native PrivacyMode for the part that works when
/// the app is closed.
class PrivacyController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final r = await ref.read(nativeGatewayProvider).execute('system', 'privacy_status');
    PrivacyFlag.on = r.data['on'] == 'true';
    if (PrivacyFlag.on) unawaited(_apply(true));
    return PrivacyFlag.on;
  }

  Future<void> set(bool on) async {
    final r = await ref.read(nativeGatewayProvider).execute('system', 'privacy_set', {'on': '$on'});
    final now = r.data['on'] == 'true';
    PrivacyFlag.on = now;
    // The switch follows the phone at once. Stopping the voice and telling the website can be slow or hang with no
    // network, so they run after, never in front of, the switch.
    state = AsyncData(now);
    unawaited(_apply(now));
  }

  /// The state was changed from outside the app (the notification button): bring this side in line.
  Future<void> sync(bool on) async {
    if (state.value == on && PrivacyFlag.on == on) return;
    PrivacyFlag.on = on;
    state = AsyncData(on);
    unawaited(_apply(on));
  }

  Future<void> _apply(bool on) async {
    if (on) {
      try {
        ref.read(terminalProvider.notifier).stop();
        final v = ref.read(voiceProvider.notifier);
        await v.setStandby(false);
        await v.setLive(false);
      } catch (_) {}
    }
    try {
      // No internet: do not wait for the website link, the phone is already private.
      await ref.read(remoteLinkProvider).privacyChanged().timeout(const Duration(seconds: 5));
    } catch (_) {}
    ref.read(overlayProvider.notifier).refresh();
  }
}

final privacyProvider = AsyncNotifierProvider<PrivacyController, bool>(PrivacyController.new);
