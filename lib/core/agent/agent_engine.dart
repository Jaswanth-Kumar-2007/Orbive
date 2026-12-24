import 'dart:async';

import 'package:flutter/foundation.dart';

import '../execution/tool.dart';
import '../providers/ai_provider.dart';
import '../providers/provider_router.dart';
import '../security/privacy_shield.dart';
import '../providers/streaming.dart';
import '../security/tool_guard.dart';
import '../security/tool_registry.dart';
import '../../skills/registry/skill_registry.dart';

sealed class AgentEvent {
  const AgentEvent();
}

class ToolStarted extends AgentEvent {
  const ToolStarted(this.tool, this.args);
  final String tool;
  final Map<String, dynamic> args;
}

class ToolFinished extends AgentEvent {
  const ToolFinished(this.tool, this.result);
  final String tool;
  final ToolResult result;
}

class AgentFinal extends AgentEvent {
  const AgentFinal(this.text);
  final String text;
}

class AgentFailed extends AgentEvent {
  const AgentFailed(this.message);
  final String message;
}

/// Live text from the model while it is still writing.
class AgentTextDelta extends AgentEvent {
  const AgentTextDelta(this.text);
  final String text;
}

/// An attempt was restarted (retry or fallback): drop the partial text.
class AgentTextReset extends AgentEvent {
  const AgentTextReset();
}

class AgentCancelled extends AgentEvent {
  const AgentCancelled();
}

class CancelToken {
  bool _cancelled = false;
  final _done = Completer<void>();
  bool get isCancelled => _cancelled;

  /// Completes when [cancel] is called (lets a network stream abort at once).
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    _cancelled = true;
    if (!_done.isCompleted) _done.complete();
    resume(); // never leave a stopped run waiting at a pause point
  }

  // ---- pause / resume (the agent stops at the next safe point) ----
  Completer<void>? _gate;
  bool get isPaused => _gate != null && !_gate!.isCompleted;
  void pause() {
    if (!_cancelled && !isPaused) _gate = Completer<void>();
  }

  void resume() {
    if (_gate != null && !_gate!.isCompleted) _gate!.complete();
  }

  Future<void> waitIfPaused() => isPaused ? _gate!.future : Future.value();
}

/// A run that was stopped can leave a model turn with tool calls that never
/// got results, which providers reject. Close them with a "cancelled" result.
void repairSession(List<ChatMessage> session) {
  final i = session.lastIndexWhere(
    (m) => m.role == ChatRole.model && m.toolCalls.isNotEmpty,
  );
  if (i < 0) return;
  final calls = session[i].toolCalls;
  final answered = session
      .skip(i + 1)
      .where((m) => m.role == ChatRole.tool)
      .length;
  for (var k = answered; k < calls.length; k++) {
    session.add(
      ChatMessage.tool(calls[k].name, const {
        'ok': false,
        'error': 'cancelled',
        'message': 'Stopped by the user before this ran.',
      }, toolCallId: calls[k].id),
    );
  }
}

/// Asked before running a medium/high sensitivity tool.
typedef ConfirmHandler =
    Future<bool> Function(ToolDefinition tool, Map<String, dynamic> args);

/// The brain: LLM <-> tools loop. It knows nothing about Android; it only sees
/// the tools that enabled skills expose through the allowlist.
class AgentEngine {
  AgentEngine({
    required this.router,
    required this.tools,
    required this.skills,
    required this.confirm,
    this.memory,
    this.route,
    this.maxSteps = 30,
    ToolGuard? guard,
    this.source = 'ai',
  }) : guard = guard ?? ToolGuard();

  final ToolGuard guard;
  final String source;

  final ProviderRouter router;
  final ToolRegistry tools;
  final SkillRegistry skills;
  final ConfirmHandler confirm;

  /// User-approved memory notes injected into the system prompt (empty = none).
  final String Function()? memory;

  /// Task routing: which provider should answer this request first (null = priority order).
  final String? Function(String userText)? route;

  /// Personal-data classes now present in this conversation. Only providers
  /// the user allowed for ALL of them may be used from here on.
  final Set<DataClass> _sessionData = {};
  void resetSessionData() => _sessionData.clear();
  final int maxSteps;

  static const _base =
      'You are Orbive, a personal assistant running on the user\'s Android phone. '
      'Use the provided tools to act on the phone. Only report that something was done when the '
      'tool result has ok=true; if a tool fails, say so plainly. Never invent package names or '
      'tool results. Keep replies short. '
      'When the user wants something done INSIDE a popular app (YouTube, Chrome, WhatsApp, Camera, '
      'Instagram, Spotify, Gmail), call app_do first: it has a stored map of that app\'s buttons and '
      'does whole jobs in one call (see app_actions). For any other app, or if app_do reports a failure, '
      'open the app with app_open and operate it with the ui_* tools: ui_observe, ui_tap_element, '
      'ui_click, ui_type, ui_submit, ui_tap_at, ui_swipe. Do not replace that '
      'with web_search or spotify_search, which only open a page. Keep going, one action at a time and '
      'checking the screen after each, until every step the user asked for is finished; never stop after '
      'the first step.';

  /// [session] holds conversation context across turns and is appended to.
  static const _speechNote =
      'The user often speaks, so the text can be misheard by the phone. Read it by sound and by what a phone user would mean, not letter by letter: "karsar", "kursor" or "curser" is "cursor"; "orbit" or "orb if" is "Orbive"; app names may be misspelled ("flip cart" is Flipkart, "what\'s up" can be WhatsApp). Use the app that is in front, and the last thing asked, to pick the most likely meaning. If two meanings are about equally likely and one of them sends, posts, pays or deletes, ask once; otherwise act on the most likely one.';

