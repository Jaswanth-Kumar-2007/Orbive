import 'features/settings/privacy_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/language/language.dart';
import 'l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app/theme.dart';
import 'app_providers.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'features/account/account_screen.dart';
import 'services/cloud/remote_link.dart';
import 'features/ai_providers/providers_screen.dart';
import 'features/command_terminal/terminal_screen.dart';
import 'features/command_terminal/voice_controller.dart';
import 'features/ai_providers/routing_screen.dart';
import 'features/history/history_screen.dart';
import 'features/live_agent/live_agent_screen.dart';
import 'features/memory/memory_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/permissions/permission_center.dart';
import 'features/settings/accessibility_controller.dart';
import 'features/tasks/task_manager.dart';
import 'features/automations/automations.dart';
import 'features/settings/overlay_controller.dart';
import 'features/permissions/setup_screen.dart';
import 'features/settings/overlay_link.dart';
import 'features/call_assistant/call_assistant.dart';
import 'features/call_assistant/call_assistant_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/phone_check/phone_check_screen.dart';
import 'features/tour/tour_screen.dart';
import 'features/skills_manager/skill_detail_screen.dart';
import 'features/skills_manager/skills_screen.dart';

final _router = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/terminal',
  routes: [
    for (final r in <(String, Widget Function())>[
      ('/history', () => const HistoryScreen()),
      ('/memory', () => const MemoryScreen()),
      ('/notifications', () => const NotificationsScreen()),
      ('/call-assistant', () => const CallAssistantScreen()),
      ('/tour', () => const TourScreen()),
      ('/phone-check', () => const PhoneCheckScreen()),
      ('/permissions', () => const PermissionCenterScreen()),
      ('/routing', () => const RoutingScreen()),
      ('/live', () => const LiveAgentScreen()),
      ('/setup', () => const SetupScreen()),
      ('/account', () => const AccountScreen()),
    ])
      GoRoute(
        path: r.$1,
        parentNavigatorKey: rootNavigatorKey,
        builder: (_, _) => r.$2(),
      ),
    GoRoute(
      path: '/skill/:name',
      parentNavigatorKey: rootNavigatorKey,
      builder: (_, st) => SkillDetailScreen(name: st.pathParameters['name']!),
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => Scaffold(
        body: shell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) =>
              shell.goBranch(i, initialLocation: i == shell.currentIndex),
          destinations: [
            NavigationDestination(icon: const Icon(Icons.blur_on), label: AppLocalizations.of(context)!.navTerminal),
            NavigationDestination(
              icon: const Icon(Icons.hub_outlined),
              label: AppLocalizations.of(context)!.navProviders,
            ),
            NavigationDestination(
              icon: const Icon(Icons.extension_outlined),
              label: AppLocalizations.of(context)!.navSkills,
            ),
            NavigationDestination(icon: const Icon(Icons.tune), label: AppLocalizations.of(context)!.navSettings),
          ],
        ),
      ),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/terminal',
              builder: (_, _) => const TerminalScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/providers',
              builder: (_, _) => const ProvidersScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(path: '/skills', builder: (_, _) => const SkillsScreen()),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
            ),
          ],
        ),
      ],
    ),
  ],
);

class OrbitApp extends ConsumerStatefulWidget {
  const OrbitApp({super.key});
  @override
  ConsumerState<OrbitApp> createState() => _OrbitAppState();
}

class _OrbitAppState extends ConsumerState<OrbitApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(privacyProvider); // loads the privacy-mode state before anything else starts working
    ref.read(remoteLinkProvider).start();
    // Must run from launch: this is what makes the assistant talk once a listed call is answered.
    ref.read(callAssistantProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onResume());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _onResume();
  }

  /// Refresh overlay status and honour "orb tapped -> start listening".
  Future<void> _onResume() async {
    ref.read(taskManagerProvider); // restores and resumes the task queue
    ref
        .read(automationManagerProvider.future)
        .then((_) => ref.read(automationManagerProvider.notifier).rearmAll());
    ref.read(overlayProvider.notifier).refresh();
    ref.read(overlayLinkProvider).consumeCommand();
    if (await ref.read(overlayLinkProvider).consumeLiveRequest()) {
      _router.go('/live');
    }
    ref.read(accessibilityProvider.notifier).refresh();
    // First launch: ask for everything up front (once).
    if (await ref.read(secureStoreProvider).read(setupDoneKey) != '1') {
      _router.go('/setup');
      return;
    }
    if (await ref.read(secureStoreProvider).read(tourDoneKey) != '1') {
      _router.push('/tour');
      return;
    }
    // Testing phase: ask to sign in right after the tour (once), so the team can help fix bugs on this phone.
    if (await ensureFirebase() &&
        FirebaseAuth.instance.currentUser == null &&
        await ref.read(secureStoreProvider).read('account_prompted') != '1') {
      await ref.read(secureStoreProvider).write('account_prompted', '1');
      _router.push('/account');
      return;
    }
    final r = await ref
        .read(nativeGatewayProvider)
        .execute('system', 'consume_voice_request');
    if (r.data['voice'] == 'true' && !ref.read(voiceProvider).listening) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      ref.read(voiceProvider.notifier).orbTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Orbive',
      routerConfig: _router,
      // Large system font sizes must not break layouts: allow up to 1.4x.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: ref.watch(languageProvider).uiLocale,
      themeMode: ThemeMode.dark,
      theme: OrbitTheme.light(),
      darkTheme: OrbitTheme.dark(),
    );
  }
}
