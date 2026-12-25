import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../app_providers.dart';
import '../../app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/language/language.dart';
import 'accessibility_controller.dart';
import 'overlay_controller.dart';
import 'privacy_controller.dart';
import '../../l10n/gen/app_localizations.dart';

/// One switch that stops everything Orbive does by itself, until you turn it off.
class _PrivacyCard extends ConsumerWidget {
  const _PrivacyCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(privacyProvider).value ?? false;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: on ? cs.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(on ? Icons.shield : Icons.shield_outlined),
            const SizedBox(width: 12),
            Expanded(child: Text('Privacy mode', style: Theme.of(context).textTheme.titleMedium)),
            Switch(value: on, onChanged: (v) => ref.read(privacyProvider.notifier).set(v)),
          ]),
          const SizedBox(height: 8),
          Text(
            on
                ? 'Privacy mode is ON. There is no cursor, no listening, no reading of notifications, no call assistant, no screen sharing and no website link, and nothing runs in the background. Orbive only works while you use the app, and it does not act on your phone. Switch it off to use Orbive normally. The cursor and always-listening stay off until you turn them on yourself.'
                : 'Switch this on to stop everything Orbive does by itself: the cursor, the microphone, notification reading, the AI call assistant, screen sharing, the website link and all background services. It is also in the cursor notification, so you can use it without opening the app.',
            style: TextStyle(color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          ),
        ]),
      ),
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overlay = ref.watch(overlayProvider);
    final cs = Theme.of(context).colorScheme;
    final st = overlay.value;
    final a11y = ref.watch(accessibilityProvider).value ?? false;
    final prefs = ref.watch(prefsProvider).value ?? const Prefs();
    return Scaffold(
      appBar: AppBar(title: Text(AppLocalizations.of(context)!.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _PrivacyCard(),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bubble_chart_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AppLocalizations.of(context)!.cursorModeTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Switch(
                        value: st?.running ?? false,
                        onChanged: st == null
                            ? null
                            : (v) => ref
                                  .read(overlayProvider.notifier)
                                  .setEnabled(v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'A cursor appears on top of every app and Orbive listens non-stop. Say what you want and watch it happen: the words you say show beside the cursor. Say "pause" to hold, "clear" to cancel a mistake, "sleep" to stop listening. Pause, Sleep and Stop are also in the notification.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await ref.read(overlayProvider.notifier).hardReset();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Cursor reset. Every cursor and drawing was cleared and one clean cursor restarted.')),
                        );
                      }
                    },
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset cursor (if it is stuck or doubled)'),
                  ),
                  const SizedBox(height: 8),
                  const CapsuleSettings(),
                  const SizedBox(height: 12),
                  _line(
                    cs,
                    st?.granted ?? false,
                    'Display over other apps',
                    st?.granted == true
                        ? 'Allowed'
                        : 'Not allowed yet - turning the switch on opens the system screen where you allow it',
                  ),
                  if (st?.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        st!.error!,
                        style: TextStyle(color: cs.error),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'Android permissions are only ever granted by you in system settings. Also allow Orbive to run in the background without battery limits (Setup opens the right screen for your phone); many phones stop the cursor otherwise.',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.keyboard_alt_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Typing & tapping in apps',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Lets Orbive type into search boxes, tap buttons, scroll and press Back/Home - only when you ask. It never types into password fields and does not record your screen.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  _line(
                    cs,
                    a11y,
                    'Accessibility service',
                    a11y ? 'Enabled' : 'Off - tap below, then enable "Orbive"',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => ref
                        .read(accessibilityProvider.notifier)
                        .openSystemSettings(),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(
                      a11y
                          ? 'Open accessibility settings'
                          : 'Enable in Android settings',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'If Android says "Restricted setting" (apps installed outside the Play Store): Settings > Apps > Orbive > menu (three dots) > Allow restricted settings, then enable it again.',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppLocalizations.of(context)!.voiceTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<AppLang>(
                    // Rebuilt when the language is changed by voice.
                    key: ValueKey(ref.watch(languageProvider)),
                    initialValue: ref.watch(languageProvider),
                    isExpanded: true,
                    decoration: InputDecoration(labelText: AppLocalizations.of(context)!.languageTitle),
                    items: [
                      for (final l in AppLang.values)
                        DropdownMenuItem(
                          value: l,
                          child: Text(l == AppLang.auto ? AppLocalizations.of(context)!.langAuto : l.label),
                        ),
                    ],
                    onChanged: (l) async {
                      if (l == null) return;
                      final messenger = ScaffoldMessenger.of(context);
                      final missing = AppLocalizations.of(context)!.voiceMissing;
                      await ref.read(languageProvider.notifier).set(l);
                      final tag = l.ttsTag;
                      if (tag != null && !await ref.read(speakerProvider).canSpeak(tag)) {
                        messenger.showSnackBar(SnackBar(content: Text(missing)));
                      }
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppLocalizations.of(context)!.languageHelp,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(AppLocalizations.of(context)!.speakAnswers),
                    subtitle: Text(AppLocalizations.of(context)!.speakAnswersHelp),
                    value: prefs.speakReplies,
                    onChanged: (v) => ref
                        .read(prefsProvider.notifier)
                        .save(prefs.copy(speakReplies: v)),
                  ),
                  Text(AppLocalizations.of(context)!.speechSpeed, style: TextStyle(color: cs.onSurfaceVariant)),
                  Slider(
                    value: prefs.speechRate,
                    min: 0.2,
                    max: 1.0,
                    onChanged: (v) => ref
                        .read(prefsProvider.notifier)
                        .save(prefs.copy(speechRate: v)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                for (final e in const [
                  (
                    Icons.rocket_launch_outlined,
                    'Setup',
                    'Allow microphone, phone, overlay, accessibility in one place',
                    '/setup',
                  ),
                  (
                    Icons.shield_outlined,
                    'Permission center',
                    'What Orbive may do, and the activity log',
                    '/permissions',
                  ),
                  (Icons.account_circle_outlined, 'Account & website', 'Sign in, and control this phone from the website', '/account'),
                  (Icons.history, 'History', 'Saved conversations', '/history'),
                  (
                    Icons.psychology_outlined,
                    'Memory',
                    'Notes the AI may use',
                    '/memory',
                  ),
                  (
                    Icons.notifications_none,
                    'Notifications',
                    'Read and summarise',
                    '/notifications',
                  ),
                  (Icons.help_outline, 'How to use Orbive', 'Tour: cursor, voice commands, apps', '/tour'),
                  (Icons.phone_android, 'Phone check', 'What works on this phone and what to switch on', '/phone-check'),
                  (Icons.support_agent_outlined, 'AI call assistant', 'Answer listed numbers and talk', '/call-assistant'),
                ])
                  ListTile(
                    leading: Icon(e.$1),
                    title: Text(e.$2),
                    subtitle: Text(e.$3),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(e.$4),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(ColorScheme cs, bool ok, String title, String sub) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        ok ? Icons.check_circle_outline : Icons.radio_button_unchecked,
        size: 18,
        color: ok ? cs.onSurface : cs.onSurfaceVariant,
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$title\n',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              TextSpan(
                text: sub,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

/// Capsule size, opacity and the Quick Settings tile.
class CapsuleSettings extends ConsumerStatefulWidget {
  const CapsuleSettings({super.key});
  @override
  ConsumerState<CapsuleSettings> createState() => _CapsuleSettingsState();
}

class _CapsuleSettingsState extends ConsumerState<CapsuleSettings> {
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add_to_home_screen),
            label: const Text('Add Live Agent to Quick Settings'),
            onPressed: () => ref
                .read(nativeGatewayProvider)
                .execute('system', 'tile_request'),
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'The tile starts or ends a Live session from anywhere. If your phone does not offer it, edit Quick Settings and drag "Live Agent" in.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }
}