  Stream<AgentEvent> run(
    String userText,
    List<ChatMessage> session,
    CancelToken cancel,
  ) async* {
    try {
      yield* _loop(userText, session, cancel);
    } catch (e, st) {
      // Never leave the UI spinning: any unexpected error becomes a visible failure.
      debugPrint('AgentEngine error: $e\n$st');
      yield AgentFailed('Unexpected error: $e');
    }
  }

  Stream<AgentEvent> _loop(
    String userText,
    List<ChatMessage> session,
    CancelToken cancel,
  ) async* {
    repairSession(session);
    session.add(ChatMessage.user(userText));
    final active = skills.activeToolIds;
    final specs = [
      for (final id in active)
        if (tools.lookup(id) case final t?)
          ToolSpec(t.id, t.description, t.parameters),
    ];
    final mem = memory?.call() ?? '';
    final now = DateTime.now();
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final clock =
        'Current local date and time: ${now.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} (${days[now.weekday - 1]}, UTC${now.timeZoneOffset.isNegative ? '-' : '+'}${now.timeZoneOffset.inHours.abs().toString().padLeft(2, '0')}:${(now.timeZoneOffset.inMinutes.abs() % 60).toString().padLeft(2, '0')}). Use it to resolve "today", "tomorrow" and times.';
    final prompt =
        '$_base\n$clock\n$_speechNote\n\n${skills.activeInstructions}${mem.isEmpty ? '' : '\n\nThings the user asked you to remember:\n$mem'}';

    var rateRetries = 0;
    for (var step = 0; step < maxSteps; step++) {
      await cancel.waitIfPaused();
      if (cancel.isCancelled) {
        yield const AgentCancelled();
        return;
      }
      final AiResponse resp;
      final live = StreamController<AgentEvent>();
      final pending = router
          .generate(
            messages: session,
            systemPrompt: prompt,
            tools: specs,
            dataClasses: {..._sessionData},
            prefer: route?.call(userText),
            stream: AiStreamListener(
              onText: (t) => live.add(AgentTextDelta(t)),
              onReset: () => live.add(const AgentTextReset()),
              cancel: cancel.whenCancelled,
            ),
          )
          .timeout(
            const Duration(seconds: 90),
            onTimeout: () => throw AiException(
              AiFailureKind.timeout,
              'No answer within 90 seconds.',
            ),
          );
      pending.then<void>((_) {}, onError: (_) {}).whenComplete(live.close);
      yield* live.stream;
      try {
        resp = await pending;
      } on AiException catch (e) {
        if (cancel.isCancelled) {
          yield const AgentCancelled();
          return;
        }
        if (e.kind == AiFailureKind.rateLimit && rateRetries < 3) {
          // Per-minute quotas clear quickly: wait and retry the same step instead of giving up.
          rateRetries++;
          await Future<void>.delayed(Duration(seconds: 10 + 8 * rateRetries));
          step--;
          continue;
        }
        yield AgentFailed(_describe(e));
        return;
      }
      if (cancel.isCancelled) {
        yield const AgentCancelled();
        return;
      }
      // Guarantee every call has an id so providers that pair results by id work.
      final calls = [
        for (final (i, c) in resp.toolCalls.indexed)
          c.id == null ? ToolCall(c.name, c.args, id: 'call_${step}_$i') : c,
      ];
      session.add(
        ChatMessage.model(
          resp.text,
          toolCalls: calls,
          raw: resp.raw,
          rawFrom: resp.rawFrom,
        ),
      );
      if (calls.isEmpty) {
        yield AgentFinal(resp.text.isEmpty ? 'Done.' : resp.text);
        return;
      }
      for (final call in calls) {
        await cancel.waitIfPaused();
        if (cancel.isCancelled) {
          yield const AgentCancelled();
          return;
        }
        yield ToolStarted(call.name, call.args);
        final result = await _execute(call, active);
        if (result.ok) {
          final dc = tools.lookup(call.name)?.dataClass;
          if (dc != null) _sessionData.add(dc);
        }
        yield ToolFinished(call.name, result);
        session.add(
          ChatMessage.tool(call.name, result.toJson(), toolCallId: call.id),
        );
        if (cancel.isCancelled) {
          yield const AgentCancelled();
          return;
        }
      }
    }
    yield const AgentFailed('Stopped: too many steps without finishing.');
  }

  Future<ToolResult> _execute(ToolCall call, Set<String> active) async {
    // Layer 1: allowlist + skill must be enabled.
    final tool = tools.lookup(call.name);
    if (tool == null || !active.contains(call.name)) {
      return ToolResult.failure(
        'tool_not_allowed',
        'Tool "${call.name}" is not available.',
      );
    }
    // Layer 2: argument validation.
    for (final p in tool.requiredParams) {
      final v = call.args[p];
      if (v == null || v.toString().trim().isEmpty) {
        return ToolResult.failure(
          'invalid_arguments',
          'Missing required argument "$p".',
        );
      }
    }
    // Layers 3+: capability, rate limit, duplicate guard, confirmation, timeout/retry, audit.
    // Placeholders the AI saw (⟦phone1⟧) become the real number only here, on this phone.
    final args = (PrivacyShield.instance.restoreJson(call.args) as Map).cast<String, dynamic>();
    return guard.run(tool, args, source: source, confirm: confirm);
  }

  String _describe(AiException e) => switch (e.kind) {
    AiFailureKind.auth => 'The API key was rejected. Check it in Providers.',
    AiFailureKind.rateLimit =>
      'Rate limited by the AI provider. Try again shortly.',
    AiFailureKind.quota => 'The AI provider quota is exhausted.',
    AiFailureKind.timeout => 'The AI provider timed out.',
    AiFailureKind.network => 'No network connection.',
    _ => 'AI error: ${e.message}',
  };
}
