import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_state.dart';
import 'core/agent/agent_engine.dart';
import 'core/agent/agent_session.dart';
import 'core/agent/task_kind.dart';
import 'core/storage/conversation_store.dart';
import 'core/agent/planner.dart';
import 'core/memory/memory_store.dart';
import 'services/google/gmail_tools.dart';
import 'services/appmap/app_map.dart';
import 'services/compat/compat.dart';
import 'services/appmap/app_map_sync.dart';
import 'services/appmap/app_tools.dart';
import 'services/reflex/reflex_tools.dart';
import 'services/appmap/playbook_runner.dart';
import 'skills/cloud/skill_cloud.dart';
import 'features/automations/automations.dart';
import 'features/command_terminal/voice_controller.dart';
import 'features/tasks/task_manager.dart';
import 'core/providers/vision.dart';
import 'services/android_bridge/life_tools.dart';
import 'services/android_bridge/screen_tools.dart';
import 'services/android_bridge/notification_tools.dart';
import 'services/web/research_tools.dart';
import 'features/command_terminal/term_items.dart';
import 'core/agent/local_commands.dart';
import 'core/agent/command_brain.dart';
import 'core/language/indic_words.dart';
import 'core/language/language.dart';
import 'core/providers/model_registry.dart';
import 'services/reflex/foreground.dart';
import 'core/execution/tool.dart';
import 'core/providers/ai_provider.dart';
import 'core/providers/provider_config.dart';
import 'core/providers/provider_factory.dart';
import 'core/providers/provider_router.dart';
import 'core/privacy_flag.dart';
import 'core/security/secure_store.dart';
import 'core/security/tool_registry.dart';
import 'services/android_bridge/native_gateway.dart';
import 'services/android_bridge/device_tools.dart';
import 'services/android_bridge/phone_tools.dart';
import 'skills/registry/skill_registry.dart';
import 'skills/skill_packages.dart';
import 'skills/validator/skill_validator.dart';

export 'features/command_terminal/term_items.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Public, read-only skill catalog in this project's Firebase Storage bucket.
final skillCloudProvider = Provider<SkillCloud>(
  (ref) => SkillCloud('orbit-assistant-25a84.firebasestorage.app'),
);

final secureStoreProvider = Provider<SecureStore>((_) => KeystoreSecureStore());
final nativeGatewayProvider = Provider<NativeGateway>(
  (_) => PigeonNativeGateway(),
);

final appMapStoreProvider = Provider<AppMapStore>((_) => AppMapStore());
final appMapSyncProvider = Provider<AppMapSync>(
  (ref) => AppMapSync(
    ref.watch(appMapStoreProvider),
    ref.watch(secureStoreProvider),
    ref.watch(nativeGatewayProvider),
  ),
);
final appMapScannerProvider = Provider<AppMapScanner>(
  (ref) => AppMapScanner(
    ref.watch(nativeGatewayProvider),
    ref.watch(appMapStoreProvider),
  ),
);

final toolRegistryProvider = Provider<ToolRegistry>((ref) {
  final r = ToolRegistry();
  registerPhoneTools(r, ref.watch(nativeGatewayProvider));
  registerDeviceTools(r, ref.watch(nativeGatewayProvider));
  registerNotificationTools(r, ref.watch(nativeGatewayProvider));
  registerLifeTools(r, ref.watch(nativeGatewayProvider));
  registerResearchTools(r);
  registerGmailTools(r, ref.watch(nativeGatewayProvider));
  registerAppTools(
    r,
    ref.watch(nativeGatewayProvider),
    ref.watch(appMapStoreProvider),
    PlaybookRunner(
      ref.watch(nativeGatewayProvider),
      ref.watch(appMapStoreProvider),
    ),
  );
  registerReflexTools(r, ref.watch(nativeGatewayProvider));
  registerScreenTools(
    r,
    ref.watch(nativeGatewayProvider),
    (jpeg, prompt) => ref.read(visionRouterProvider).describe(jpeg, prompt),
  );
  registerMemoryTools(
    r,
    ref.read(memoryStoreProvider),
    () => ref.invalidate(memoryProvider),
  );
  return r;
});

/// Where user-installed skills live (app-private storage).
final skillPackagesProvider = FutureProvider<SkillPackages>((ref) async {
  final base = await getApplicationDocumentsDirectory();
  final builtIn = <String>{};
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  for (final a in manifest.listAssets()) {
    final m = RegExp(r'^skills/([^/]+)/SKILL.md$').firstMatch(a);
    if (m != null) builtIn.add(m[1]!);
  }
  return SkillPackages(
    Directory('${base.path}${Platform.pathSeparator}user_skills'),
    SkillValidator(ref.watch(toolRegistryProvider)),
    builtIn: builtIn,
  );
});

/// Which skills the user turned on/off survives restarts.
Future<Set<String>> _readSet(SecureStore s, String key) async {
  final raw = await s.read(key);
  return raw == null ? {} : {for (final e in jsonDecode(raw) as List) '$e'};
}

