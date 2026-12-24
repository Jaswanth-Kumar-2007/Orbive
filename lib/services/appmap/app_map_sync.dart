import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../core/security/secure_store.dart';
import '../android_bridge/native_gateway.dart';
import '../reflex/device_profile.dart';
import 'app_map.dart';

class AppMapSyncException implements Exception {
  AppMapSyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Uploads the learned button positions of THIS phone to the signed-in user's own Firestore
/// document (users/{uid}/devices/{deviceId}) and can fetch them back on a new phone.
/// What leaves the phone: phone model, Android version, screen size, and per-app anchor
/// names with their labels and positions. No screen text, chats, mail or keys.
class AppMapSync {
  AppMapSync(this.store, this.secure, this.n);
  final AppMapStore store;
  final SecureStore secure;
  final NativeGateway n;

  static const _idKey = 'appmap_device_id';

  Future<String> deviceId() async {
    var id = await secure.read(_idKey);
    if (id == null || id.length < 8) {
      final r = Random.secure();
      id = List.generate(
        16,
        (_) => r.nextInt(16).toRadixString(16),
      ).join();
      await secure.write(_idKey, id);
    }
    return id;
  }

  Future<User> _user() async {
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    } catch (_) {
      throw AppMapSyncException('Firebase is not configured in this build.');
    }
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) {
      throw AppMapSyncException(
        'Cloud save needs an account, and sign-in is not set up in this build yet.',
      );
    }
    return u;
  }

  DocumentReference<Map<String, dynamic>> _doc(String uid, String id) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('devices')
          .doc(id);

  Future<String> push() async {
    final u = await _user();
    await store.ensureLoaded();
    final info = await n.execute('phone-control', 'device_info', {});
    final id = await deviceId();
    final apps = (store.learnedJson['apps'] as Map?)?.length ?? 0;
    final profile = (await DeviceProfile.load(n)).toJson();
    try {
      await _doc(u.uid, id).set({
        'model': '${info.data['model'] ?? 'unknown'}'.substring(
          0,
          min(60, '${info.data['model'] ?? 'unknown'}'.length),
        ),
        'android': '${info.data['android'] ?? info.data['sdk'] ?? ''}',
        'screen': store.screenSize,
        'maps': store.exportBlob({'device_profile': profile}),
        'appCount': apps,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      throw AppMapSyncException(
        e.code == 'permission-denied'
            ? 'The cloud refused it (Firestore rules are not deployed for devices yet).'
            : 'Upload failed: ${e.code}',
      );
    }
    return 'Saved $apps apps for device ${id.substring(0, 6)}.';
  }

  /// Pull maps saved by this account (newest device first) and merge what is newer.
  Future<String> pull() async {
    final u = await _user();
    await store.ensureLoaded();
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(u.uid)
          .collection('devices')
          .orderBy('updatedAt', descending: true)
          .limit(5)
          .get();
      var merged = 0;
      for (final d in snap.docs) {
        final blob = d.data()['maps'];
        if (blob is! String) continue;
        // Positions are fractions, so they carry over only between the same screen size.
        if (store.screenSize.isNotEmpty &&
            d.data()['screen'] != store.screenSize) {
          continue;
        }
        final j = AppMapStore.importBlob(blob);
        if (j == null) continue;
        store.mergeLearned(j);
        merged++;
      }
      await store.save();
      return merged == 0
          ? 'Nothing to restore for this screen size.'
          : 'Restored from $merged saved device(s).';
    } on FirebaseException catch (e) {
      throw AppMapSyncException('Download failed: ${e.code}');
    }
  }
}
