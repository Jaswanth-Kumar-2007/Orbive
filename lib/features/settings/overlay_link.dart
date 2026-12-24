import '../../core/privacy_flag.dart';
import 'privacy_controller.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/agent/agent_session.dart';
import '../../services/reflex/reflex.dart';
import '../tasks/task_manager.dart';
import '../command_terminal/voice_controller.dart';

/// Keeps the floating orb's panel in step with the agent: pushes the status
/// line and runs Pause / Resume / Stop that the user taps on the orb.
/// Also turns a tapped scheduled-action notification into a queued task.
class OverlayLink {
  OverlayLink(this.ref) {
    _timer = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
    Future<void>.delayed(
      const Duration(seconds: 2),
      () => ref.read(voiceProvider.notifier).restore(),
    );
  }
  final Ref ref;
  late final Timer _timer;
  String _last = '';
  bool _busy = false;

  void dispose() => _timer.cancel();

  static String label(AgentSessionState s) {
    switch (s.phase) {
      case AgentPhase.thinking:
        return 'Thinking…';
      case AgentPhase.runningTool:
        return 'Running ${s.tool ?? 'tool'}';
      case AgentPhase.waitingApproval:
        return 'Waiting for your approval';
      case AgentPhase.paused:
        return 'Paused';
      default:
        return 'Idle';
    }
  }

  bool _pointerOn = false;

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      // Always on: the Quick Settings tile and the capsule read this state too.
      final gw = ref.read(nativeGatewayProvider);
      // Privacy mode can be switched on from the cursor notification while the app is in the background.
      final pm = await gw.execute('system', 'privacy_status');
      final isOn = pm.data['on'] == 'true';
      if (isOn != PrivacyFlag.on) await ref.read(privacyProvider.notifier).sync(isOn);
      if (isOn) return;
      final s = ref.read(agentSessionProvider);
      final v = ref.read(voiceProvider);
      final idle = !s.active && s.phase != AgentPhase.paused;
      // The pill shows what was heard, so a mis-hearing is obvious ("clear" then says it again).
      final said = v.held
          ? 'Paused. Say "resume"'
          : v.listening && v.partial.isNotEmpty
          ? '\u201c${v.partial}\u201d'
          : (s.active && v.heard.isNotEmpty ? '\u201c${v.heard}\u201d \u00b7 ${label(s)}' : null);
      final status = said ??
          (idle && !v.listening && v.error != null
              ? (v.error!.startsWith('Cleared') ? v.error! : "Didn't catch that")
              : (idle && v.listening ? 'Listening\u2026' : label(s)));
      final key =
          '$status|${s.active}|${s.phase == AgentPhase.paused}|${v.held}|${v.listening}|${v.live}|${v.awake}|${v.standby}|${s.steps}';
      if (key != _last) {
        _last = key;
        await gw.execute('system', 'overlay_update', {
          'status': status,
          'active': '${s.active}',
          'paused': '${s.phase == AgentPhase.paused || v.held}',
          'mic': '${v.listening}',
          'live': '${v.live}',
          'awake': '${v.awake}',
          'standby': '${v.standby}',
          'steps': '${s.steps}',
        });
      }
      // The arrow is on screen from the moment a session opens until it sleeps.
      // In cursor mode it stays even while the microphone sleeps; only turning cursor mode off removes it.
      final pos = await gw.execute('system', 'pointer_pos');
      if (v.live || v.awake || pos.data['mode'] == 'true') {
        // Bring it back, where it was, if the system removed it.
        if (pos.data['shown'] != 'true') {
          await gw.execute('system', 'pointer_move', {
            'fx': pos.data['fx'] ?? '0.5',
            'fy': pos.data['fy'] ?? '0.58',
            'ms': '600',
            'note': status == 'Idle' ? '' : status,
          });
        }
        _pointerOn = true;
      } else if (_pointerOn) {
        _pointerOn = false;
        await gw.execute('system', 'pointer_hide');
      }
      final a = await gw.execute('system', 'overlay_consume_action');
      final term = ref.read(terminalProvider.notifier);
      switch (a.data['action']) {
        case 'pause':
          await ref.read(voiceProvider.notifier).hold();
        case 'resume':
          await ref.read(voiceProvider.notifier).release();
        case 'stop':
          term.stop();
          Reflex.cancelAuto();
        case 'orb_tap':
          await ref.read(voiceProvider.notifier).orbTap();
        case 'mode_off':
          await ref.read(voiceProvider.notifier).sleep();
        case 'sleep':
          await ref.read(voiceProvider.notifier).sleep();
        case 'wake':
          await ref.read(voiceProvider.notifier).wake();
        case 'live_stop':
          await ref.read(voiceProvider.notifier).setLive(false);
      }
    } finally {
      _busy = false;
    }
  }

  /// A scheduled-action notification was tapped: queue its command as a task.
  /// It still goes through the same permissions and confirmations as typed commands.
  /// The Quick Settings tile asked for a Live session: open the Live screen
  /// and start the voice conversation. Screen sharing still needs your own tap.
  Future<bool> consumeLiveRequest() async {
    final r = await ref
        .read(nativeGatewayProvider)
        .execute('system', 'consume_live_request');
    if (r.data['live'] != 'true') return false;
    await ref.read(voiceProvider.notifier).setLive(true);
    return true;
  }

  Future<void> consumeCommand() async {
    final r = await ref
        .read(nativeGatewayProvider)
        .execute('system', 'consume_command');
    final c = (r.data['command'] ?? '').trim();
    if (c.isEmpty) return;
    await ref
        .read(taskManagerProvider.notifier)
        .enqueue(c, title: 'Scheduled: $c', source: 'schedule');
  }
}

final overlayLinkProvider = Provider<OverlayLink>((ref) {
  final l = OverlayLink(ref);
  ref.onDispose(l.dispose);
  return l;
});
