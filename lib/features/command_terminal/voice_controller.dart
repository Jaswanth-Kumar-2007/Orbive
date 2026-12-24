import '../../core/privacy_flag.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../services/reflex/foreground.dart';
import '../../services/reflex/reflex.dart';
import '../../app_state.dart';
import '../../core/language/indic_words.dart';
import '../../core/language/language.dart';
import '../../core/agent/agent_session.dart';
import '../../services/voice/voice_service.dart';

class VoiceState {
  const VoiceState({
    this.listening = false,
    this.level = 0,
    this.partial = '',
    this.error,
    this.live = false,
    this.heard = '',
    this.standby = false,
    this.awake = false,
    this.held = false,
  });
  final bool listening;
  final double level;
  final String partial;
  final String? error;

  /// Live conversation: the microphone reopens by itself after each phrase.
  final bool live;

  /// The last phrase that was sent (shown as the live transcript).
  final String heard;

  /// Always listening for "Hey Orbive" (the microphone stays open until you turn it off).
  final bool standby;

  /// Woken up: every phrase is a command. Ends only when you say "sleep" or tap Sleep.
  final bool awake;

  /// Paused by voice or the Pause button: everything is ignored until "resume".
  final bool held;

  VoiceState copy({
    bool? listening,
    double? level,
    String? partial,
    String? error,
    bool clearError = false,
    bool? live,
    String? heard,
    bool? standby,
    bool? awake,
    bool? held,
  }) => VoiceState(
    listening: listening ?? this.listening,
    level: level ?? this.level,
    partial: partial ?? this.partial,
    error: clearError ? null : (error ?? this.error),
    live: live ?? this.live,
    heard: heard ?? this.heard,
    standby: standby ?? this.standby,
    awake: awake ?? this.awake,
    held: held ?? this.held,
  );
}

/// Voice input. Tap the orb for one phrase, or start a live conversation where
/// the microphone reopens after every phrase. While a task runs the microphone
/// stays open, so anything you say is sent as a correction (the terminal turns
/// it into a steer). The microphone closes while Orbive speaks - this phone
/// recognizer cannot tell your voice from Orbive's - so to interrupt a spoken
/// reply, tap the orb.
class VoiceController extends Notifier<VoiceState> {
  final VoiceService _voice = VoiceService();
  bool _inited = false;
  bool _paused = false; // closed while speaking
  String _lastPartial = '';
  Timer? _watchdog;
  int _quiet = 0; // consecutive phrases with nothing heard
  Timer? _restart;
  static const _standbyKey = 'voice_standby';
  static const _sessionKey = 'voice_session_open';

  void _remember(bool open) => ref.read(secureStoreProvider).write(_sessionKey, open ? '1' : '0');

  // While a video or music app is in front, the open microphone makes the phone pause or mute it
  // (that is what stopped YouTube Shorts from playing). So the microphone closes there and opens only
  // when you tap the orb, for one phrase at a time.
  static final _mediaRe = RegExp(
    r'(youtube|netflix|amazon\.avod|hotstar|jio(cinema|tv)|spotify|instagram|primevideo|mxtech|vlc|tiktok|snapchat|wynk|gaana)',
    caseSensitive: false,
  );
  bool _media = false;
  bool _oneShot = false;
  bool _checkingMedia = false;

  Future<void> _mediaGuard() async {
    if (_checkingMedia) return;
    _checkingMedia = true;
    try {
      final pkg = await Foreground(ref.read(nativeGatewayProvider)).package() ?? '';
      final now = pkg != 'com.kjk.orbit' && _mediaRe.hasMatch(pkg);
      if (now == _media) return;
      _media = now;
      final n = ref.read(nativeGatewayProvider);
      if (now) {
        _restart?.cancel();
        if (!_oneShot && _voice.isListening) await _voice.cancel();
        if (!_oneShot) state = state.copy(listening: false, partial: '');
        n.execute('system', 'overlay_update', {'status': 'Video playing: mic off. Tap the orb to speak.'});
      } else {
        n.execute('system', 'overlay_update', {'status': 'Listening'});
        _scheduleReopen();
      }
    } finally {
      _checkingMedia = false;
    }
  }