/// Discovers bundled skills (SKILL.md + optional manifest.yaml) and the
/// user-installed ones. User skills stay OFF until the user approves them.
final skillRegistryProvider = FutureProvider<SkillRegistry>((ref) async {
  final tools = ref.watch(toolRegistryProvider);
  final registry = SkillRegistry(SkillValidator(tools));
  final store = ref.read(storeForState);
  final disabled = await _readSet(store, 'skills.disabled');
  final enabledUser = await _readSet(store, 'skills.enabledUser');
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final assets = manifest.listAssets();
  final paths =
      assets
          .where((a) => a.startsWith('skills/') && a.endsWith('/SKILL.md'))
          .toList()
        ..sort();
  for (final p in paths) {
    final mp = p.replaceFirst('SKILL.md', 'manifest.yaml');
    final name = p.split('/')[1];
    try {
      registry.register(
        await rootBundle.loadString(p),
        manifestYaml: assets.contains(mp)
            ? await rootBundle.loadString(mp)
            : null,
        enabled: !disabled.contains(name),
      );
    } catch (e) {
      // One broken skill must never take the others down with it.
      debugPrint('skill $name failed to load: $e');
    }
  }
  registerUserSkills(
    registry,
    await ref.watch(skillPackagesProvider.future),
    enabledUser,
  );
  return registry;
});

/// All skill changes go through here so they persist and refresh the app.
class SkillController {
  SkillController(this._ref);
  final Ref _ref;

  Future<void> _persist(SkillRegistry r) async {
    final store = _ref.read(storeForState);
    await store.write(
      'skills.disabled',
      jsonEncode([
        for (final s in r.all)
          if (s.builtIn && !s.enabled) s.skill.name,
      ]),
    );
    await store.write(
      'skills.enabledUser',
      jsonEncode([
        for (final s in r.all)
          if (!s.builtIn && s.enabled) s.skill.name,
      ]),
    );
  }

  Future<bool> setEnabled(String name, bool on) async {
    final r = await _ref.read(skillRegistryProvider.future);
    final ok = r.setEnabled(name, on);
    if (ok) await _persist(r);
    _ref.invalidate(skillRegistryProvider);
    return ok;
  }

  SkillPreview preview(
    SkillPackages p,
    SkillRegistry r,
    String md,
    String? manifest,
  ) => p.preview(
    md,
    manifestYaml: manifest,
    known: {for (final s in r.all) s.skill.name},
  );

  /// Installs (or updates) a user skill. It is NOT enabled; the user approves that separately.
  Future<String?> install(String md, {String? manifest}) async {
    final r = await _ref.read(skillRegistryProvider.future);
    final p = await _ref.read(skillPackagesProvider.future);
    final err = p.install(
      md,
      manifestYaml: manifest,
      known: {for (final s in r.all) s.skill.name},
    );
    if (err == null) {
      final name = p.preview(md, manifestYaml: manifest).skill.name as String;
      r.remove(name);
      await _persist(r);
      _ref.invalidate(skillRegistryProvider);
    }
    return err;
  }

  Future<void> uninstall(String name) async {
    final p = await _ref.read(skillPackagesProvider.future);
    p.uninstall(name);
    final r = await _ref.read(skillRegistryProvider.future);
    r.remove(name);
    await _persist(r);
    _ref.invalidate(skillRegistryProvider);
  }

  Future<bool> rollback(String name) async {
    final p = await _ref.read(skillPackagesProvider.future);
    final ok = p.rollback(name);
    if (ok) {
      final r = await _ref.read(skillRegistryProvider.future);
      r.remove(name);
      await _persist(r);
      _ref.invalidate(skillRegistryProvider);
    }
    return ok;
  }
}

final skillControllerProvider = Provider<SkillController>(SkillController.new);

// ---- Providers: persisted list (priority order) + keys -------------------

/// Priority-ordered provider configs plus their API keys. Keys are held in
/// memory only because requests need them; the UI never displays them.
class ProviderBook {
  const ProviderBook(this.configs, this.keys);
  final List<ProviderConfig> configs;
  final Map<String, String> keys;

  bool hasKey(String id) => (keys[id] ?? '').isNotEmpty;
  ProviderConfig? byId(String id) =>
      configs.where((c) => c.id == id).firstOrNull;

  /// Usable = enabled and has a key (or the kind does not need one).
  bool isUsable(ProviderConfig c) =>
      c.enabled && (hasKey(c.id) || providerSpecs[c.kind]!.keyOptional);
}

class ProviderBookNotifier extends AsyncNotifier<ProviderBook> {
  static const _kConfigs = 'providers.config';
  static String _kKey(String id) => 'providers.key.$id';

  SecureStore get _store => ref.read(secureStoreProvider);

  @override
  Future<ProviderBook> build() async {
    final raw = await _store.read(_kConfigs);
    final configs = <ProviderConfig>[];
    if (raw != null) {
      for (final j in jsonDecode(raw) as List) {
        configs.add(
          ProviderConfig.fromJson(Map<String, dynamic>.from(j as Map)),
        );
      }
    }
    final keys = <String, String>{};
    for (final c in configs) {
      final k = await _store.read(_kKey(c.id));
      if (k != null && k.isNotEmpty) keys[c.id] = k;
    }
    return ProviderBook(configs, keys);
  }

  Future<void> _commit(
    List<ProviderConfig> configs,
    Map<String, String> keys,
  ) async {
    await _store.write(
      _kConfigs,
      jsonEncode([for (final c in configs) c.toJson()]),
    );
    state = AsyncData(ProviderBook(configs, keys));
  }

  ProviderBook get _cur => state.value ?? const ProviderBook([], {});

  /// Adds a provider (several custom endpoints are allowed). Returns its id.
  Future<String> add(ProviderKind kind) async {
    var id = kind.name;
    var n = 2;
    while (_cur.byId(id) != null) {
      id = '${kind.name}-${n++}';
    }
    await _commit([
      ..._cur.configs,
      ProviderConfig.fresh(kind, id: id),
    ], _cur.keys);
    return id;
  }

  Future<void> saveConfig(ProviderConfig c) =>
      _commit([for (final x in _cur.configs) x.id == c.id ? c : x], _cur.keys);

