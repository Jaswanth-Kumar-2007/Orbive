import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/cloud/remote_link.dart';

/// Sign in (email + password, or Google) and switch on control from the website.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});
  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  StreamSubscription<User?>? _auth;
  final _email = TextEditingController();
  final _pass = TextEditingController();
  String _err = '';
  String _info = '';
  bool _busy = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    ensureFirebase().then((ok) {
      if (!mounted) return;
      setState(() => _ready = ok);
      if (ok) _auth = FirebaseAuth.instance.authStateChanges().listen((_) => mounted ? setState(() {}) : null);
    });
  }

  @override
  void dispose() {
    _auth?.cancel();
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() { _busy = true; _err = ''; _info = ''; });
    try {
      await f();
      await ref.read(remoteLinkProvider).start();
    } on FirebaseAuthException catch (e) {
      setState(() => _err = switch (e.code) {
            'invalid-credential' || 'wrong-password' || 'user-not-found' || 'invalid-email' => 'Wrong email or password.',
            'email-already-in-use' => 'That email already has an account. Sign in instead.',
            'weak-password' => 'Use a password of at least 8 characters.',
            'network-request-failed' => 'No internet connection.',
            'too-many-requests' => 'Too many tries. Wait a moment.',
            'operation-not-allowed' => 'This sign-in method is not enabled in Firebase.',
            'canceled' || 'web-context-canceled' || 'popup-closed-by-user' => 'Sign-in was cancelled.',
            _ => 'Sign-in failed (${e.code}).',
          });
    } catch (e) {
      if (mounted) setState(() => _err = 'Sign-in failed.');
    } finally {
      if (mounted) setState(() { _busy = false; _pass.clear(); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _ready ? FirebaseAuth.instance.currentUser : null;
    final link = ref.watch(remoteLinkProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Account & website')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!_ready)
            const Text('Firebase is not set up in this build.')
          else if (user == null) ...[
            const Text('Sign in with the same account you use on the website.'),
            const SizedBox(height: 8),
            Text(
              'Testing phase: by signing in you allow the Orbive team to chat with and send commands to this phone from the admin website to find and fix bugs. '
              'Sending messages and posting still need your confirmation on the phone. You can switch this off any time here after signing in.\n\n'
              'Your Orbive settings, permission states, phone model and AI provider names are saved to your account, and the administrator can see them. '
              'API keys, memories, call numbers and call topics are not uploaded.',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() => FirebaseAuth.instance.signInWithEmailAndPassword(email: _email.text.trim(), password: _pass.text).then((_) {})),
              child: Text(_busy ? 'Signing in…' : 'Sign in'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          if (_pass.text.length < 8) return setState(() => _err = 'Use a password of at least 8 characters.');
                          _run(() => FirebaseAuth.instance.createUserWithEmailAndPassword(email: _email.text.trim(), password: _pass.text).then((_) {}));
                        },
                  child: const Text('Create account'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          if (!_email.text.contains('@')) return setState(() => _err = 'Type your email first.');
                          _run(() async {
                            await FirebaseAuth.instance.sendPasswordResetEmail(email: _email.text.trim());
                            if (mounted) setState(() => _info = 'If that email has an account, a reset link is on its way.');
                          });
                        },
                  child: const Text('Forgot password'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.login),
              onPressed: _busy ? null : () => _run(() => FirebaseAuth.instance.signInWithProvider(GoogleAuthProvider()).then((_) {})),
              label: const Text('Continue with Google'),
            ),
          ] else ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(user.email ?? 'Signed in'),
              subtitle: const Text('Signed in'),
              trailing: TextButton(
                onPressed: () async {
                  await ref.read(remoteLinkProvider).signOut();
                  if (mounted) setState(() {});
                },
                child: const Text('Sign out'),
              ),
            ),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Control from website'),
              subtitle: const Text(
                'Lets the website chat with this phone and give it commands while Orbive is running. '
                'You can do this from your own website login, and so can the Orbive administrator while this switch is on. '
                'Your messages and the replies are stored in your own Firebase account. Sending messages and posting '
                'still ask for confirmation here on the phone. On by default while Orbive is in testing.',
              ),
              value: link.enabled,
              onChanged: (v) async {
                await link.setEnabled(v);
                if (mounted) setState(() {});
              },
            ),
            StreamBuilder<String>(
              stream: link.status.stream,
              initialData: link.lastStatus,
              builder: (_, s) => Text(s.data ?? '', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          ],
          if (_info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_info)),
          if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_err, style: const TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
  }
}
