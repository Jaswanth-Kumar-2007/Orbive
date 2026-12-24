import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../../app_state.dart';
import '../../core/storage/conversation_store.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});
  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  String _q = '';

  bool _matches(Conversation c) {
    if (_q.isEmpty) return true;
    final q = _q.toLowerCase();
    if (c.title.toLowerCase().contains(q)) return true;
    return c.items.any(
      (i) => i.toJson().values.any(
        (v) => v is String && v.toLowerCase().contains(q),
      ),
    );
  }

  Future<void> _rename(Conversation c) async {
    final ctl = TextEditingController(text: c.title);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: ctl, autofocus: true, maxLength: 60),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    c.title = name;
    await (await ref.read(conversationRepoProvider.future)).save(c);
    ref.invalidate(conversationListProvider);
  }

  Future<void> _deleteAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete all history?'),
        content: const Text(
          'This removes every saved conversation from this phone. It cannot be undone.',
        ),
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
    if (ok != true) return;
    await (await ref.read(conversationRepoProvider.future)).deleteAll();
    ref.invalidate(conversationListProvider);
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(conversationListProvider);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('HISTORY'),
        actions: [
          IconButton(
            tooltip: 'Delete all',
            onPressed: _deleteAll,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _q = v.trim()),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search conversations',
              ),
            ),
          ),
          Expanded(
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  Center(child: Text('Could not load history: $e')),
              data: (all) {
                final items = all.where(_matches).toList();
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      all.isEmpty
                          ? 'No saved conversations yet.'
                          : 'Nothing matches.',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final c = items[i];
                    return Dismissible(
                      key: ValueKey(c.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: cs.errorContainer,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete_outline),
                      ),
                      onDismissed: (_) async {
                        await (await ref.read(
                          conversationRepoProvider.future,
                        )).delete(c.id);
                        ref.invalidate(conversationListProvider);
                      },
                      child: ListTile(
                        title: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_when(c.updatedAt)} · ${c.items.length} items',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _rename(c),
                        ),
                        onTap: () {
                          ref.read(terminalProvider.notifier).open(c);
                          context.go('/terminal');
                        },
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _when(DateTime d) {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final hm = '${two(d.hour)}:${two(d.minute)}';
    return (d.year == n.year && d.month == n.month && d.day == n.day)
        ? 'Today $hm'
        : '${two(d.day)}/${two(d.month)}/${d.year} $hm';
  }
}
