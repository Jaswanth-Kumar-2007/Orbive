import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/privacy_flag.dart';
import '../../core/security/secure_store.dart';
import 'settings_sync.dart';

const remoteEnabledKey = 'remote_control_enabled';

/// Starts Firebase once; false when this build has no Firebase configuration.
Future<bool> ensureFirebase() async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    return true;
  } catch (_) {
    return false;
  }
}

/// Live chat from the website. While the user is signed in AND has switched "Control from website" on,
/// messages the website writes to users/<uid>/remote/<device>/chat with status "pending" are run exactly like
/// typed commands (so on-phone confirmations still apply, and a remote "continue" never counts as one), and the
/// reply is written back. Nothing happens when signed out or switched off.
class RemoteLink {
  RemoteLink(this.ref) : settings = SettingsSync(ref);
  final Ref ref;
  final SettingsSync settings;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _account;
  bool _blocked = false;

  StreamSubscription<User?>? _auth;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chat;
  Timer? _beat;
  bool _enabled = false;
  bool _working = false;
  int _gen = 0; // only the newest refresh may own a listener
  final _queue = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  final _taken = <String>{}; // message ids already accepted: a command never runs twice

  /// A command that waited longer than this (phone was off) is dropped, not run hours later.
  static const _maxAge = Duration(minutes: 10);
  final status = StreamController<String>.broadcast();
  String lastStatus = 'Off';

  Future<void> start() async {
    if (_auth != null) return;
    if (!await ensureFirebase()) return _say('Firebase is not configured in this build.');
    // During testing it is on after sign-in (disclosed on the sign-in screen) and can be switched off any time.
    _enabled = await ref.read(secureStoreProvider).read(remoteEnabledKey) != '0';
    // Fires at once with the current user, and again on every sign-in or sign-out.
    settings.mayChange = () => _enabled && !_blocked;
    _auth = FirebaseAuth.instance.authStateChanges().listen((u) {
      _watchAccount(u);
      _refresh();
    });
  }

  bool get enabled => _enabled;

  /// The account document: name and last use for the admin's user list, and whether an admin blocked the account.
  void _watchAccount(User? u) {
    _account?.cancel();
    _account = null;
    _blocked = false;
    if (u == null) return;
    final doc = FirebaseFirestore.instance.collection('users').doc(u.uid);
    final mine = {'email': u.email ?? '', 'name': u.displayName ?? '', 'lastSeen': FieldValue.serverTimestamp()};
    () async {
      try {
        await doc.update(mine);
      } on FirebaseException catch (e) {
        if (e.code == 'not-found') {
          try {
            await doc.set({...mine, 'createdAt': FieldValue.serverTimestamp()});
          } catch (_) {}
        }
      }
    }();
    _account = doc.snapshots().listen((s) {
      final b = s.data()?['blocked'] == true;
      if (b == _blocked) return;
      _blocked = b;
      _refresh();
    }, onError: (_) {});
  }

  Future<void> setEnabled(bool v) async {
    _enabled = v;
    await ref.read(secureStoreProvider).write(remoteEnabledKey, v ? '1' : '0');
    await _refresh();
  }

  void _say(String s) {
    lastStatus = s;
    status.add(s);
  }

