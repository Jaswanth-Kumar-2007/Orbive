import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../command_terminal/voice_controller.dart';

class OverlayState {
  const OverlayState({this.granted = false, this.running = false, this.error});
  final bool granted;
  final bool running;
  final String? error;
}

/// Cursor mode (native OverlayService + continuous voice). Never exposed to the AI.
class OverlayController extends AsyncNotifier<OverlayState> {
  @override
  Future<OverlayState> build() => _read();

  Future<OverlayState> _read() async {
    final r = await ref
        .read(nativeGatewayProvider)
        .execute('system', 'overlay_status');
    return OverlayState(
      granted: r.data['granted'] == 'true',
      running: r.data['running'] == 'true',
    );
  }

  Future<void> refresh() async => state = AsyncData(await _read());

  /// Hard reset for a stuck or doubled cursor: clears every cursor and drawing, drops the half-finished task, restarts the
  /// cursor service and brings back one clean cursor. Voice is stopped first so nothing keeps driving the old one.
  Future<void> hardReset() async {
    final gw = ref.read(nativeGatewayProvider);
    try {
      ref.read(terminalProvider.notifier).stop();
    } catch (_) {}
    await gw.execute('system', 'overlay_reset');
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await refresh();
  }

  /// Turning on needs the user-granted "Display over other apps" access; if it
  /// is missing we open the system screen and the user returns to flip the switch again.
  Future<void> setEnabled(bool on) async {
    final gw = ref.read(nativeGatewayProvider);
    if (!on) {
      // Remove the cursor first, so a slow or failing microphone shutdown can never leave it on screen.
      try {
        await gw.execute('system', 'overlay_stop');
      } finally {
        try {
          await ref.read(voiceProvider.notifier).sleep();
        } catch (_) {}
      }
    } else {
      var cur = await _read();
      if (!cur.granted) {
        await gw.execute('system', 'overlay_permission');
        return; // refresh() runs when the app resumes
      }
      final r = await gw.execute('system', 'overlay_start');
      if (!r.ok) {
        state = AsyncData(
          OverlayState(granted: cur.granted, running: false, error: r.message),
        );
        return;
      }
      await ref.read(voiceProvider.notifier).wake();
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await refresh();
  }
}

final overlayProvider = AsyncNotifierProvider<OverlayController, OverlayState>(
  OverlayController.new,
);
