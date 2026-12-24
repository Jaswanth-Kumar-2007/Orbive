import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';

import 'core/memory/memory_store.dart';
import 'core/security/secure_store.dart';
import 'core/security/tool_guard.dart';
import 'core/storage/conversation_store.dart';
import 'core/tasks/task_models.dart';

/// Small user preferences (not secrets) kept in the same store.
class Prefs {
  const Prefs({
    this.speakReplies = false,
    this.speechRate = 0.5,
    this.useMemory = true,
    this.routes = const {},
    this.memoryDays = 0,
    this.confirmEveryTap = false,
    this.memoryOff = const {},
  });

  /// Memories older than this many days are removed when read (0 = keep).
  final int memoryDays;

  /// Ask before every tap, swipe and keystroke (default: only for risky ones).
  final bool confirmEveryTap;

  /// MemoryCategory names the AI must not see.
  final Set<String> memoryOff;

  /// TaskKind.name -> provider id. Missing = automatic (priority order).
  final Map<String, String> routes;
  final bool speakReplies;
  final double speechRate; // 0.2 .. 1.0
  final bool useMemory;

  Prefs copy({
    bool? speakReplies,
    double? speechRate,
    bool? useMemory,
    Map<String, String>? routes,
    int? memoryDays,
    bool? confirmEveryTap,
    Set<String>? memoryOff,
  }) => Prefs(
    memoryDays: memoryDays ?? this.memoryDays,
    confirmEveryTap: confirmEveryTap ?? this.confirmEveryTap,
    memoryOff: memoryOff ?? this.memoryOff,
    routes: routes ?? this.routes,
    speakReplies: speakReplies ?? this.speakReplies,
    speechRate: speechRate ?? this.speechRate,
    useMemory: useMemory ?? this.useMemory,
  );
}

class PrefsNotifier extends AsyncNotifier<Prefs> {
  static const _k = 'prefs.v1';
  SecureStore get _s => ref.read(storeForState);

  @override
  Future<Prefs> build() async {
    final raw = await _s.read(_k);
    if (raw == null) return const Prefs();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Prefs(
        speakReplies: j['speak'] == true,
        speechRate: ((j['rate'] as num?) ?? 0.5).toDouble().clamp(0.2, 1.0),
        useMemory: j['memory'] != false,
        confirmEveryTap: j['confirmTaps'] == true,
        memoryDays: ((j['memDays'] as num?) ?? 0).toInt().clamp(0, 3650),
        memoryOff: {for (final e in (j['memOff'] as List? ?? const [])) '$e'},
        routes: {
          for (final e in (j['routes'] as Map? ?? const {}).entries)
            '${e.key}': '${e.value}',
        },
      );
    } catch (_) {
      return const Prefs();
    }
  }

  Future<void> save(Prefs p) async {
    state = AsyncData(p);
    await _s.write(
      _k,
      jsonEncode({
        'speak': p.speakReplies,
        'rate': p.speechRate,
        'memory': p.useMemory,
        'routes': p.routes,
        'memDays': p.memoryDays,
        'confirmTaps': p.confirmEveryTap,
        'memOff': p.memoryOff.toList(),
      }),
    );
  }
}

/// Indirection so tests can override the store used by app state.
final storeForState = Provider<SecureStore>((_) => KeystoreSecureStore());
final prefsProvider = AsyncNotifierProvider<PrefsNotifier, Prefs>(
  PrefsNotifier.new,
);

final memoryStoreProvider = Provider<MemoryStore>(
  (ref) => MemoryStore(ref.read(storeForState)),
);

class MemoryNotifier extends AsyncNotifier<List<MemoryEntry>> {
  @override
  Future<List<MemoryEntry>> build() async {
    final days = ref.watch(
      prefsProvider.select((p) => p.value?.memoryDays ?? 0),
    );
    return ref.read(memoryStoreProvider).entries(retentionDays: days);
  }

  Future<String?> add(
    String note, {
    MemoryCategory category = MemoryCategory.preference,
  }) async {
    final err = await ref
        .read(memoryStoreProvider)
        .add(note, category: category);
    ref.invalidateSelf();
    return err;
  }

  Future<String?> edit(
    String old,
    String text, {
    MemoryCategory? category,
  }) async {
    final err = await ref
        .read(memoryStoreProvider)
        .update(old, text, category: category);
    ref.invalidateSelf();
    return err;
  }

  Future<void> clearCategory(MemoryCategory c) async {
    await ref.read(memoryStoreProvider).clearCategory(c);
    ref.invalidateSelf();
  }

  Future<void> remove(String note) async {
    await ref.read(memoryStoreProvider).remove(note);
    ref.invalidateSelf();
  }

  Future<void> clear() async {
    await ref.read(memoryStoreProvider).clear();
    ref.invalidateSelf();
  }
}

final memoryProvider = AsyncNotifierProvider<MemoryNotifier, List<MemoryEntry>>(
  MemoryNotifier.new,
);

/// Spoken replies. Speech never leaves the device unless the engine you've
/// chosen in Android's text-to-speech settings does so.
class Speaker {
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  bool speaking = false;

  String? _lang;

  /// Google's text-to-speech voices are named like en-in-x-ena-network; these suffixes are the
  /// female ones. A voice whose name says "female" always wins.
  static const _femaleHints = {
    'en': ['ena', 'enc', 'eng', 'iob', 'tpf'],
    'hi': ['hia', 'hid', 'hif'],
    'te': ['tef', 'tea', 'ted'],
  };