  /// Tells the website this phone is gone, then signs out.
  Future<void> signOut() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u != null) await _presence(u, enabled: false).timeout(const Duration(seconds: 4), onTimeout: () {});
    await FirebaseAuth.instance.signOut();
  }

  /// Privacy mode was switched on or off: drop the website link, or bring it back.
  Future<void> privacyChanged() => _refresh();

  Future<void> _refresh() async {
    final gen = ++_gen;
    _taken.removeAll(_queue.map((d) => d.id));
    _queue.clear();
    await _chat?.cancel();
    _chat = null;
    await _answers?.cancel();
    _answers = null;
    _asking?.call();
    _asking = null;
    _beat?.cancel();
    final u = FirebaseAuth.instance.currentUser;
    if (PrivacyFlag.on) {
      // Privacy mode: no listener, no heartbeat and no settings upload. The website shows this phone as offline.
      settings.stop();
      if (u != null) unawaited(_presence(u, enabled: false));
      return _say('Privacy mode is on. The website link is off.');
    }
    if (u == null || _blocked) {
      settings.stop();
      return _say(u == null ? 'Signed out' : 'An administrator blocked this account. Orbive still works on this phone without the website.');
    }
    final device = await ref.read(appMapSyncProvider).deviceId();
    if (gen != _gen) return;
    unawaited(settings.start(u.uid, device));
    if (!_enabled) {
      await _presence(u, enabled: false);
      return _say('Signed in. Control from website is off.');
    }
    final id = device;
    await _presence(u, enabled: true);
    if (gen != _gen) return;
    _beat = Timer.periodic(const Duration(seconds: 60), (_) => _presence(u, enabled: true));
    _chat = _col(u.uid, id).where('status', isEqualTo: 'pending').snapshots().listen(
      (snap) {
        for (final d in snap.docs) {
          if (d.data()['role'] == 'user' && _taken.add(d.id)) _queue.add(d);
        }
        _pump(u.uid, id);
      },
      onError: (e) => _say('Website link error: ${e is FirebaseException ? e.code : e}'),
    );
    // An approve / deny from the website. Only the phone's own signed-in owner can write status "answer" (the rules
    // let an admin write "pending" only), so an admin can never approve something on someone else's phone.
    _answers = _col(u.uid, id).where('status', isEqualTo: 'answer').snapshots().listen((snap) async {
      for (final d in snap.docs) {
        if (d.data()['role'] != 'user' || !_taken.add(d.id)) continue;
        final t = '${d.data()['text'] ?? ''}'.toLowerCase().trim();
        final at = d.data()['at'];
        final fresh = at is! Timestamp || DateTime.now().difference(at.toDate()) < const Duration(minutes: 3);
        if (fresh && VoiceConfirm.pending) VoiceConfirm.answer(t == 'yes' || t == 'approve');
        try {
          await d.reference.update({'status': 'done'});
        } catch (_) {}
      }
    });
    // Tell the website when the phone is waiting for a yes/no, so it can show Approve / Deny.
    _asking?.call();
    void ask() async {
      final q = VoiceConfirm.asking.value;
      try {
        if (_askDoc != null) {
          await _askDoc!.update({'status': 'done'});
          _askDoc = null;
        }
        if (q != null) _askDoc = await _col(u.uid, id).add({'role': 'assistant', 'text': q, 'at': FieldValue.serverTimestamp(), 'status': 'approval'});
      } catch (_) {}
    }

    VoiceConfirm.asking.addListener(ask);
    _asking = () => VoiceConfirm.asking.removeListener(ask);
    _say('Listening for the website');
  }

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _answers;
  DocumentReference<Map<String, dynamic>>? _askDoc;
  void Function()? _asking;

  CollectionReference<Map<String, dynamic>> _col(String uid, String id) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('remote').doc(id).collection('chat');

  Future<void> _presence(User u, {required bool enabled}) async {
    try {
      final id = await ref.read(appMapSyncProvider).deviceId();
      final info = await ref.read(nativeGatewayProvider).execute('phone-control', 'device_info', {});
      final model = '${info.data['model'] ?? 'Phone'}';
      await FirebaseFirestore.instance.collection('users').doc(u.uid).collection('remote').doc(id).set({
        'name': model.length > 60 ? model.substring(0, 60) : model,
        'model': model.length > 60 ? model.substring(0, 60) : model,
        'enabled': enabled,
        'email': u.email ?? '',
        'lastSeen': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 6)); // offline, Firestore waits for the network forever
    } catch (e) {
      _say('Could not reach the website link: ${e is FirebaseException ? e.code : e}');
    }
  }

  Future<void> _pump(String uid, String id) async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty && _enabled && !_blocked) {
        _queue.sort((a, b) {
          final x = a.data()['at'], y = b.data()['at'];
          return x is Timestamp && y is Timestamp ? x.compareTo(y) : 0;
        });
        final d = _queue.removeAt(0);
        final text = '${d.data()['text'] ?? ''}'.trim();
        final at = d.data()['at'];
        final stale = at is Timestamp && DateTime.now().difference(at.toDate()) > _maxAge;
        // Claim it on the server first, so it cannot run again after a restart or on a second listener.
        final bool mine;
        try {
          mine = await FirebaseFirestore.instance.runTransaction((t) async {
            final now = await t.get(d.reference);
            if (now.data()?['status'] != 'pending') return false;
            t.update(d.reference, {'status': stale ? 'expired' : 'running'});
            return true;
          });
        } catch (_) {
          _taken.remove(d.id); // offline: try again when the listener reports it
          continue;
        }
        if (!mine || stale || text.isEmpty) continue;
        var ok = true;
        var reply = 'Done.';
        try {
          final r = await ref.read(terminalProvider.notifier).runCommand(text, wait: const Duration(seconds: 120), remote: true);
          ok = r.status == 'done';
          reply = r.text;
        } catch (e) {
          ok = false;
          reply = 'Failed: $e';
        }
        reply = redactSecrets(reply);
        if (reply.length > 5500) reply = '${reply.substring(0, 5500)}…';
        try {
          await _col(uid, id).add({'role': 'assistant', 'text': reply, 'at': FieldValue.serverTimestamp(), 'status': ok ? 'done' : 'failed'});
          await d.reference.update({'status': ok ? 'done' : 'failed'});
        } catch (_) {}
      }
    } finally {
      _working = false;
    }
  }

  void dispose() {
    settings.stop();
    _account?.cancel();
    _auth?.cancel();
    _chat?.cancel();
    _beat?.cancel();
  }
}

final remoteLinkProvider = Provider<RemoteLink>((ref) {
  final r = RemoteLink(ref);
  ref.onDispose(r.dispose);
  return r;
});
