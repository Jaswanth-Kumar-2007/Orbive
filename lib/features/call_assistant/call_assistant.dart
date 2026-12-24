import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/language/language.dart';
import '../../core/providers/ai_provider.dart';
import '../../services/voice/voice_service.dart';
import '../../services/android_bridge/native_gateway.dart';
import '../../services/appmap/app_map.dart';
import '../command_terminal/voice_controller.dart';

/// One person the assistant may answer for.
class AiCallRule {
  const AiCallRule({
    required this.name,
    required this.number,
    this.lang = AppLang.en,
    this.topic = '',
    this.count = 1,
    this.windowMin = 5,
    this.delaySec = 3,
  });
  final String name, number, topic;
  final AppLang lang;

  /// The number must have called this many times within [windowMin] minutes before it is answered.
  final int count, windowMin, delaySec;

  Map<String, dynamic> toJson() => {
    'name': name, 'number': number, 'lang': lang.code, 'topic': topic,
    'count': count, 'window_min': windowMin, 'delay_sec': delaySec,
  };

  static AiCallRule fromJson(Map<String, dynamic> j) => AiCallRule(
    name: '${j['name'] ?? ''}',
    number: '${j['number'] ?? ''}',
    lang: AppLang.fromCode('${j['lang']}') == AppLang.auto ? AppLang.en : AppLang.fromCode('${j['lang']}'),
    topic: '${j['topic'] ?? ''}',
    count: (j['count'] as num?)?.toInt() ?? 1,
    windowMin: (j['window_min'] as num?)?.toInt() ?? 5,
    delaySec: (j['delay_sec'] as num?)?.toInt() ?? 3,
  );
}

class AiCallLog {
  const AiCallLog(this.at, this.name, this.number, this.lang, this.summary, this.turns);
  final DateTime at;
  final String name, number, summary;
  final AppLang lang;
  final int turns;
  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 'name': name, 'number': number, 'lang': lang.code, 'summary': summary, 'turns': turns};
  static AiCallLog fromJson(Map<String, dynamic> j) => AiCallLog(
    DateTime.tryParse('${j['at']}') ?? DateTime.now(), '${j['name']}', '${j['number']}',
    AppLang.fromCode('${j['lang']}'), '${j['summary']}', (j['turns'] as num?)?.toInt() ?? 0);
}

class CallAssistantState {
  const CallAssistantState({this.enabled = false, this.rules = const [], this.log = const [], this.live, this.note = ''});
  final bool enabled;
  final List<AiCallRule> rules;
  final List<AiCallLog> log;

  /// Who the assistant is talking to right now (null when idle) and the last thing said.
  final String? live;
  final String note;

  CallAssistantState copy({bool? enabled, List<AiCallRule>? rules, List<AiCallLog>? log, String? live, bool clearLive = false, String? note}) =>
      CallAssistantState(
        enabled: enabled ?? this.enabled, rules: rules ?? this.rules, log: log ?? this.log,
        live: clearLive ? null : (live ?? this.live), note: note ?? this.note);
}

/// Answers calls from numbers you list, talks to the caller in the language you set for them,
/// and thinks with your AI provider using the topic you wrote. Android gives apps no direct access
/// to call audio, so the caller is heard through the loudspeaker and the assistant's voice is
/// played the same way. The assistant says up front that it is an AI. No audio is recorded or
/// stored: only a short written summary stays on the phone.
/// 'call' = speak on the in-call audio path; anything else = ordinary media on the loudspeaker.
const voiceRouteKey = 'call_voice_route';

class CallAssistant extends Notifier<CallAssistantState> {
  static const _key = 'call_ai_v1';
  Timer? _poll;
  bool _busy = false;

