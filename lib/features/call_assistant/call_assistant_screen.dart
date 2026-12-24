import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/language/language.dart';
import '../../app_providers.dart';
import 'call_assistant.dart';

class CallAssistantScreen extends ConsumerWidget {
  const CallAssistantScreen({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, {AiCallRule? rule, int? index}) async {
    final name = TextEditingController(text: rule?.name ?? '');
    final number = TextEditingController(text: rule?.number ?? '');
    final topic = TextEditingController(text: rule?.topic ?? '');
    var lang = rule?.lang ?? AppLang.en;
    var count = rule?.count ?? 1;
    var window = rule?.windowMin ?? 5;
    var delay = rule?.delaySec ?? 3;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(rule == null ? 'Add a number' : 'Edit number'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
              TextField(controller: number, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone number')),
              const SizedBox(height: 12),
              const Text('Speak to this caller in'),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                for (final l in const [AppLang.en, AppLang.te, AppLang.hi])
                  ChoiceChip(label: Text(l.label), selected: lang == l, onSelected: (_) => set(() => lang = l)),
              ]),
              const SizedBox(height: 12),
              TextField(
                controller: topic,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Topic and context for the AI',
                  hintText: 'e.g. This is my mother. I am in a meeting until 5 pm. Ask if it is urgent and take a message.',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              Text('Answer after $count call${count == 1 ? '' : 's'} within $window min'),
              Slider(value: count.toDouble(), min: 1, max: 5, divisions: 4, label: '$count', onChanged: (v) => set(() => count = v.round())),
              Slider(value: window.toDouble(), min: 1, max: 60, divisions: 59, label: '$window min', onChanged: (v) => set(() => window = v.round())),
              Text('Pick up after $delay s of ringing'),
              Slider(value: delay.toDouble(), min: 0, max: 15, divisions: 15, label: '$delay s', onChanged: (v) => set(() => delay = v.round())),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (number.text.replaceAll(RegExp(r'[^0-9]'), '').length < 6) return;
    await ref.read(callAssistantProvider.notifier).upsert(
      AiCallRule(name: name.text.trim(), number: number.text.trim(), lang: lang, topic: topic.text, count: count, windowMin: window, delaySec: delay),
      index: index,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(callAssistantProvider);
    final c = ref.read(callAssistantProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('AI call assistant')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, ref),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add number'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
        SwitchListTile(
          title: const Text('Answer for me'),
          subtitle: const Text('Only the numbers below. A number is answered once it has called as often as you set.'),
          value: s.enabled,
          onChanged: c.setEnabled,
        ),
        const _RouteSwitch(),
        if (s.live != null)
          Card(child: ListTile(leading: const Icon(Icons.call), title: Text('On a call with ${s.live}'), subtitle: Text(s.note))),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'The assistant tells the caller it is an AI, talks in the language you chose, and thinks with your AI provider '
              '(allow "call" data in Providers). Android gives apps no direct access to call audio, so it uses the loudspeaker '
              'and microphone, so on some phones the caller hears it faintly or not at all, and it may not hear them. '
              'For these calls only, it switches the speaker on and raises the volume, then puts the volume back. '
              'No audio is recorded; only a written summary is kept. '
              'Needs the Calls permissions on the Calls screen.',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text('Numbers', style: Theme.of(context).textTheme.titleMedium),
        if (s.rules.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No numbers yet.')),
        for (var i = 0; i < s.rules.length; i++)
          Card(
            child: ListTile(
              title: Text(s.rules[i].name.isEmpty ? s.rules[i].number : '${s.rules[i].name} · ${s.rules[i].number}'),
              subtitle: Text('${s.rules[i].lang.label} · after ${s.rules[i].count} call${s.rules[i].count == 1 ? '' : 's'} in ${s.rules[i].windowMin} min'
                  '${s.rules[i].topic.trim().isEmpty ? '' : '\n${s.rules[i].topic.trim()}'}'),
              isThreeLine: s.rules[i].topic.trim().isNotEmpty,
              onTap: () => _edit(context, ref, rule: s.rules[i], index: i),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => c.remove(i)),
            ),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('Recent calls', style: Theme.of(context).textTheme.titleMedium)),
          if (s.log.isNotEmpty) TextButton(onPressed: c.clearLog, child: const Text('Clear')),
        ]),
        if (s.log.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nothing yet.')),
        for (final l in s.log)
          Card(
            child: ListTile(
              title: Text('${l.name.isEmpty ? l.number : l.name} · ${l.at.toLocal().toString().substring(0, 16)}'),
              subtitle: Text(l.summary),
            ),
          ),
      ]),
    );
  }
}

class _RouteSwitch extends ConsumerStatefulWidget {
  const _RouteSwitch();
  @override
  ConsumerState<_RouteSwitch> createState() => _RouteSwitchState();
}

class _RouteSwitchState extends ConsumerState<_RouteSwitch> {
  bool? _call;
  @override
  void initState() {
    super.initState();
    ref.read(secureStoreProvider).read(voiceRouteKey).then((v) => mounted ? setState(() => _call = v == 'call') : null);
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        title: const Text('Speak on the call audio path'),
        subtitle: const Text('The caller can only hear the assistant through this phone\'s microphone. If they cannot hear it, switch this and test again: phones differ. With a headset or USB audio adapter plugged in, Orbive keeps the call on it instead of the loudspeaker, so a cable can carry the voice.'),
        value: _call ?? false,
        onChanged: (v) async {
          await ref.read(secureStoreProvider).write(voiceRouteKey, v ? 'call' : 'media');
          setState(() => _call = v);
        },
      );
}
