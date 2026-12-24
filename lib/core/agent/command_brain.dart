import 'dart:convert';

import '../../services/appmap/app_map.dart';
import '../providers/ai_provider.dart';
import '../providers/provider_router.dart';
import 'planner.dart';

/// One thing the phone does by itself: an app-map action, or a command the phone engine knows.
class BrainStep {
  const BrainStep.app(String this.app, String this.action, this.args) : command = null;
  const BrainStep.command(String this.command) : app = null, action = null, args = const {};
  final String? app, action, command;
  final Map<String, dynamic> args;

  bool get sends => action?.startsWith('send') ?? false;
  String get label => command ?? '$app: ${action!.replaceAll('_', ' ')}${args.isEmpty ? '' : ' (${args.values.join(', ')})'}';
}

/// What the AI decided. Either [steps] the phone can carry out without looking at the screen, or
/// (when [steps] is empty) work for the full assistant, possibly with an outline to follow.
class BrainPlan {
  const BrainPlan(this.steps, this.say, this.outline);
  final List<BrainStep> steps;

  /// The spoken answer once every step has worked, in the user's language.
  final String say;
  final Plan? outline;
}

/// The planner in front of everything the phone does not recognise by itself. ONE small text-only call
/// turns the whole request into a list of ready-made actions; the phone then carries them out. No
/// screenshot and no screen reading is sent, which is where most of the tokens used to go. The full
/// assistant, which does read the screen, is used only when no ready-made action fits or one fails.
class CommandBrain {
  CommandBrain(this.router, this.store);
  final ProviderRouter router;
  final AppMapStore store;

  static final _question = RegExp(
    r'^(what|why|how|who|when|where|which|explain|tell me|write|summar|translate|define|is |are |can you tell)',
    caseSensitive: false,
  );

  /// Questions and writing go straight to the assistant; anything that may be an action comes here first.
  static bool worthTrying(String t) {
    final s = t.trim();
    if (s.split(RegExp(r'\s+')).length > 60) return false;
    if (RegExp(r'[\u0900-\u097F\u0C00-\u0C7F]').hasMatch(s)) return true;
    return !_question.hasMatch(s) || Planner.shouldPlan(s);
  }

  static const _system = '''You are the planning brain of Orbive, an Android phone assistant. You get ONE request, usually from speech recognition, in English, Telugu, Hindi or a mix. Work out what the user wants, correcting obvious mis-hearings, and answer with JSON only, on one line. You never see the screen.

If the listed actions and commands can do ALL of it:
{"type":"run","steps":[STEP,...],"say":"short spoken result"}
A STEP is {"app":"KEY","do":"ACTION", plus every argument shown in its brackets} or {"cmd":"COMMAND"}.
Example: "play naatu naatu and make it louder" -> {"type":"run","steps":[{"app":"youtube","do":"search_and_play","query":"naatu naatu"},{"cmd":"volume up"}],"say":"Playing Naatu Naatu."}
Rules: 1 to 8 steps, in order. An app action opens its app by itself, so do not add an open step before it. Use only the actions, argument names and commands below. Do only what was asked. Keep names, titles and message text exactly as the user said them. For a message use draft_message unless the user clearly said to send it. "say" is one short sentence in the reply language, telling what was done.

If it is a question, a chat, writing, research, or needs information from the user's data or the web, or if a needed detail is missing: {"type":"agent"}
If it is an action that needs looking at the screen or something not listed: {"type":"agent","steps":[{"title":"short step","agent":"phone|research|communication|productivity|media|memory","approval":false}, ...]} with approval true for sending, posting, paying or deleting.

Commands:
open <app name> | go back | go home | search <words> | click <label> | type <text> | scroll down | scroll up | scroll down 3 times | select the second | select the last
volume up | volume down | mute | unmute | set volume to 40 percent | turn on bluetooth | turn off wifi | turn on flashlight | turn on do not disturb | turn off auto-rotate | turn on hotspot
answer the call | decline the call | dismiss the popup notification | open the popup notification
read the screen | read my notifications | battery | directions to <place> | search <words> on google
move the cursor left | move the cursor up a bit | move left 10 percent | nudge right | move the cursor to the top right | move the cursor to <button name> | go to <button name> | next button | nearest button | cursor back | show grid | box 14 | click | long press | double tap

App actions (KEY: actions):
''';

  /// "youtube: search(query), skip_ad, ..." for the apps on this phone.
  String catalogue(Set<String> installed) => [
    for (final m in store.maps)
      if (installed.isEmpty || m.packages.any(installed.contains))
        '${m.key}: ${[for (final a in m.actions.values) if (!a.name.endsWith('_pick')) a.args.isEmpty ? a.name : '${a.name}(${a.args.join(',')})'].join(', ')}',
  ].join('\n');

  /// Null when the AI could not be used or answered nonsense. Never throws.
  Future<BrainPlan?> plan(String request, {required String context, Set<String> installed = const {}, String? prefer}) async {
    try {
      await store.ensureLoaded();
      final r = await router.generate(
        messages: [ChatMessage.user('$context\nRequest: $request')],
        systemPrompt: '$_system${catalogue(installed)}',
        prefer: prefer,
      );
      return parse(r.text);
    } catch (_) {
      return null;
    }
  }

  BrainPlan? parse(String reply) {
    final m = RegExp(r'\{.*\}', dotAll: true).firstMatch(reply);
    if (m == null) return null;
    try {
      final j = jsonDecode(m[0]!) as Map<String, dynamic>;
      if (j['type'] != 'run') return BrainPlan(const [], '', Plan.parse(m[0]!));
      final out = <BrainStep>[];
      for (final s in (j['steps'] as List? ?? const [])) {
        final step = s is Map ? _step(s) : null;
        // One step the phone cannot do makes the whole plan unsafe to start.
        if (step == null) return const BrainPlan([], '', null);
        out.add(step);
      }
      if (out.isEmpty || out.length > 8) return const BrainPlan([], '', null);
      return BrainPlan(out, '${j['say'] ?? ''}'.trim(), null);
    } catch (_) {
      return null;
    }
  }

  BrainStep? _step(Map<dynamic, dynamic> s) {
    final cmd = '${s['cmd'] ?? ''}'.trim();
    if (cmd.isNotEmpty) return cmd.length > 160 ? null : BrainStep.command(cmd);
    final m = store.byKey('${s['app'] ?? ''}');
    final a = m?.actions['${s['do'] ?? ''}'];
    if (m == null || a == null) return null;
    final args = <String, dynamic>{
      for (final k in const ['query', 'contact', 'text', 'index', 'fraction', 'nth'])
        if (s[k] != null && '${s[k]}'.trim().isNotEmpty) k: s[k],
    };
    if (a.args.any((k) => k != 'index' && !args.containsKey(k))) return null;
    return BrainStep.app(m.key, a.name, args);
  }
}