  @override
  CallAssistantState build() {
    _load();
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) => _tick());
    ref.onDispose(() => _poll?.cancel());
    return const CallAssistantState();
  }

  Future<void> _load() async {
    final raw = await ref.read(secureStoreProvider).read(_key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = state.copy(
        enabled: j['enabled'] == true,
        rules: [for (final r in (j['rules'] as List? ?? const [])) AiCallRule.fromJson(r as Map<String, dynamic>)],
        log: [for (final l in (j['log'] as List? ?? const [])) AiCallLog.fromJson(l as Map<String, dynamic>)],
      );
      await _push();
    } catch (_) {}
  }

  Future<void> _save() async {
    await ref.read(secureStoreProvider).write(_key, jsonEncode({
      'enabled': state.enabled,
      'rules': [for (final r in state.rules) r.toJson()],
      'log': [for (final l in state.log.take(40)) l.toJson()],
    }));
    await _push();
  }

  Future<void> _push() => ref.read(nativeGatewayProvider).execute('system', 'call_ai_set', {
    'config': jsonEncode({'enabled': state.enabled, 'rules': [for (final r in state.rules) r.toJson()]}),
  });

  Future<void> setEnabled(bool v) async {
    state = state.copy(enabled: v);
    await _save();
  }

  Future<void> upsert(AiCallRule r, {int? index}) async {
    final list = [...state.rules];
    if (index == null) {
      list.add(r);
    } else {
      list[index] = r;
    }
    state = state.copy(rules: list);
    await _save();
  }

  Future<void> remove(int i) async {
    state = state.copy(rules: [...state.rules]..removeAt(i));
    await _save();
  }

  Future<void> clearLog() async {
    state = state.copy(log: const []);
    await _save();
  }

  // ---- calls -------------------------------------------------------------------

  bool _ended = false;

  Future<void> _tick() async {
    if (!state.enabled && !_busy) return;
    final r = await ref.read(nativeGatewayProvider).execute('system', 'call_ai_poll', {});
    final e = (r.data['event'] ?? '').split('|');
    if (e.length < 4 || e[0].isEmpty) return;
    final idx = int.tryParse(e[1]) ?? -1;
    if (e[0] == 'ended') {
      _ended = true;
      return;
    }
    // An old event (the app was not running when the call came) must never make the phone talk to an empty room.
    final age = DateTime.now().millisecondsSinceEpoch - (int.tryParse(e[3]) ?? 0);
    if (e[0] != 'answered' || _busy || age > 20000 || idx < 0 || idx >= state.rules.length) return;
    if (!await _inCall()) return;
    _busy = true;
    _ended = false;
    final voice = ref.read(voiceProvider.notifier);
    // Commands are not taken from the microphone while a caller is on the line.
    await voice.pauseForSpeech();
    var quiet = 0;
    final watch = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (await _inCall()) {
        quiet = 0;
      } else if (++quiet >= 2) {
        _ended = true;
      }
    });
    final rule = state.rules[idx];
    try {
      await _session(rule);
    } catch (x) {
      await _log(rule, 'The assistant stopped because of an error: $x', 0);
    } finally {
      // Whatever happened, the call is ended and the phone is put back as it was.
      await _hangUp();
      watch.cancel();
      await ref.read(nativeGatewayProvider).execute('system', 'call_ai_speaker', {'on': 'false'});
      voice.resumeAfterSpeech();
      _busy = false;
      state = state.copy(clearLive: true);
    }
  }

  Future<bool> _inCall() async =>
      (await ref.read(nativeGatewayProvider).execute('system', 'call_state', {})).data['in_call'] == 'true';

  Future<void> _hangUp() async {
    for (var i = 0; i < 4 && !_ended; i++) {
      final r = await ref.read(nativeGatewayProvider).execute('system', 'call_decline', {});
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (r.ok && !await _inCall()) _ended = true;
    }
  }

  /// Said when no AI provider can be used: still useful to the caller, and true.
  static const _noAi = {
    AppLang.en: 'Hello. This is an automated assistant answering for the owner of this phone. They cannot take the call right now. Please send a message or call again later. Goodbye.',
    AppLang.te: 'నమస్కారం. ఈ ఫోన్ యజమాని తరఫున ఆటోమేటిక్ అసిస్టెంట్ మాట్లాడుతోంది. వారు ఇప్పుడు కాల్ తీసుకోలేరు. దయచేసి మెసేజ్ పంపండి లేదా తర్వాత మళ్లీ కాల్ చేయండి. ధన్యవాదాలు.',
    AppLang.hi: 'नमस्ते। इस फ़ोन के मालिक की ओर से ऑटोमेटिक असिस्टेंट बोल रही है। वे अभी कॉल नहीं ले सकते। कृपया संदेश भेजें या बाद में फिर कॉल करें। धन्यवाद।',
  };

  static const _sorry = {
    AppLang.en: 'Sorry, I am not able to help right now. Please call again later. Goodbye.',
    AppLang.te: 'క్షమించండి, నేను ఇప్పుడు సహాయం చేయలేకపోతున్నాను. దయచేసి కొంతసేపటి తర్వాత మళ్లీ కాల్ చేయండి. ధన్యవాదాలు.',
    AppLang.hi: 'माफ़ कीजिए, मैं अभी मदद नहीं कर पा रही हूँ। कृपया थोड़ी देर बाद फिर से कॉल करें। धन्यवाद।',
  };
  /// A call is never left open for longer than this.
  static const _maxCall = Duration(minutes: 3);
  static const _timeUp = {
    AppLang.en: 'I have to end the call now. I will pass your message on. Goodbye.',
    AppLang.te: 'నేను ఇప్పుడు కాల్ ముగించాలి. మీ సందేశాన్ని తెలియజేస్తాను. ధన్యవాదాలు.',
    AppLang.hi: 'मुझे अब कॉल समाप्त करनी होगी। मैं आपका संदेश पहुँचा दूँगी। धन्यवाद।',
  };
  static const _noHear = {
    AppLang.en: 'I cannot hear you on this line. Please send a message instead and the owner will see it. Goodbye.',
    AppLang.te: 'ఈ కాల్‌లో మీ మాట నాకు వినిపించడం లేదు. దయచేసి మెసేజ్ పంపండి, వారు చూస్తారు. ధన్యవాదాలు.',
    AppLang.hi: 'इस कॉल पर मुझे आपकी आवाज़ नहीं आ रही। कृपया संदेश भेजें, वे देख लेंगे। धन्यवाद।',
  };

  String _prompt(AiCallRule r) {
    final langName = switch (r.lang) { AppLang.te => 'Telugu', AppLang.hi => 'Hindi', _ => 'English' };
    return '''You are Orbive, an AI voice assistant answering a phone call on behalf of the phone's owner. The caller is ${r.name.isEmpty ? 'a person the owner listed' : r.name}.
Speak ONLY in $langName (use ${r.lang == AppLang.te ? 'Telugu script' : r.lang == AppLang.hi ? 'Devanagari script' : 'plain English'}); if the caller switches language, you may follow them, but keep technical words and names as they are.
Open by saying clearly that you are an AI assistant answering for the owner, then ask how you can help.
Topic and what you are allowed to talk about (set by the owner):
${r.topic.trim().isEmpty ? 'Take a message and ask when and how the owner can call back.' : r.topic.trim()}
Rules: keep every turn to one or two short sentences, because your words are spoken aloud. Never share private information, passwords, codes or the owner's whereabouts beyond what the topic allows. Never agree to payments, promises or commitments for the owner; take a message instead. If you are unsure, say you will pass the message on. When the conversation is finished, say goodbye and add the word [END] at the very end.''';
  }

  /// Android's Telecom owns the call audio route, so an app's own speakerphone request is often ignored in a
  /// phone call. The Phone app's own "Speaker" button is the supported way, and Orbive's Accessibility service
  /// can press it. Returns what happened, for the call log.
  static final _callScreen = RegExp(r'incallui|dialer|telecom|\.phone$|whatsapp', caseSensitive: false);

  Future<String> _ensureSpeaker(NativeGateway gw) async {
    var seen = '';
    await gw.execute('system', 'call_show', {});
    for (var i = 0; i < 9 && !_ended; i++) {
      final o = await gw.execute('accessibility-control', 'observe', {});
      if (o.ok) {
        final obs = ScreenObs.parse(o.data);
        if (!_callScreen.hasMatch(obs.package)) {
          seen = 'the call screen was not in front (${obs.package})';
          await gw.execute('system', 'call_show', {});
          await Future<void>.delayed(const Duration(milliseconds: 600));
          continue;
        }
        final buttons = [for (final e in obs.els) if (e.role.contains('Button') || e.tappable) e.label.trim()].where((l) => l.isNotEmpty && l.length < 24 && !RegExp(r'\d{4}').hasMatch(l)).take(14).toList();
        seen = '${obs.package}: ${buttons.join(', ')}';
        for (final e in obs.els) {
          final l = e.label.trim().toLowerCase();
          if (!l.contains('speaker') && !l.contains('స్పీకర్') && !l.contains('स्पीकर')) continue;
          // "Speaker off" / "Speaker mode on" are the labels when it is already on.
          if (e.flags.contains('checked') || e.flags.contains('selected') || RegExp(r'speaker (off|mode on)|turn off').hasMatch(l)) return 'Speaker was already on.';
          if (RegExp(r'^(speaker|speakerphone|loudspeaker|speaker phone|స్పీకర్|स्पीकर)$').hasMatch(l)) {
            final r = e.tappable
                ? await gw.execute('accessibility-control', 'tap_element', {'id': e.id, 'epoch': obs.epoch})
                : await gw.execute('accessibility-control', 'tap', {'fx': e.fx.toStringAsFixed(3), 'fy': e.fy.toStringAsFixed(3)});
            return r.ok ? 'Pressed the Phone app\'s Speaker button.' : 'Could not press Speaker (${r.errorCode}).';
          }
        }
      } else {
        seen = 'screen not readable (${o.errorCode})';
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    return 'Speaker not switched on: $seen.';
  }

  Future<void> _session(AiCallRule rule) async {
    final gw = ref.read(nativeGatewayProvider);
    final engine = ref.read(agentEngineProvider);
    final tag = rule.lang.ttsTag ?? 'en-IN';
    state = state.copy(live: rule.name.isEmpty ? rule.number : rule.name, note: 'Connecting…');
    await gw.execute('system', 'call_ai_speaker', {'on': 'true'});
    final stt = VoiceService();
    final ready = await stt.init();
    final history = <ChatMessage>[];
    final transcript = StringBuffer();
    var turns = 0, deaf = 0;
    final clock = Stopwatch()..start();
    final route = await ref.read(secureStoreProvider).read(voiceRouteKey) == 'call' ? 'call' : 'media';

    Future<void> say(String text) async {
      if (_ended) return;
      state = state.copy(note: text);
      transcript.writeln('Assistant: $text');
      // Spoken on the in-call audio path at full call volume through the loudspeaker, not as ordinary media.
      await gw.execute('system', 'call_ai_say', {'text': text.replaceAll(RegExp(r'[*_`#>]'), ''), 'lang': tag, 'rate': '0.95', 'route': route});
      await Future<void>.delayed(const Duration(milliseconds: 400));
      for (var i = 0; i < 200 && !_ended; i++) {
        final st = await gw.execute('system', 'call_ai_say_state', {});
        if (st.data['speaking'] != 'true') break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }

    Future<String> listen() async {
      if (!ready) return '';
      final done = Completer<String>();
      var last = '';
      try {
        await stt.listen(
          localeId: rule.lang.speechLocale,
          patient: true,
          onLevel: (_) {},
          onResult: (t, fin) {
            last = t;
            if (fin && !done.isCompleted) done.complete(t);
          },
        );
      } catch (_) {
        return '';
      }
      final r = await done.future.timeout(const Duration(seconds: 15), onTimeout: () => last);
      await stt.cancel();
      return r.trim();
    }

    var why = 'no AI provider is set up';
    Future<String?> think() async {
      if (engine == null) return null;
      try {
        final r = await engine.router.generate(
          messages: history,
          systemPrompt: _prompt(rule),
          dataClasses: const {DataClass.call},
        );
        return r.text.trim();
      } on AiException catch (e) {
        why = e.message;
        return null;
      } catch (e) {
        why = '$e';
        return null;
      }
    }

    history.add(ChatMessage.user('[The call just connected. Begin.]'));
    // Think while the loudspeaker is being switched on, so the caller waits as little as possible.
    final first = think().timeout(const Duration(seconds: 12), onTimeout: () {
      why = 'the AI provider took too long';
      return null;
    });
    final spk = await _ensureSpeaker(gw);
    final audioInfo = (await gw.execute('system', 'call_ai_audio_info', {})).data['info'] ?? '';
    final routeNote = '[Audio route: $spk $audioInfo]';
    var reply = await first;
    if (reply == null || reply.isEmpty) {
      await say(_noAi[rule.lang]!);
      await _log(rule, 'No conversation: $why. The caller got a short message instead.\n$routeNote', turns);
      return;
    }
    while (!_ended && turns < 24) {
      if (clock.elapsed > _maxCall) {
        await say(_timeUp[rule.lang]!);
        break;
      }
      final finished = reply!.contains('[END]');
      final spoken = reply.replaceAll('[END]', '').trim();
      history.add(ChatMessage.model(spoken));
      await say(spoken);
      if (finished) break;
      if (_ended) break;
      final heard = await listen();
      if (_ended) break;
      if (heard.isEmpty) {
        deaf++;
        if (deaf >= 2) {
          await say(_noHear[rule.lang]!);
          break;
        }
        history.add(ChatMessage.user('[The caller said nothing I could hear.]'));
      } else {
        deaf = 0;
        transcript.writeln('Caller: $heard');
        state = state.copy(note: '“$heard”');
        history.add(ChatMessage.user(SpeechLexicon.fix(heard)));
      }
      turns++;
      reply = await think();
      if (reply == null || reply.isEmpty) {
        await say(_sorry[rule.lang]!);
        break;
      }
    }
    await _hangUp();
    var summary = 'The assistant spoke but could not hear the caller. Android may not let speech recognition listen during a call.';
    if (turns > deaf && engine != null && transcript.isNotEmpty) {
      try {
        final r = await engine.router.generate(
          messages: [ChatMessage.user(transcript.toString())],
          systemPrompt:
              'Summarise this phone call for the owner in English in at most 4 short lines: who called, what they wanted, any message, and what the owner should do next.',
          dataClasses: const {DataClass.call},
        );
        summary = r.text.trim();
      } catch (_) {
        summary = 'Call finished (summary unavailable).';
      }
    }
    await _log(rule, '$summary\n$routeNote', turns);
  }

  Future<void> _log(AiCallRule rule, String summary, int turns) async {
    state = state.copy(log: [AiCallLog(DateTime.now(), rule.name, rule.number, rule.lang, summary, turns), ...state.log]);
    await _save();
  }
}

final callAssistantProvider = NotifierProvider<CallAssistant, CallAssistantState>(CallAssistant.new);