  Future<void> setKey(String id, String key) async {
    await _store.write(_kKey(id), key.trim());
    await _commit(_cur.configs, {..._cur.keys, id: key.trim()});
  }

  Future<void> deleteKey(String id) async {
    await _store.delete(_kKey(id));
    await _commit(_cur.configs, {..._cur.keys}..remove(id));
  }

  Future<void> remove(String id) async {
    await _store.delete(_kKey(id));
    await _commit([
      for (final c in _cur.configs)
        if (c.id != id) c,
    ], {..._cur.keys}..remove(id));
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    final list = [..._cur.configs];
    if (newIndex > oldIndex) newIndex -= 1;
    list.insert(newIndex, list.removeAt(oldIndex));
    await _commit(list, _cur.keys);
  }
}

final providerBookProvider =
    AsyncNotifierProvider<ProviderBookNotifier, ProviderBook>(
      ProviderBookNotifier.new,
    );

// ---- Provider health / usage (in memory, this session) ---------------------

class ProviderStats {
  const ProviderStats({
    this.requests = 0,
    this.failures = 0,
    this.fallbacks = 0,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.lastSuccess,
    this.lastFailure,
    this.lastFailureKind,
    this.lastError,
  });
  final int requests;
  final int failures;
  final int fallbacks;
  final int inputTokens;
  final int outputTokens;
  final DateTime? lastSuccess;
  final DateTime? lastFailure;
  final AiFailureKind? lastFailureKind;
  final String? lastError;

  /// null = never used this session.
  bool? get healthy {
    if (lastSuccess == null && lastFailure == null) return null;
    if (lastFailure == null) return true;
    if (lastSuccess == null) return false;
    return lastSuccess!.isAfter(lastFailure!);
  }
}

class HealthState {
  const HealthState({this.stats = const {}, this.history = const []});
  final Map<String, ProviderStats> stats;
  final List<ProviderEvent> history; // newest first, capped
  ProviderStats of(String id) => stats[id] ?? const ProviderStats();
}

class HealthNotifier extends Notifier<HealthState> {
  @override
  HealthState build() => const HealthState();

  void record(ProviderEvent e) {
    final s = state.of(e.providerId);
    final next = ProviderStats(
      requests: s.requests + 1,
      failures: s.failures + (e.success ? 0 : 1),
      fallbacks: s.fallbacks + (e.fellBack ? 1 : 0),
      inputTokens: s.inputTokens + (e.inputTokens ?? 0),
      outputTokens: s.outputTokens + (e.outputTokens ?? 0),
      lastSuccess: e.success ? e.at : s.lastSuccess,
      lastFailure: e.success ? s.lastFailure : e.at,
      lastFailureKind: e.success ? s.lastFailureKind : e.failure,
      lastError: e.success ? s.lastError : e.message,
    );
    state = HealthState(
      stats: {...state.stats, e.providerId: next},
      history: [e, ...state.history].take(100).toList(),
    );
  }

  void clear() => state = const HealthState();
}

final providerHealthProvider = NotifierProvider<HealthNotifier, HealthState>(
  HealthNotifier.new,
);

/// Set by the session notifier so approval prompts show up in the live view.
void Function(bool waiting, String tool)? approvalObserver;

/// Shows a confirmation dialog for sensitive tools.
Future<bool> confirmWithDialog(
  ToolDefinition tool,
  Map<String, dynamic> args, {
  Ref? ref,
}) async {
  final ctx = rootNavigatorKey.currentContext;
  if (ctx == null) return false;
  approvalObserver?.call(true, tool.id);
  // The same question can be answered by voice ("yes" / "no"), by typing, or from the website.
  final answer = Completer<bool>();
  VoiceConfirm._c = answer;
  final shortDesc = tool.description.length > 140 ? '${tool.description.substring(0, 140)}…' : tool.description;
  VoiceConfirm.asking.value = 'Waiting for approval: $shortDesc. Reply yes or no.';
  if (ref != null) {
    unawaited(() async {
      try {
        final voice = ref.read(voiceProvider.notifier);
        await voice.pauseForSpeech();
        await ref
            .read(speakerProvider)
            .speak('Allow this action? $shortDesc. Say yes or no.', ref.read(prefsProvider).value?.speechRate ?? 0.5)
            .timeout(const Duration(seconds: 20), onTimeout: () {});
        voice.resumeAfterSpeech();
      } catch (_) {}
    }());
  }
  // Nobody at the phone (a website command, say): treat no answer as "no" so Orbive is not stuck waiting.
  BuildContext? open;
  final expire = Timer(const Duration(minutes: 2), () {
    final o = open;
    if (o != null && o.mounted) Navigator.pop(o, false);
  });
  unawaited(answer.future.then((v) {
    final o = open;
    if (o != null && o.mounted) Navigator.pop(o, v);
  }));
  final ok = await showDialog<bool>(
    context: ctx,
    builder: (c) {
      open = c;
      return AlertDialog(
      title: const Text('Allow this action?'),
      content: Text('${tool.description}\n\n$args'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Deny'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Allow'),
        ),
      ],
    );
    },
  );
  expire.cancel();
  open = null;
  if (!answer.isCompleted) answer.complete(ok ?? false);
  if (identical(VoiceConfirm._c, answer)) VoiceConfirm._c = null;
  VoiceConfirm.asking.value = null;
  approvalObserver?.call(false, tool.id);
  return ok ?? false;
}

