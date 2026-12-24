import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../app_state.dart';
import '../../core/language/language.dart';
import '../../features/call_assistant/call_assistant.dart';
import '../../features/command_terminal/voice_controller.dart';
import '../../features/settings/overlay_controller.dart';

/// Keeps this phone's Orbive settings in the signed-in user's account
/// (users/<uid>/settings/<device>), so they survive a reinstall and support can see why something does not work.
///
/// Uploaded: preferences, language, on/off states, permission states, app version, phone model, and the names
/// and models of the AI providers. Never uploaded: API keys, memories, messages, contacts, call numbers or topics.
class SettingsSync {
  SettingsSync(this.ref);
  final Ref ref;

  static const _doneKey = 'settings_sync_uid';
  final _watch = <ProviderSubscription<Object?>>[];
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  Timer? _debounce, _slow;
  DocumentReference<Map<String, dynamic>>? _doc;
  String _last = '';

  /// Set by the owner of the switch "Control from website"; requests are ignored while it is off.
  bool Function() mayChange = () => false;

  static const _permissions = {
    'microphone': 'android.permission.RECORD_AUDIO',
    'answerCalls': 'android.permission.ANSWER_PHONE_CALLS',
    'callLog': 'android.permission.READ_CALL_LOG',
  };

  Future<void> start(String uid, String device) async {
    stop();
    final col = FirebaseFirestore.instance.collection('users').doc(uid).collection('settings');
    final doc = _doc = col.doc(device);
    await _restore(uid, col);
    if (_doc != doc) return;
    void changed(Object? a, Object? b) => _soon();
    _watch.addAll([
      ref.listen(prefsProvider, changed),
      ref.listen(languageProvider, changed),
      ref.listen(providerBookProvider, changed),
      ref.listen(overlayProvider, changed),
      ref.listen(voiceProvider.select((v) => v.standby), changed),
      ref.listen(callAssistantProvider.select((c) => c.enabled), changed),
    ]);
    // Permissions are changed in Android's own settings, which tells nobody.
    _slow = Timer.periodic(const Duration(minutes: 5), (_) => _push());
    await _push();
    if (_doc != doc) return;
    _sub = doc.snapshots().listen((s) {
      final w = s.data()?['wanted'];
      if (w is Map && !s.metadata.hasPendingWrites) _apply(w.cast<String, dynamic>());
    }, onError: (_) {});
  }

