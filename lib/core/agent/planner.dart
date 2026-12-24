import 'dart:convert';

import '../providers/ai_provider.dart';
import '../providers/provider_router.dart';
import 'task_kind.dart';

/// Specialist roles. They are not separate model loops: each is a lens (a
/// persona line plus the skills it leans on) that the single agent engine
/// applies to the plan step it is working on.
enum Specialist {
  phone(
    'Phone',
    'operates apps and the screen: open apps, tap, type, scroll, seek, take and manage photos',
    [
      'phone-control',
      'accessibility-control',
      'app-control',
      'food-delivery',
      'device-reflex',
      'live-screen',
      'device-settings',
    ],
  ),
  research(
    'Research',
    'searches the web, reads pages, compares sources and cites them',
    ['research', 'browser'],
  ),
  communication(
    'Communication',
    'reads notifications and mail, summarises, prepares (never sends without approval) messages',
    ['communication', 'notification-management', 'summaries'],
  ),
  productivity(
    'Productivity',
    'calendar, reminders, tasks, scheduling and files',
    ['calendar-manager', 'calendar', 'reminders', 'files'],
  ),
  media('Media', 'music and video: Spotify, YouTube, playback controls, Maps', [
    'media-control',
    'app-control',
    'device-reflex',
    'live-screen',
  ]),
  memory('Memory', 'remembers and recalls what the user approved', ['memory']),
  security(
    'Security',
    'checks that a step is allowed; destructive, sending, paying and deleting steps need the user\'s approval',
    [],
  );

  const Specialist(this.label, this.role, this.skills);
  final String label;
  final String role;
  final List<String> skills;

  static Specialist? parse(Object? v) {
    final s = '$v'.toLowerCase().trim();
    for (final e in Specialist.values) {
      if (e.name == s || e.label.toLowerCase() == s) return e;
    }
    return null;
  }
}

class PlanStep {
  const PlanStep(this.title, this.agent, {this.needsApproval = false});
  final String title;
  final Specialist agent;
  final bool needsApproval;
}

class Plan {
  const Plan(this.steps);
  final List<PlanStep> steps;

  /// Shown to the user before the work starts.
  String toDisplay() =>
      'Plan:\n${[for (var i = 0; i < steps.length; i++) '${i + 1}. ${steps[i].title}  (${steps[i].agent.label}${steps[i].needsApproval ? ', asks you first' : ''})'].join('\n')}';

  /// Given to the engine with the request. The model may adapt the plan if the
  /// screen or the user changes things; it must not skip approvals.
  String toPrompt() {
    final used = {for (final s in steps) s.agent};
    return '''[Plan for this request. Follow it in order, skip steps that are already done, and revise it if the situation or the user changes. Do not repeat finished steps.]
${[for (var i = 0; i < steps.length; i++) '${i + 1}. [${steps[i].agent.label}] ${steps[i].title}${steps[i].needsApproval ? ' (needs the user\'s approval first)' : ''}'].join('\n')}
Specialist roles:
${[for (final a in used) '- ${a.label}: ${a.role}'].join('\n')}
Steps marked as needing approval must not be done until the user has agreed through the confirmation prompt.''';
  }

  static Plan? parse(String reply) {
    final m = RegExp(r'\{.*\}', dotAll: true).firstMatch(reply);
    if (m == null) return null;
    try {
      final j = jsonDecode(m[0]!) as Map<String, dynamic>;
      final steps = <PlanStep>[];
      for (final s in (j['steps'] as List? ?? const [])) {
        if (s is! Map) continue;
        final title = '${s['title'] ?? ''}'.trim();
        if (title.isEmpty) continue;
        steps.add(
          PlanStep(
            title.length > 120 ? title.substring(0, 120) : title,
            Specialist.parse(s['agent']) ?? Specialist.phone,
            needsApproval: s['approval'] == true,
          ),
        );
      }
      if (steps.length < 2) return null; // one step needs no plan
      return Plan(steps.take(10).toList());
    } catch (_) {
      return null;
    }
  }
}

/// Makes a short plan for requests that span several steps or apps.
class Planner {
  Planner(this.router);
  final ProviderRouter router;

  static const _groups = <String, String>{
    'media': r'\b(youtube|spotify|music|song|video|play|playlist)\b',
    'phone':
        r'\b(open|camera|photo|picture|gallery|settings|wifi|bluetooth|scroll|tap|click)\b',
    'comms': r'\b(mail|email|gmail|message|whatsapp|notification|reply)\b',
    'productivity':
        r'\b(calendar|event|remind|reminder|meeting|schedule|file|folder)\b',
    'research': r'\b(search|research|compare|news|look up|find out)\b',
    'maps': r'\b(maps|route|directions|navigate)\b',
  };

  /// Complex enough to be worth one planning call.
  static bool shouldPlan(String text) {
    final t = text.toLowerCase();
    if (classifyTask(t) == TaskKind.planning) return true;
    final words = t.split(RegExp(r'\s+')).length;
    final hit = _groups.values.where((p) => RegExp(p).hasMatch(t)).length;
    return words >= 8 && hit >= 2;
  }

  static String get _system =>
      '''You are the planner for Orbive, an Android phone assistant. Break the request into 2 to 8 short, concrete steps. Reply with JSON only:
{"steps":[{"title":"...","agent":"phone|research|communication|productivity|media|memory|security","approval":false}]}
Agents: ${Specialist.values.map((s) => '${s.name} (${s.role})').join('; ')}.
Set "approval": true for any step that deletes, sends, pays, posts or changes something hard to undo. Do not add steps the user did not ask for. No prose.''';

  Future<Plan?> plan(String request, {String? prefer}) async {
    try {
      final r = await router.generate(
        messages: [ChatMessage.user(request)],
        systemPrompt: _system,
        prefer: prefer,
      );
      return Plan.parse(r.text);
    } on AiException {
      return null; // planning is optional: fall back to acting without a plan
    }
  }
}