  // The assistant's name, said on its own or after "hey / ok".
  static final _wakeRe = RegExp(
    r'\b(?:(?:hey|hi|ok|okay|hello)\s+)?(?:orbive|orbiv|orbyv|orbit|orb)\b[\s,.:!?-]*',
    caseSensitive: false,
  );
  static final _sleepRe = RegExp(
    r"^(?:(?:ok|okay|hey)\s+)?(?:orbive\s+|orbit\s+)?(?:go\s+to\s+sleep|sleep|stop\s+listening|that'?s\s+all|that\s+is\s+all)[.!\s]*$",
    caseSensitive: false,
  );

  /// "clear", "scratch that", "wrong"... throws away what is running and listens again.
  static final _clearRe = RegExp(
    r"^(?:(?:ok|okay|hey)\s+)?(?:orbive\s+|orbit\s+)?(?:clear(?:\s+(?:that|it|prompt))?|cancel(?:\s+that)?|scratch\s+that|ignore\s+that|never\s*mind|wrong|that'?s\s+wrong|no\s+no|start\s+over|say\s+again|try\s+again|reset)[.!\s]*$",
    caseSensitive: false,
  );

  static final _pauseRe = RegExp(
    r"^(?:(?:ok|okay|hey)\s+)?(?:orbive\s+|orbit\s+)?(?:pause|hold\s+on|hold\s+it|wait|wait\s+a\s+(?:moment|minute|second))[.!\s]*$",
    caseSensitive: false,
  );
  static final _resumeRe = RegExp(
    r"^(?:(?:ok|okay|hey)\s+)?(?:orbive\s+|orbit\s+)?(?:resume|continue|carry\s+on|go\s+on|go\s+ahead|unpause)[.!\s]*$",
    caseSensitive: false,
  );
  static final _stopRe = RegExp(
    r"^(?:(?:ok|okay|hey)\s+)?(?:orbive\s+|orbit\s+)?(?:stop|stop\s+(?:it|that|this|everything)|halt|abort)[.!\s]*$",
    caseSensitive: false,
  );

  @override
  VoiceState build() {
    ref.onDispose(() {
      _restart?.cancel();
      _watchdog?.cancel();
    });
    return const VoiceState();
  }