/// A spoken (or typed) yes/no for sending a message. "Continue" sends; "cancel" does not.
class VoiceConfirm {
  static Completer<bool>? _c;
  /// What Orbive is waiting for an answer to (null when nothing). The website link shows it in the live chat.
  static final asking = ValueNotifier<String?>(null);

  /// An answer that came from the website's Approve / Deny button.
  static bool answer(bool yes) {
    final c = _c;
    if (c == null || c.isCompleted) return false;
    c.complete(yes);
    return true;
  }
  // The WHOLE phrase must be an answer: "send a message to Ravi" or "yes but change it" is not a yes.
  static final _yes = RegExp(r"^(?:(?:ok(?:ay)?|yes|yeah)[ ,]+)?(?:ok(?:ay)?|yes|yeah|yep|continue|go ahead|send(?: it)?(?: now)?|confirm|proceed)(?: please)?[.! ]*$", caseSensitive: false);
  static final _no = RegExp(r"^(?:(?:no|please)[ ,]+)?(?:no|nope|cancel(?: it| that)?|stop(?: it)?|don'?t(?: send(?: it)?)?|do not send(?: it)?|wait|never ?mind|abort|discard|clear|wrong)[.! ]*$", caseSensitive: false);

  /// Global Stop: a message that is waiting to be sent is not sent.
  static void decline() {
    final c = _c;
    if (c != null && !c.isCompleted) c.complete(false);
  }

  /// Called for every phrase typed or spoken; true when it answered a pending question.
  static bool offer(String text) {
    final c = _c;
    if (c == null || c.isCompleted) return false;
    final t = text.trim();
    if (_yes.hasMatch(t) || IndicControls.matches(Control.yes, t)) {
      c.complete(true);
      return true;
    }
    if (_no.hasMatch(t) || IndicControls.matches(Control.no, t)) {
      c.complete(false);
      return true;
    }
    return false;
  }

  static bool get pending => _c != null && !_c!.isCompleted;
}

bool _isSendAction(ToolDefinition tool, Map<String, dynamic> args) =>
    tool.id == 'app_do' && RegExp(r'^send(_|$)', caseSensitive: false).hasMatch('${args['action'] ?? ''}');

/// Sending a message is confirmed by voice, not by a dialog: Orbive reads out who and what, and sends when
/// you say (or type) "continue". Everything else still gets the approval dialog.
ConfirmHandler confirmFor(Ref ref) => (tool, args) async {
      // A draft is only typed into the box and never sent, so it needs no question.
      if (tool.id == 'app_do' && '${args['action']}'.startsWith('draft_message')) return true;
      if (!_isSendAction(tool, args)) return confirmWithDialog(tool, args, ref: ref);
      final to = '${args['contact'] ?? args['to'] ?? 'them'}';
      final body = '${args['text'] ?? args['body'] ?? ''}';
      final nth = args['nth'] == null ? '' : ' (number ${args['nth']})';
      final prompt = switch (ref.read(languageProvider)) {
        AppLang.te => '$to$nth కి పంపాలా: $body. పంపడానికి "కంటిన్యూ" అనండి, వద్దంటే "క్యాన్సిల్" అనండి.',
        AppLang.hi => '$to$nth को भेजूँ: $body. भेजने के लिए "कंटिन्यू" बोलिए, नहीं तो "कैंसिल"।',
        _ => 'Send to $to$nth: $body. Say continue to send, or cancel.',
      };
      final ctx = rootNavigatorKey.currentContext;
      final messenger = ctx == null ? null : ScaffoldMessenger.maybeOf(ctx);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(SnackBar(content: Text(prompt), duration: const Duration(seconds: 40)));
      approvalObserver?.call(true, tool.id);
      final c = Completer<bool>();
      VoiceConfirm._c = c;
      VoiceConfirm.asking.value = 'Waiting for approval: $prompt';
      try {
        final voice = ref.read(voiceProvider.notifier);
        await voice.pauseForSpeech();
        await ref
            .read(speakerProvider)
            .speak(prompt, ref.read(prefsProvider).value?.speechRate ?? 0.5, lang: ttsTagFor(prompt, ref.read(languageProvider)))
            .timeout(const Duration(seconds: 20), onTimeout: () {});
        voice.resumeAfterSpeech();
        return await c.future.timeout(const Duration(seconds: 40), onTimeout: () => false);
      } finally {
        VoiceConfirm._c = null;
        VoiceConfirm.asking.value = null;
        messenger?.hideCurrentSnackBar();
        approvalObserver?.call(false, tool.id);
      }
    };

/// App-handled commands (no AI). Available as soon as skills are loaded.
final localCommandsProvider = Provider<LocalCommandRunner?>((ref) {
  final skills = ref.watch(skillRegistryProvider).value;
  if (skills == null) return null;
  return LocalCommandRunner(
    tools: ref.watch(toolRegistryProvider),
    skills: skills,
    confirm: confirmFor(ref),
    guard: ref.watch(toolGuardProvider),
    appInfo: (topic) async {
      if (topic == 'tasks') {
        final l = (await ref.read(
          taskManagerProvider.future,
        )).where((t) => t.isOpen).toList();
        if (l.isEmpty) return 'No open tasks.';
        return 'Open tasks:\n${[for (final t in l) '• ${t.label} (${t.status.name})'].join('\n')}';
      }
      final l = await ref.read(automationManagerProvider.future);
      if (l.isEmpty)
        return 'No automations yet. Ask me to create one.';
      return 'Automations:\n${[for (final a in l) '• ${a.name}: ${a.enabled ? 'on' : 'off'}${a.repeat == Repeat.none ? '' : ', ${a.repeat.name}'}'].join('\n')}';
    },
    runAutomation: (n) =>
        ref.read(automationManagerProvider.notifier).runNow(n),
  );
});

