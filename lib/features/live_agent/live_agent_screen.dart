import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/agent/agent_session.dart';
import '../../shared/widgets/orb.dart';
import '../command_terminal/term_items.dart';
import '../command_terminal/voice_controller.dart';
import 'screen_share.dart';

/// Watch the agent work, and steer it: pause, take over, redirect by voice or
/// text, or stop. Everything here goes through the same pipeline as the
/// terminal; nothing runs that would not run from there.
class LiveAgentScreen extends ConsumerStatefulWidget {
  const LiveAgentScreen({super.key});
  @override
  ConsumerState<LiveAgentScreen> createState() => _S();
}

class _S extends ConsumerState<LiveAgentScreen> {
  final _ctl = TextEditingController();
  final _scroll = ScrollController();
  bool _voiceMode = false;

  @override
  void dispose() {
    _ctl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final t = _ctl.text.trim();
    if (t.isEmpty) return;
    _ctl.clear();
    ref.read(terminalProvider.notifier).send(t);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(agentSessionProvider);
    final term = ref.watch(terminalProvider);
    final voice = ref.watch(voiceProvider);
    final n = ref.read(terminalProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    ref.listen(agentSessionProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients)
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
      });
    });
    final share = ref.watch(screenShareProvider);
    final paused = s.phase == AgentPhase.paused;
    final lastUser = term.items.whereType<UserItem>().lastOrNull?.text;
    final lastReply = term.items.whereType<AssistantItem>().lastOrNull;
    final mode = voice.listening
        ? OrbMode.listening
        : (s.active && !paused ? OrbMode.working : OrbMode.idle);
    return Scaffold(
      appBar: AppBar(
        title: const Text('LIVE AGENT'),
        actions: [
          IconButton(
            tooltip: _voiceMode ? 'Switch to typing' : 'Switch to voice',
            icon: Icon(_voiceMode ? Icons.keyboard : Icons.mic_none),
            onPressed: () => setState(() => _voiceMode = !_voiceMode),
          ),
        ],
      ),
      body: Column(
        children: [
          _SessionBar(share: share, live: voice.live),
          const SizedBox(height: 4),
          Orb(
            size: 120,
            mode: mode,
            level: voice.level,
            onTap: () => ref.read(voiceProvider.notifier).toggle(),
          ),
          const SizedBox(height: 10),
          Text(
            voice.listening
                ? (voice.partial.isEmpty ? 'Listening…' : voice.partial)
                : s.label,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          if (voice.live && (voice.heard.isNotEmpty || lastUser != null))
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Text(
                'You: ${voice.heard.isNotEmpty ? voice.heard : lastUser}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
          if (lastReply != null && (voice.live || share))
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Text(
                lastReply.text,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
              ),
            ),
          if (s.task.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Text(
                s.task,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              children: [
                if (s.skill != null)
                  Chip(
                    avatar: const Icon(Icons.extension, size: 16),
                    label: Text(s.skill!),
                  ),
                if (s.tool != null)
                  Chip(
                    avatar: const Icon(Icons.build_outlined, size: 16),
                    label: Text(s.tool!),
                  ),
                if (s.steps > 0) Chip(label: Text('${s.steps} actions')),
              ],
            ),
          ),
          if (paused)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: const Row(
                children: [
                  Icon(Icons.pan_tool_outlined),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'You have control. The agent will not touch anything until you press Resume.',
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 24),
          Expanded(
            child: s.events.isEmpty
                ? Center(
                    child: Text(
                      'Nothing running. Type or say a command below.',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: s.events.length,
                    itemBuilder: (_, i) => _EventTile(s.events[i]),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FilledButton.tonalIcon(
                  onPressed: term.busy ? (paused ? n.resume : n.pause) : null,
                  icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  label: Text(paused ? 'Resume' : 'Pause'),
                ),
                FilledButton.tonalIcon(
                  onPressed: term.busy
                      ? () {
                          if (!paused) n.pause();
                        }
                      : null,
                  icon: const Icon(Icons.pan_tool_outlined),
                  label: const Text('Take over'),
                ),
                FilledButton.icon(
                  onPressed: term.busy ? n.stop : null,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop'),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: _voiceMode
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 16,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(28),
                            ),
                            child: Text(
                              voice.listening
                                  ? 'Listening… tap the orb to stop'
                                  : 'Tap the orb to talk. Speaking while it works redirects it.',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                          )
                        : TextField(
                            controller: _ctl,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              hintText: term.busy
                                  ? 'Redirect the agent…'
                                  : 'Give a command…',
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 14,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  if (!_voiceMode)
                    IconButton.filled(
                      onPressed: _send,
                      icon: const Icon(Icons.arrow_upward),
                    )
                  else
                    Orb(
                      size: 52,
                      mode: mode,
                      level: voice.level,
                      onTap: () => ref.read(voiceProvider.notifier).toggle(),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Start/stop the live conversation and screen sharing, and see their state.
class _SessionBar extends ConsumerWidget {
  const _SessionBar({required this.share, required this.live});
  final bool share;
  final bool live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final voice = ref.read(voiceProvider.notifier);
    final screen = ref.read(screenShareProvider.notifier);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: FilterChip(
              avatar: Icon(live ? Icons.mic : Icons.mic_off, size: 18),
              label: Text(live ? 'Voice on' : 'Voice off'),
              selected: live,
              onSelected: (v) => voice.setLive(v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilterChip(
              avatar: Icon(
                share ? Icons.visibility : Icons.visibility_off,
                size: 18,
              ),
              label: Text(share ? 'Screen shared' : 'Screen off'),
              selected: share,
              onSelected: (v) => v ? screen.start() : screen.stop(),
            ),
          ),
          IconButton(
            tooltip: 'End session',
            icon: const Icon(Icons.power_settings_new),
            onPressed: (live || share)
                ? () async {
                    await voice.setLive(false);
                    await screen.stop();
                    ref.read(terminalProvider.notifier).stop();
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile(this.e);
  final AgentBusEvent e;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, text, color) = switch (e.kind) {
      AgentEventKind.started => (
        Icons.flag_outlined,
        'Started: ${e.detail}',
        null,
      ),
      AgentEventKind.thinking => (Icons.psychology_outlined, 'Thinking', null),
      AgentEventKind.skillSelected => (
        Icons.extension,
        'Using skill ${e.skill}',
        null,
      ),
      AgentEventKind.toolInvoked => (
        Icons.build_outlined,
        'Running ${e.tool}',
        null,
      ),
      AgentEventKind.approvalRequired => (
        Icons.verified_user_outlined,
        e.detail == 'waiting'
            ? 'Waiting for your approval: ${e.tool}'
            : 'Approval answered: ${e.tool}',
        null,
      ),
      AgentEventKind.toolCompleted => (
        e.ok == true ? Icons.check_circle_outline : Icons.error_outline,
        '${e.tool}: ${e.ok == true ? 'done' : e.detail}',
        e.ok == true ? null : cs.error,
      ),
      AgentEventKind.paused => (Icons.pause_circle_outline, 'Paused', null),
      AgentEventKind.resumed => (Icons.play_circle_outline, 'Resumed', null),
      AgentEventKind.cancelled => (
        Icons.stop_circle_outlined,
        'Stopped',
        cs.error,
      ),
      AgentEventKind.completed => (Icons.task_alt, 'Finished', null),
      AgentEventKind.failed => (
        Icons.error_outline,
        'Failed: ${e.detail}',
        cs.error,
      ),
      AgentEventKind.planned => (Icons.checklist, '${e.detail}', null),
      AgentEventKind.steered => (
        Icons.alt_route,
        'You redirected: ${e.detail}',
        null,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: color)),
          ),
          Text(
            '${e.time.hour.toString().padLeft(2, '0')}:${e.time.minute.toString().padLeft(2, '0')}:${e.time.second.toString().padLeft(2, '0')}',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
