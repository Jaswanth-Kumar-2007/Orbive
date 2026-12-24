import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_state.dart';
import '../../core/memory/memory_store.dart';

class MemoryScreen extends ConsumerStatefulWidget {
  const MemoryScreen({super.key});
  @override
  ConsumerState<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends ConsumerState<MemoryScreen> {
  final _ctl = TextEditingController();
  String? _error;
  MemoryCategory _cat = MemoryCategory.preference;

  Future<void> _add() async {
    final err = await ref
        .read(memoryProvider.notifier)
        .add(_ctl.text, category: _cat);
    setState(() => _error = err);
    if (err == null) _ctl.clear();
  }

  Future<void> _edit(MemoryEntry e) async {
    final c = TextEditingController(text: e.text);
    var cat = e.category;
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Edit memory'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: c,
                maxLength: 300,
                maxLines: 3,
                decoration: InputDecoration(errorText: err),
              ),
              DropdownButton<MemoryCategory>(
                value: cat,
                isExpanded: true,
                items: [
                  for (final m in MemoryCategory.values)
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (v) => set(() => cat = v ?? cat),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final r = await ref
                    .read(memoryProvider.notifier)
                    .edit(e.text, c.text, category: cat);
                if (r == null) {
                  if (ctx.mounted) Navigator.pop(ctx);
                } else {
                  set(() => err = r);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mem = ref.watch(memoryProvider).value ?? const <MemoryEntry>[];
    final prefs = ref.watch(prefsProvider).value ?? const Prefs();
    final cs = Theme.of(context).colorScheme;
    final p = ref.read(prefsProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: const Text('MEMORY'),
        actions: [
          if (mem.isNotEmpty)
            IconButton(
              tooltip: 'Forget everything',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Forget everything?'),
                    content: Text('Deletes all ${mem.length} memories.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Delete all'),
                      ),
                    ],
                  ),
                );
                if (ok == true) ref.read(memoryProvider.notifier).clear();
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Let the AI see my memory'),
            subtitle: const Text(
              'Memories are added to AI requests so it can personalise answers. They go to whichever provider answers. Turn individual categories off below.',
            ),
            value: prefs.useMemory,
            onChanged: (v) => p.save(prefs.copy(useMemory: v)),
          ),
          Row(
            children: [
              const Text('Forget memories older than'),
              const SizedBox(width: 12),
              DropdownButton<int>(
                value: const [0, 7, 30, 90, 365].contains(prefs.memoryDays)
                    ? prefs.memoryDays
                    : 0,
                items: const [
                  DropdownMenuItem(value: 0, child: Text('never')),
                  DropdownMenuItem(value: 7, child: Text('7 days')),
                  DropdownMenuItem(value: 30, child: Text('30 days')),
                  DropdownMenuItem(value: 90, child: Text('90 days')),
                  DropdownMenuItem(value: 365, child: Text('1 year')),
                ],
                onChanged: (v) => p.save(prefs.copy(memoryDays: v ?? 0)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _ctl,
            maxLength: 300,
            decoration: InputDecoration(
              hintText: 'e.g. My sister is Asha',
              errorText: _error,
              suffixIcon: IconButton(
                icon: const Icon(Icons.add),
                onPressed: _add,
              ),
            ),
            onSubmitted: (_) => _add(),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final c in MemoryCategory.values)
                ChoiceChip(
                  label: Text(c.label),
                  selected: _cat == c,
                  onSelected: (_) => setState(() => _cat = c),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Only things you add (or ask Orbive to "remember") are stored, on this phone. Passwords, keys and card numbers are refused. Orbive never records your screen or messages into memory on its own.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          if (mem.isEmpty)
            Text(
              'Nothing remembered yet.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          for (final c in MemoryCategory.values)
            if (mem.any((e) => e.category == c)) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      c.label,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    prefs.memoryOff.contains(c.name)
                        ? 'hidden from AI'
                        : 'AI can see',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                  Switch(
                    value: !prefs.memoryOff.contains(c.name),
                    onChanged: (v) {
                      final off = {...prefs.memoryOff};
                      v ? off.remove(c.name) : off.add(c.name);
                      p.save(prefs.copy(memoryOff: off));
                    },
                  ),
                  IconButton(
                    tooltip: 'Clear ${c.label}',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () =>
                        ref.read(memoryProvider.notifier).clearCategory(c),
                  ),
                ],
              ),
              for (final e in mem.where((e) => e.category == c))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.text),
                  onTap: () => _edit(e),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        ref.read(memoryProvider.notifier).remove(e.text),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}