/// Vision requests: capable providers first, only those allowed to receive screen data.
final visionRouterProvider = Provider<VisionRouter>((ref) {
  final book = ref.watch(providerBookProvider).value;
  if (book == null) return VisionRouter(const [], const {});
  final usable = book.configs.where(book.isUsable).toList()
    ..sort(
      (a, b) => VisionRouter.rank(a.kind).compareTo(VisionRouter.rank(b.kind)),
    );
  return VisionRouter(
    [
      for (final c in usable)
        if (buildProvider(c, book.keys[c.id]) case final VisionProvider v)
          (c.id, c.displayName, v),
    ],
    {for (final c in usable) c.id: c.allowedData},
  );
});

/// Builds an engine from the enabled providers, in priority order. Null until
/// at least one provider is usable.
final agentEngineProvider = Provider<AgentEngine?>((ref) {
  final book = ref.watch(providerBookProvider).value;
  final skills = ref.watch(skillRegistryProvider).value;
  if (book == null || skills == null) return null;
  final usable = book.configs.where(book.isUsable).toList();
  if (usable.isEmpty) return null;
  final health = ref.read(providerHealthProvider.notifier);
  final router = ProviderRouter(
    [for (final c in usable) buildProvider(c, book.keys[c.id])],
    allowedData: {for (final c in usable) c.id: c.allowedData},
    onEvent: health.record,
  );
  return AgentEngine(
    router: router,
    tools: ref.watch(toolRegistryProvider),
    skills: skills,
    confirm: confirmFor(ref),
    guard: ref.watch(toolGuardProvider),
    route: (text) {
      final routes = ref.read(prefsProvider).value?.routes ?? const {};
      final id = routes[classifyTask(text).name];
      return usable.any((c) => c.id == id) ? id : null;
    },
    memory: () {
      if (ref.read(prefsProvider).value?.useMemory == false) return '';
      final off = ref.read(prefsProvider).value?.memoryOff ?? const {};
      final m = ref.read(memoryProvider).value ?? const [];
      final lines = <String>[];
      for (final c in MemoryCategory.values) {
        if (off.contains(c.name)) continue;
        final items = m.where((e) => e.category == c).toList();
        if (items.isEmpty) continue;
        lines.add('${c.label}:');
        lines.addAll(items.map((e) => '- ${e.text}'));
      }
      return lines.join('\n');
    },
  );
});

// ---- Agent session (event stream) ------------------------------------------

class AgentSessionNotifier extends Notifier<AgentSessionState> {
  @override
  AgentSessionState build() {
    approvalObserver = (waiting, tool) {
      _add(
        AgentBusEvent(
          AgentEventKind.approvalRequired,
          tool: tool,
          detail: waiting ? 'waiting' : 'answered',
        ),
        phase: waiting ? AgentPhase.waitingApproval : AgentPhase.runningTool,
      );
    };
    ref.onDispose(() => approvalObserver = null);
    return const AgentSessionState();
  }

  void _add(
    AgentBusEvent e, {
    AgentPhase? phase,
    String? task,
    String? tool,
    String? skill,
    bool clearTool = false,
  }) {
    state = state.copy(
      phase: phase,
      task: task,
      tool: tool,
      skill: skill,
      clearTool: clearTool,
      events: [...state.events, e].takeLast(200),
      steps: e.kind == AgentEventKind.toolInvoked
          ? state.steps + 1
          : state.steps,
    );
  }

  String? skillFor(String tool) {
    final r = ref.read(skillRegistryProvider).value;
    return r?.all
        .where((s) => s.enabled && s.skill.tools.contains(tool))
        .firstOrNull
        ?.skill
        .name;
  }

  void started(String task) {
    state = AgentSessionState(
      phase: AgentPhase.thinking,
      task: task,
      events: [AgentBusEvent(AgentEventKind.started, detail: task)],
    );
  }

  void planned(String plan) {
    state = state.copy(
      events: [
        ...state.events,
        AgentBusEvent(AgentEventKind.planned, detail: plan),
      ],
    );
  }

  void onAgentEvent(AgentEvent e) {
    switch (e) {
      case ToolStarted():
        final skill = skillFor(e.tool);
        if (skill != null && skill != state.skill)
          _add(
            AgentBusEvent(
              AgentEventKind.skillSelected,
              skill: skill,
              detail: skill,
            ),
          );
        _add(
          AgentBusEvent(
            AgentEventKind.toolInvoked,
            tool: e.tool,
            skill: skill,
            detail: e.args.toString(),
          ),
          phase: AgentPhase.runningTool,
          tool: e.tool,
          skill: skill,
        );
      case ToolFinished():
        _add(
          AgentBusEvent(
            AgentEventKind.toolCompleted,
            tool: e.tool,
            ok: e.result.ok,
            detail: e.result.ok ? 'ok' : '${e.result.errorCode}',
          ),
          phase: AgentPhase.thinking,
          clearTool: true,
        );
      case AgentTextDelta():
        if (state.phase != AgentPhase.thinking &&
            state.phase != AgentPhase.paused)
          state = state.copy(phase: AgentPhase.thinking);
      case AgentFinal():
        _add(
          AgentBusEvent(AgentEventKind.completed),
          phase: AgentPhase.done,
          clearTool: true,
        );
      case AgentFailed():
        _add(
          AgentBusEvent(AgentEventKind.failed, detail: e.message),
          phase: AgentPhase.failed,
          clearTool: true,
        );
      case AgentCancelled():
        _add(
          AgentBusEvent(AgentEventKind.cancelled),
          phase: AgentPhase.cancelled,
          clearTool: true,
        );
      case AgentTextReset():
        break;
    }
  }