  void stop() {
    for (final w in _watch) {
      w.close();
    }
    _watch.clear();
    _sub?.cancel();
    _sub = null;
    _debounce?.cancel();
    _slow?.cancel();
    _doc = null;
    _last = '';
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), _push);
  }

  Map<String, dynamic> _prefs(Prefs p) => {
    'language': ref.read(languageProvider).code,
    'speakReplies': p.speakReplies,
    'speechRate': p.speechRate,
    'useMemory': p.useMemory,
    'memoryDays': p.memoryDays,
    'confirmEveryTap': p.confirmEveryTap,
    'memoryOff': p.memoryOff.toList()..sort(),
  };

  Future<void> _push({bool clearWanted = false}) async {
    final doc = _doc;
    if (doc == null) return;
    try {
      final gw = ref.read(nativeGatewayProvider);
      final p = await ref.read(prefsProvider.future);
      final book = await ref.read(providerBookProvider.future);
      final info = (await gw.execute('phone-control', 'device_info', {})).data;
      final perm = (await gw.execute('system', 'permission_status', {'permissions': _permissions.values.join(',')})).data;
      final overlay = (await gw.execute('system', 'overlay_status', {})).data;
      final a11y = (await gw.execute('system', 'accessibility_status', {})).data;
      final notif = (await gw.execute('system', 'notification_status', {})).data;
      final reg = await ref.read(skillRegistryProvider.future);
      final maps = ref.read(appMapStoreProvider);
      await maps.ensureLoaded();
      final data = <String, dynamic>{
        'prefs': _prefs(p),
        'status': {
          'model': info['model'] ?? '',
          'android': info['android'] ?? '',
          'appVersion': info['app_version'] ?? '',
          'cursor': overlay['running'] == 'true',
          'alwaysListening': ref.read(voiceProvider).standby,
          // Counts only, for the admin overview: apps whose buttons Orbive has learned, and skills on the phone.
          'appsChecked': (maps.learnedJson['apps'] as Map?)?.length ?? 0,
          'skills': {
            'total': reg.all.length,
            'downloaded': reg.all.where((s) => !s.builtIn).length,
            'on': reg.all.where((s) => s.enabled).length,
          },
          'callAssistant': ref.read(callAssistantProvider).enabled,
          'providers': [for (final c in book.configs.where(book.isUsable)) '${c.displayName} (${c.model})'].take(8).toList(),
          'permissions': {
            for (final e in _permissions.entries) e.key: perm[e.value] == 'true',
            'overlay': overlay['granted'] == 'true',
            'accessibility': a11y['enabled'] == 'true',
            'notifications': notif['granted'] == 'true',
          },
        },
      };
      final now = jsonEncode(data);
      if (!clearWanted && now == _last) return;
      if (_doc != doc) return;
      await doc.set({
        ...data,
        'updatedAt': FieldValue.serverTimestamp(),
        if (clearWanted) 'wanted': FieldValue.delete(),
      }, SetOptions(mergeFields: ['prefs', 'status', 'updatedAt', if (clearWanted) 'wanted']));
      _last = now;
    } catch (_) {
      // offline or refused: tried again on the next change
    }
  }

  /// A change asked for on the website. Only harmless settings, checked here as well as in the database rules:
  /// "ask before every tap" can be switched on from there but never off.
  Future<void> _apply(Map<String, dynamic> w) async {
    if (!mayChange()) return;
    final lang = AppLang.values.where((l) => l.code == w['language']).firstOrNull;
    if (lang != null && lang != ref.read(languageProvider)) await ref.read(languageProvider.notifier).set(lang);
    final p = await ref.read(prefsProvider.future);
    final rate = w['speechRate'];
    await ref.read(prefsProvider.notifier).save(p.copy(
      speakReplies: w['speakReplies'] is bool ? w['speakReplies'] as bool : null,
      speechRate: rate is num ? rate.toDouble().clamp(0.2, 1.0) : null,
      confirmEveryTap: w['confirmEveryTap'] == true ? true : null,
    ));
    await _push(clearWanted: true);
  }

  /// First sign-in on a fresh install: bring back the newest saved settings. Settings already changed on this
  /// phone are never overwritten.
  Future<void> _restore(String uid, CollectionReference<Map<String, dynamic>> col) async {
    final store = ref.read(secureStoreProvider);
    try {
      if (await store.read(_doneKey) == uid) return;
      final p = await ref.read(prefsProvider.future);
      final untouched = jsonEncode(_prefs(p)) == jsonEncode({..._prefs(const Prefs()), 'language': AppLang.en.code});
      if (untouched) {
        final snap = await col.orderBy('updatedAt', descending: true).limit(1).get(const GetOptions(source: Source.server));
        final s = snap.docs.firstOrNull?.data()['prefs'];
        if (s is Map) {
          await ref.read(prefsProvider.notifier).save(p.copy(
            speakReplies: s['speakReplies'] == true,
            speechRate: ((s['speechRate'] as num?) ?? 0.5).toDouble().clamp(0.2, 1.0),
            useMemory: s['useMemory'] != false,
            memoryDays: ((s['memoryDays'] as num?) ?? 0).toInt().clamp(0, 3650),
            confirmEveryTap: s['confirmEveryTap'] == true,
            memoryOff: {for (final e in (s['memoryOff'] as List? ?? const [])) '$e'},
          ));
          final lang = AppLang.values.where((l) => l.code == s['language']).firstOrNull;
          if (lang != null) await ref.read(languageProvider.notifier).set(lang);
        }
      }
      await store.write(_doneKey, uid);
    } catch (_) {
      // offline: tried again at the next start
    }
  }
}
