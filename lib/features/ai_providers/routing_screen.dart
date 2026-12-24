import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../app_state.dart';
import '../../core/agent/task_kind.dart';

/// Choose which provider answers each kind of request first. Unavailable or
/// failing providers still fall back along the normal priority order, and the
/// data-sharing rules always apply.
class RoutingScreen extends ConsumerWidget {
  const RoutingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(providerBookProvider).value;
    final prefs = ref.watch(prefsProvider).value ?? const Prefs();
    final cs = Theme.of(context).colorScheme;
    final usable = book == null
        ? const []
        : book.configs.where(book.isUsable).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('MODEL ROUTING')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Pick the provider (and its configured model) that should try each kind of request first. "Automatic" uses your priority order. If the chosen provider fails, Orbive falls back down the list as usual.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Text(
            'Commands the app handles itself (open app, settings, battery…) never use AI at all.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          if (usable.isEmpty)
            const Text('Add and enable a provider with a key first.'),
          for (final k in TaskKind.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: DropdownButtonFormField<String>(
                initialValue: usable.any((c) => c.id == prefs.routes[k.name])
                    ? prefs.routes[k.name]
                    : '',
                decoration: InputDecoration(
                  labelText: k.label,
                  helperText: k.hint,
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Automatic (priority order)'),
                  ),
                  for (final c in usable)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(
                        '${c.displayName} · ${c.model}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: usable.isEmpty
                    ? null
                    : (v) {
                        final r = {...prefs.routes};
                        if (v == null || v.isEmpty) {
                          r.remove(k.name);
                        } else {
                          r[k.name] = v;
                        }
                        ref
                            .read(prefsProvider.notifier)
                            .save(prefs.copy(routes: r));
                      },
              ),
            ),
        ],
      ),
    );
  }
}