  void paused() =>
      _add(AgentBusEvent(AgentEventKind.paused), phase: AgentPhase.paused);
  void resumed() => _add(
    AgentBusEvent(AgentEventKind.resumed),
    phase: state.tool == null ? AgentPhase.thinking : AgentPhase.runningTool,
  );
  void steered(String text) =>
      _add(AgentBusEvent(AgentEventKind.steered, detail: text));
}

extension<T> on Iterable<T> {
  List<T> takeLast(int n) => length <= n ? toList() : skip(length - n).toList();
}

final agentSessionProvider =
    NotifierProvider<AgentSessionNotifier, AgentSessionState>(
      AgentSessionNotifier.new,
    );

// ---- Terminal state ------------------------------------------------------

class RunOutcome {
  const RunOutcome(this.status, this.text);
  final String status; // done | failed | cancelled
  final String text;
}

class TerminalState {
  const TerminalState({this.items = const [], this.busy = false});
  final List<TermItem> items;
  final bool busy;
}

class TerminalNotifier extends Notifier<TerminalState> {
  final List<ChatMessage> _session = [];
  CancelToken? _cancel;
  String _id = DateTime.now().microsecondsSinceEpoch.toString();

  @override
  TerminalState build() => const TerminalState();

  /// Start a fresh conversation (the old one stays in History).
  void clear() {
    _cancel?.cancel();
    _session.clear();
    ref.read(agentEngineProvider)?.resetSessionData();
    _id = DateTime.now().microsecondsSinceEpoch.toString();
    state = const TerminalState();
  }

  /// Re-open a saved conversation. The AI is given the saved user/assistant
  /// text only (tool output is not replayed).
  void open(Conversation c) {
    _cancel?.cancel();
    _id = c.id;
    _rebuildSession(c.items);
    ref.read(agentEngineProvider)?.resetSessionData();
    state = TerminalState(items: c.items);
  }

  void _rebuildSession(List<TermItem> items) {
    _session
      ..clear()
      ..addAll([
        for (final i in items)
          if (i is UserItem)
            ChatMessage.user(i.text)
          else if (i is AssistantItem && !i.isError)
            ChatMessage.model(i.text),
      ]);
  }

  /// Replace the user message at [index] with [text], drop everything after
  /// it, and run it again (edit & resend, regenerate and retry all use this).
  Future<void> resendFrom(int index, String text) async {
    if (state.busy || index < 0 || index >= state.items.length) return;
    final kept = state.items.sublist(0, index);
    _rebuildSession(kept);
    ref.read(agentEngineProvider)?.resetSessionData();
    state = TerminalState(items: kept);
    await send(text);
  }

  /// Run the last user command again (regenerate a reply or retry a failure).
  Future<void> regenerate() async {
    final i = state.items.lastIndexWhere((e) => e is UserItem);
    if (i < 0) return;
    await resendFrom(i, (state.items[i] as UserItem).text);
  }

  Future<void> _save(List<TermItem> items) async {
    final first = items.whereType<UserItem>().firstOrNull;
    if (first == null) return;
    try {
      final repo = await ref.read(conversationRepoProvider.future);
      await repo.save(
        Conversation(
          id: _id,
          title: Conversation.titleFrom(first.text),
          updatedAt: DateTime.now(),
          items: items,
        ),
      );
      ref.invalidate(conversationListProvider);
    } catch (e) {
      debugPrint('save conversation failed: $e');
    }
  }

  void cancel() => stop();

  /// Stop all pending work now (global stop).
  void stop() {
    VoiceConfirm.decline();
    _cancel?.cancel();
  }

  void pause() {
    if (!state.busy || _cancel == null || _cancel!.isPaused) return;
    _cancel!.pause();
    ref.read(agentSessionProvider.notifier).paused();
  }

  void resume() {
    if (_cancel == null || !_cancel!.isPaused) return;
    _cancel!.resume();
    ref.read(agentSessionProvider.notifier).resumed();
  }

  bool get isPaused => _cancel?.isPaused ?? false;