  Future<bool> _init() async {
    if (_inited) return true;
    // initialize() triggers the Android microphone permission dialog.
    _inited = await _voice.init(
      onError: _onError,
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          // Some recognisers end a phrase without ever sending the final result: use what was heard.
          final lost = _lastPartial.trim();
          _lastPartial = '';
          if (lost.isNotEmpty) {
            state = state.copy(listening: false, partial: '', heard: lost);
            _quiet = 0;
            _handle(lost);
          }
          if (state.listening) state = state.copy(listening: false);
          _scheduleReopen();
        }
      },
    );
    if (!_inited) {
      state = state.copy(
        live: false,
        error:
            'Speech recognition is unavailable. Allow the microphone and make sure a speech service (Google) is installed.',
      );
    }
    return _inited;
  }

  void _onError(String e) {
    if (e == 'error_permission') {
      state = state.copy(listening: false, live: false, error: _friendly(e));
      return;
    }
    if (state.live) {
      // Silence or no match is normal in a conversation: just keep listening.
      _quiet++;
      state = state.copy(listening: false);
      _scheduleReopen();
      return;
    }
    state = state.copy(listening: false, error: _friendly(e));
  }

  void _scheduleReopen() {
    if (!state.live || _paused) return;
    _restart?.cancel();
    final ms = (150 + _quiet * 50).clamp(150, 600); // reopen at once: the mic should feel always on
    _restart = Timer(Duration(milliseconds: ms), _open);
  }

  /// One tap: listen for one phrase (or stop). In live mode, tapping while
  /// Orbive speaks interrupts the speech and listens right away.
  Future<void> toggle() async {
    final speaker = ref.read(speakerProvider);
    if (speaker.speaking) {
      await speaker.stop();
      _paused = false;
      await _open();
      return;
    }
    if (state.listening) {
      await _voice.stop();
      state = state.copy(listening: false, partial: '');
      return;
    }
    if (!await _init()) return;
    await _open();
  }

  /// Start or end a live conversation.
  Future<void> setLive(bool on) async {
    if (on && PrivacyFlag.on) return; // privacy mode: the microphone never opens
    _restart?.cancel();
    if (!on) {
      _remember(false);
      _watchdog?.cancel();
      await _voice.cancel();
      await ref.read(speakerProvider).stop();
      _paused = false;
      _quiet = 0;
      state = state.copy(live: false, listening: false, partial: '', awake: false);
      if (!state.standby) ref.read(nativeGatewayProvider).execute('system', 'beep_guard', {'on': 'false'});
      return;
    }
    if (!await _init()) return;
    _remember(true);
    _paused = false;
    _quiet = 0;
    state = state.copy(live: true, clearError: true);
    // Always on: if the recogniser ever stops without telling us, open it again.
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 3), (_) {
      if (state.live) _mediaGuard();
      if (state.live && !_paused && !_voice.isListening) _open();
    });
    await _open();
  }

  Future<void> pauseForSpeech() async {
    _paused = true;
    _restart?.cancel();
    if (state.listening) {
      await _voice.cancel();
      state = state.copy(listening: false, partial: '');
    }
  }

  void resumeAfterSpeech() {
    _paused = false;
    _quiet = 0;
    _scheduleReopen();
  }

  Future<void> _open() async {
    if (PrivacyFlag.on) return;
    if (_voice.isListening || _paused) return;
    if (_media && !_oneShot) return;
    if (state.live || state.standby) {
      // Silence the recogniser's start/stop sounds while the mic is kept open.
      ref.read(nativeGatewayProvider).execute('system', 'beep_guard', {'on': 'true'});
    }
    ref.read(speakerProvider).stop(); // talking interrupts spoken replies
    state = state.copy(listening: true, partial: '', clearError: true);
    try {
      await _voice.listen(
        patient: state.live || state.standby,
        localeId: ref.read(languageProvider).speechLocale,
        onLevel: (l) => state = state.copy(listening: true, level: l),
        onResult: (text, isFinal) {
          if (!isFinal) {
            _lastPartial = text;
            state = state.copy(listening: true, partial: text);
            return;
          }
          _lastPartial = '';
          _oneShot = false;
          final t = text.trim();
          state = state.copy(
            listening: false,
            partial: '',
            heard: t.isEmpty ? null : t,
          );
          if (t.isEmpty) {
            _quiet++;
            return;
          }
          _quiet = 0;
          _handle(t);
        },
      );
    } catch (e) {
      state = state.copy(listening: false, error: 'Voice error: $e');
    }
  }

  /// Routes one finished phrase: sleep, wake word, or a command.
  void _handle(String heard) {
    final t = SpeechLexicon.fix(heard);
    final term = ref.read(terminalProvider.notifier);
    if (state.held) {
      // Paused: only "resume" (or sleep) gets through.
      if (_resumeRe.hasMatch(t.trim()) || IndicControls.matches(Control.resume, t)) {
        release();
      } else if (_sleepRe.hasMatch(t.trim()) || IndicControls.matches(Control.sleep, t)) {
        sleep();
      }
      return;
    }
    // A message is waiting for "continue" or "cancel": that answer comes before every other meaning.
    if (VoiceConfirm.offer(t)) return;
    if ((_resumeRe.hasMatch(t.trim()) || IndicControls.matches(Control.resume, t)) && ref.read(agentSessionProvider).phase == AgentPhase.paused) {
      term.resume();
      return;
    }
    if (_pauseRe.hasMatch(t.trim()) || IndicControls.matches(Control.pause, t)) {
      hold();
      return;
    }
    if (_stopRe.hasMatch(t.trim()) || IndicControls.matches(Control.stop, t)) {
      term.stop();
      ref.read(speakerProvider).stop();
      Reflex.cancelAuto();
      state = state.copy(error: 'Stopped.');
      return;
    }
    if (_clearRe.hasMatch(t.trim()) || IndicControls.matches(Control.clear, t)) {
      ref.read(terminalProvider.notifier).stop();
      Reflex.cancelAuto();
      ref.read(speakerProvider).stop();
      state = state.copy(error: 'Cleared. Say it again.');
      return;
    }
    if (_sleepRe.hasMatch(t.trim()) || IndicControls.matches(Control.sleep, t)) {
      sleep();
      return;
    }
    if (state.standby && !state.awake) {
      final m = _wakeRe.firstMatch(t);
      if (m == null) return; // not meant for Orbive: ignore it, keep listening
      state = state.copy(awake: true);
      final rest = t.substring(m.end).trim();
      if (rest.isNotEmpty && !_sleepRe.hasMatch(rest)) {
        ref.read(terminalProvider.notifier).send(rest);
      }
      return;
    }
    ref.read(terminalProvider.notifier).send(t);
  }

  /// Pause: a running task is paused, and nothing new is acted on until "resume".
  Future<void> hold() async {
    ref.read(terminalProvider.notifier).pause();
    ref.read(speakerProvider).stop();
    state = state.copy(held: true);
  }

  Future<void> release() async {
    ref.read(terminalProvider.notifier).resume();
    state = state.copy(held: false);
  }

  /// Back to sleep. With standby on it keeps listening for "Hey Orbive"; otherwise it stops.
  Future<void> sleep() async {
    ref.read(terminalProvider.notifier).stop();
    state = state.copy(awake: false, held: false);
    if (!state.standby) await setLive(false);
  }

  Future<void> wake() async {
    if (!state.standby && !state.live) {
      await setLive(true);
    }
    state = state.copy(awake: true);
  }

  /// The floating orb was tapped (or the in-app orb): wake up if standing by, sleep if awake,
  /// otherwise listen for one phrase.
  Future<void> orbTap() async {
    // While something is being carried out, a tap on the orb cancels it.
    if (ref.read(agentSessionProvider).active || Reflex.isAutoScrolling) {
      ref.read(terminalProvider.notifier).stop();
      Reflex.cancelAuto();
      ref.read(speakerProvider).stop();
      return;
    }
    if (state.standby) {
      if (state.awake) {
        await sleep();
      } else {
        state = state.copy(awake: true);
        if (!state.listening) await _open();
      }
      return;
    }
    final speaker = ref.read(speakerProvider);
    if (_media && state.live) {
      // A video is playing: listen for exactly one phrase, then close the microphone again.
      if (speaker.speaking) await speaker.stop();
      _oneShot = true;
      _paused = false;
      await _open();
      return;
    }
    if (state.live || state.listening) {
      // A second tap while it is listening ends the session (or just interrupts Orbive's speech).
      if (speaker.speaking) {
        await speaker.stop();
        _paused = false;
        await _open();
        return;
      }
      await setLive(false);
      return;
    }
    // One tap starts a session that stays open for as many commands as you like, with no timeout.
    // It ends when you say "sleep" or tap again.
    if (speaker.speaking) await speaker.stop();
    state = state.copy(awake: true);
    await setLive(true);
  }

  /// Always-listening switch (saved). Turning it on opens the microphone and keeps it open.
  Future<void> setStandby(bool on, {bool save = true}) async {
    if (save) {
      final st = ref.read(secureStoreProvider);
      await st.write(_standbyKey, on ? '1' : '0');
    }
    if (!on) {
      state = state.copy(standby: false, awake: false);
      await setLive(false);
      return;
    }
    state = state.copy(standby: true, awake: false);
    await setLive(true);
  }

  Future<void> restore() async {
    final v = await ref.read(secureStoreProvider).read(_standbyKey);
    if (v == '1' && !state.standby) await setStandby(true, save: false);
    // It was listening when the app last ran: carry on, no tap needed. The cursor alone never opens the microphone.
    final open = await ref.read(secureStoreProvider).read(_sessionKey) == '1';
    final o = await ref.read(nativeGatewayProvider).execute('system', 'overlay_status');
    if (open && o.data['running'] == 'true' && !state.live && !state.standby) await wake();
  }

  String _friendly(String e) => switch (e) {
    'error_no_match' => "I didn't catch that. Say it again.",
    'error_speech_timeout' => 'No speech heard.',
    'error_permission' => 'Microphone permission is required for voice.',
    _ => 'Voice error: $e',
  };
}

final voiceProvider = NotifierProvider<VoiceController, VoiceState>(
  VoiceController.new,
);