  Future<void> _pickFemaleVoice(String tag) async {
    try {
      final all = (await _tts.getVoices as List?) ?? const [];
      final lc = tag.toLowerCase().replaceAll('_', '-');
      final base = lc.split('-').first;
      final mine = [
        for (final v in all)
          if (v is Map && '${v['locale']}'.toLowerCase().replaceAll('_', '-').startsWith(lc)) v.cast<String, String>(),
      ];
      if (mine.isEmpty) return;
      Map<String, String>? pick;
      for (final v in mine) {
        if (v['name']!.toLowerCase().contains('female')) pick = v;
      }
      if (pick == null) {
        for (final h in _femaleHints[base] ?? const <String>[]) {
          for (final v in mine) {
            if (v['name']!.toLowerCase().contains('-$h-')) {
              pick ??= v;
            }
          }
          if (pick != null) break;
        }
      }
      if (pick != null) await _tts.setVoice({'name': pick['name']!, 'locale': pick['locale']!});
    } catch (_) {
      // keep the engine's default voice
    }
  }

  /// Whether this phone's speech engine can speak [tag] (te-IN, hi-IN...).
  Future<bool> canSpeak(String tag) async {
    try {
      return await _tts.isLanguageAvailable(tag) == true;
    } catch (_) {
      return false;
    }
  }

  /// Completes when the speech has finished (or was stopped).
  Future<void> speak(String text, double rate, {String? lang}) async {
    final clean = text.replaceAll(RegExp(r'[*_`#>]'), '').trim();
    if (clean.isEmpty) return;
    try {
      if (!_ready) {
        await _tts.setVolume(1.0);
        await _tts.awaitSpeakCompletion(true);
        _ready = true;
      }
      if (lang != null && lang != _lang) {
        _lang = lang;
        await _tts.setLanguage(lang);
        await _pickFemaleVoice(lang);
      }
      await _tts.setPitch(1.12); // a little higher: a softer, friendlier voice
      await _tts.setSpeechRate(rate);
      await _tts.stop();
      speaking = true;
      await _tts.speak(clean.length > 800 ? clean.substring(0, 800) : clean);
    } catch (_) {
      // Missing TTS engine must never break the chat.
    } finally {
      speaking = false;
    }
  }

  Future<void> stop() async {
    speaking = false;
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

final speakerProvider = Provider<Speaker>((_) => Speaker());

final conversationRepoProvider = FutureProvider<ConversationRepository>((
  ref,
) async {
  final base = await getApplicationDocumentsDirectory();
  return FileConversationRepository(
    Directory('${base.path}${Platform.pathSeparator}conversations'),
  );
});

final conversationListProvider = FutureProvider.autoDispose<List<Conversation>>(
  (ref) async => (await ref.watch(conversationRepoProvider.future)).list(),
);

// ---- Security: audit log + capability switches ------------------------------

class FileAuditSink implements AuditSink {
  FileAuditSink(this._file);
  final Future<File> Function() _file;

  @override
  Future<List<Map<String, dynamic>>> load() async {
    final f = await _file();
    if (!await f.exists()) return [];
    return [
      for (final e in jsonDecode(await f.readAsString()) as List)
        Map<String, dynamic>.from(e as Map),
    ];
  }

  @override
  Future<void> save(List<Map<String, dynamic>> entries) async {
    final f = await _file();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(entries), flush: true);
  }
}

/// One guard for the whole app: AI, local commands and web commands all share
/// its rate limits, duplicate protection, capability switches and audit log.
final toolGuardProvider = Provider<ToolGuard>((ref) {
  final audit = AuditLog(
    sink: FileAuditSink(() async {
      final d = await getApplicationDocumentsDirectory();
      return File(
        '${d.path}${Platform.pathSeparator}audit${Platform.pathSeparator}audit.json',
      );
    }),
  );
  final policy = CapabilityPolicy();
  final store = ref.read(storeForState);
  audit.restore();
  store.read('policy.revoked').then((raw) {
    if (raw == null) return;
    for (final c in (jsonDecode(raw) as List)) {
      policy.set('$c', false);
    }
    ref.invalidate(capabilityProvider);
  });
  return ToolGuard(
    audit: audit,
    policy: policy,
    confirmEverything: () =>
        ref.read(prefsProvider).value?.confirmEveryTap == true,
  );
});

class CapabilityNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => ref.watch(toolGuardProvider).policy.revoked;

  Future<void> setAllowed(String capability, bool allow) async {
    final g = ref.read(toolGuardProvider);
    g.policy.set(capability, allow);
    state = g.policy.revoked;
    await ref
        .read(storeForState)
        .write('policy.revoked', jsonEncode(state.toList()));
  }
}

/// The set of capabilities the user has switched OFF.
final capabilityProvider = NotifierProvider<CapabilityNotifier, Set<String>>(
  CapabilityNotifier.new,
);

// ---- Tasks ---------------------------------------------------------------------

final taskRepoProvider = FutureProvider<TaskRepository>((ref) async {
  final d = await getApplicationDocumentsDirectory();
  return FileTaskRepository(
    File(
      '${d.path}${Platform.pathSeparator}tasks${Platform.pathSeparator}tasks.json',
    ),
  );
});