  /// A message while the agent is working: control words act immediately,
  /// anything else REDIRECTS the run (the current work stops, context is kept,
  /// and the correction is sent as the next instruction).
  Future<void> _steer(String t) async {
    final w = t.toLowerCase().replaceAll(RegExp(r'[.!]'), '').trim();
    if (const {
      'stop',
      'cancel',
      'abort',
      'stop it',
      'stop everything',
    }.contains(w))
      return stop();
    if (const {'pause', 'wait', 'hold on'}.contains(w)) return pause();
    if (const {'resume', 'continue', 'go on', 'carry on'}.contains(w))
      return resume();
    ref.read(agentSessionProvider.notifier).steered(t);
    _cancel?.cancel();
    for (var i = 0; i < 100 && state.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await send(
      t,
      modelText:
          'The user interrupted your previous work with this correction. Drop whatever you were doing that conflicts with it and follow it: $t',
    );
  }

  /// Runs [text] and reports how it ended (used by tasks and web commands).
  Future<RunOutcome> runCommand(
    String text, {
    Duration wait = const Duration(seconds: 90),
    bool remote = false,
  }) async {
    for (var i = 0; i < wait.inSeconds && state.busy; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (state.busy)
      return const RunOutcome(
        'failed',
        'The assistant was busy with another command.',
      );
    final start = state.items.length;
    final guard = ref.read(toolGuardProvider);
    if (remote) guard.origin = 'remote';
    try {
      await send(text, remote: remote);
    } finally {
      guard.origin = null;
    }
    final mine = state.items.length >= start
        ? state.items.sublist(start)
        : const <TermItem>[];
    final replies = mine.whereType<AssistantItem>().toList();
    final text0 = replies.isEmpty
        ? 'Done.'
        : replies.map((a) => a.text).join('\n');
    if (replies.any((a) => a.text == 'Cancelled.'))
      return RunOutcome('cancelled', text0);
    if (replies.any((a) => a.isError)) return RunOutcome('failed', text0);
    return RunOutcome('done', text0);
  }

  // Between accepting a command and showing it as busy there are several waits (skills, foreground app, the
  // phrase normaliser). A second command arriving then must queue behind the first, not run beside it.
  Future<void> _gate = Future.value();

  Future<void> send(String text, {String? modelText, bool remote = false}) async {
    final t = text.trim();
    if (t.isEmpty) return;
    if (PrivacyFlag.on) {
      // Privacy mode: nothing is sent to an AI or run on the phone.
      state = TerminalState(items: [...state.items, UserItem(t), const AssistantItem('Privacy mode is on, so Orbive is not acting. Turn it off in Settings to use commands.', isError: true)]);
      return;
    }
    // "continue" / "cancel" answers a message waiting to be sent. A website message can never do that.
    if (!remote && VoiceConfirm.offer(t)) return;
    final newLang = state.busy ? null : languageRequest(t);
    if (newLang != null) return _switchLanguage(t, newLang);
    if (state.busy && !remote) return _steer(t);
    final before = _gate;
    final done = Completer<void>();
    _gate = done.future;
    void release() {
      if (!done.isCompleted) done.complete();
    }

    try {
      await before;
      // The one before it is now running: a remote command waits its turn, a local one is a correction.
      while (remote && state.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (state.busy) {
        release();
        return await _steer(t);
      }
      await _send(t, release, modelText: modelText);
    } finally {
      release();
    }
  }

  Set<String>? _installed;

  /// Runs the plan on the phone. If a step fails in a way that looking at the screen may solve, the full
  /// assistant finishes the job, told what is already done so nothing is repeated.
  Stream<AgentEvent> _runBrain(LocalCommandRunner runner, BrainPlan plan, AgentEngine engine, String request) async* {
    final cancel = _cancel!;
    await for (final e in runner.runPlan(plan, cancel)) {
      if (e is PlanFailed && e.canHelp && !cancel.isCancelled) {
        yield* engine.run(
          '$request\n\n[Already done, do not repeat: ${e.done.isEmpty ? 'nothing' : e.done.join('; ')}. '
          'The step "${e.step}" failed: ${e.message} Finish that step and the rest: '
          '${plan.steps.skip(e.done.length + 1).map((x) => x.label).join('; ')}]',
          _session,
          cancel,
        );
        return;
      }
      yield e;
    }
  }

  /// "Speak in Telugu": the change is saved, shown and answered in the new language, without AI.
  Future<void> _switchLanguage(String said, AppLang lang) async {
    await ref.read(languageProvider.notifier).set(lang);
    final reply = languageChangedText(lang);
    final items = [...state.items, UserItem(said), AssistantItem(reply)];
    state = TerminalState(items: items);
    final voice = ref.read(voiceProvider.notifier);
    if (ref.read(voiceProvider).live || ref.read(prefsProvider).value?.speakReplies == true) {
      await voice.pauseForSpeech();
      await ref
          .read(speakerProvider)
          .speak(reply, ref.read(prefsProvider).value?.speechRate ?? 0.5, lang: ttsTagFor(reply, lang))
          .timeout(const Duration(seconds: 20), onTimeout: () {});
      voice.resumeAfterSpeech();
    }
    await _save(items);
  }

  Future<void> _send(String t, void Function() started, {String? modelText}) async {
    // 1) Commands the app can do by itself, without AI.
    // 2) Everything else goes to the AI agent.
    // Providers load lazily - make sure skills and settings are ready first.
    await Future.wait([
      ref.read(skillRegistryProvider.future),
      ref.read(providerBookProvider.future),
    ]);
    final runner = ref.read(localCommandsProvider);
    var local = runner?.tryRun(SpeechLexicon.fix(t));
    if (local == null && runner != null) {
      final en = IndicCommands.toEnglish(SpeechLexicon.fix(t));
      if (en != null) local = runner.tryRun(en);
    }
    // Which app the user is in now, so "search" or "the second one" means something to the AI.
    final nowIn = await Foreground(ref.read(nativeGatewayProvider)).label();
    final lang = ref.read(languageProvider);
    final ctxLine = '${nowIn == null ? '' : 'Now in: $nowIn. '}${replyLanguageNote(lang)}';
    final engine = ref.read(agentEngineProvider);
    var items = [...state.items, UserItem(t)];
    BrainPlan? brain;
    // Not a phrase the phone engine knows: one small text-only AI call plans the whole request, and the
    // phone carries it out. The screen-reading assistant is only for what that cannot do.
    if (local == null && runner != null && engine != null && modelText == null && CommandBrain.worthTrying(t)) {
      state = TerminalState(items: items); // show what was heard while the plan is made
      final gw = ref.read(nativeGatewayProvider);
      gw.execute('system', 'overlay_update', {'status': 'Planning…'});
      _installed ??= (await CompatReader(gw).installed()).keys.toSet();
      brain = await CommandBrain(engine.router, ref.read(appMapStoreProvider))
          .plan(SpeechLexicon.fix(t), installed: _installed!, prefer: ref.read(prefsProvider).value?.routes['planning'] ??
                  ModelRegistry.pick(ModelTask.fastCommand, engine.router.providers, indic: lang != AppLang.en),
              context: ctxLine)
          .timeout(const Duration(seconds: 9), onTimeout: () => null);
      gw.execute('system', 'overlay_update', {'status': 'Listening'});
    }
    if (local == null && engine == null) {
      state = TerminalState(
        items: [
          ...items,
          const AssistantItem(
            'Add an AI provider key in the Providers tab to use AI. Simple commands like "open WhatsApp" work without it.',
            isError: true,
          ),
        ],
      );
      return;
    }
    state = TerminalState(items: items, busy: true);
    _cancel = CancelToken();
    started();
    modelText = '[$ctxLine]\n${modelText ?? t}';
    final session = ref.read(agentSessionProvider.notifier)..started(t);
    int? streamAt;
    if (brain != null && brain.steps.isNotEmpty) {
      if (brain.steps.length > 1) session.planned([for (final (i, x) in brain.steps.indexed) '${i + 1}. ${x.label}'].join('\n'));
      local = _runBrain(runner!, brain, engine!, modelText);
    } else if (brain?.outline != null) {
      final o = brain!.outline!;
      items = [...items, AssistantItem(o.toDisplay())];
      state = TerminalState(items: items, busy: true);
      session.planned(o.toDisplay());
      modelText = '$modelText\n\n${o.toPrompt()}';
    }
    // Multi-step / multi-app requests get a short plan first (one extra model
    // call). The same engine then follows it; nothing runs outside the guard.
    if (local == null && brain == null && engine != null && Planner.shouldPlan(t)) {
      final plan = await Planner(
        engine.router,
      ).plan(t, prefer: ref.read(prefsProvider).value?.routes['planning']);
      if (plan != null && !_cancel!.isCancelled) {
        items = [...items, AssistantItem(plan.toDisplay())];
        state = TerminalState(items: items, busy: true);
        session.planned(plan.toDisplay());
        modelText = '$modelText\n\n${plan.toPrompt()}';
      }
    }
    try {
      await for (final e
          in local ?? engine!.run(modelText, _session, _cancel!)) {
        session.onAgentEvent(e);
        switch (e) {
          case ToolStarted():
            streamAt = null; // text so far stays as a normal message
            items = [...items, ToolItem(e.tool, e.args)];
          case ToolFinished():
            final i = items.lastIndexWhere(
              (x) => x is ToolItem && x.tool == e.tool && x.result == null,
            );
            if (i >= 0)
              items = [...items]
                ..[i] = ToolItem(
                  e.tool,
                  (items[i] as ToolItem).args,
                  result: e.result,
                );
          case AgentTextDelta():
            if (streamAt == null) {
              items = [...items, AssistantItem(e.text)];
              streamAt = items.length - 1;
            } else {
              final cur = items[streamAt] as AssistantItem;
              items = [...items]
                ..[streamAt] = AssistantItem('${cur.text}${e.text}');
            }
          case AgentTextReset():
            if (streamAt != null) {
              items = [...items]..removeAt(streamAt);
              streamAt = null;
            }
          case AgentFinal():
            if (streamAt != null) {
              items = [...items]..[streamAt] = AssistantItem(e.text);
              streamAt = null;
            } else {
              items = [...items, AssistantItem(e.text)];
            }
          case AgentFailed():
            if (streamAt != null) {
              items = [...items]..removeAt(streamAt);
              streamAt = null;
            }
            items = [...items, AssistantItem(e.message, isError: true)];
          case AgentCancelled():
            items = [
              ...items,
              const AssistantItem('Cancelled.', isError: true),
            ];
        }
        state = TerminalState(items: items, busy: true);
      }
    } catch (e) {
      items = [...items, AssistantItem('Unexpected error: $e', isError: true)];
    }
    if (local == null && engine != null) {
      for (final n in engine.router.notices) {
        items = [...items, AssistantItem(n, isError: true)];
      }
      engine.router.notices.clear();
    }
    state = TerminalState(items: items);
    final last = items.lastOrNull;
    final vs = ref.read(voiceProvider);
    final live = vs.live;
    if (live || vs.awake) {
      // A green tick or an alert mark beside the cursor: did it work?
      final bad = last is AssistantItem && last.isError;
      final note = last is AssistantItem ? last.text.replaceAll('\n', ' ') : 'Done';
      ref.read(nativeGatewayProvider).execute('system', 'pointer_result', {
        'ok': '${!bad}',
        'note': note.length > 60 ? '${note.substring(0, 60)}…' : note,
      });
    }
    // Short acknowledgements ("Opened YouTube.") are not spoken while the mic is live: the cursor
    // label already says it, and speaking would deafen the mic for the next command.
    final shortAck = live && last is AssistantItem && last.text.length < 70;
    if (last is AssistantItem &&
        !last.isError &&
        !shortAck &&
        (live || ref.read(prefsProvider).value?.speakReplies == true)) {
      // The microphone is closed while Orbive talks so it never hears itself.
      final voice = ref.read(voiceProvider.notifier);
      await voice.pauseForSpeech();
      await ref
          .read(speakerProvider)
          .speak(last.text, ref.read(prefsProvider).value?.speechRate ?? 0.5, lang: ttsTagFor(last.text, ref.read(languageProvider)))
          .timeout(const Duration(seconds: 20), onTimeout: () {});
      voice.resumeAfterSpeech();
    }
    await _save(items);
  }
}

final terminalProvider = NotifierProvider<TerminalNotifier, TerminalState>(
  TerminalNotifier.new,
);
