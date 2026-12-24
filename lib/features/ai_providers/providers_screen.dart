import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../../core/providers/ai_provider.dart';
import '../../core/providers/provider_config.dart';
import 'provider_edit_screen.dart';

class ProvidersScreen extends ConsumerWidget {
  const ProvidersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookAsync = ref.watch(providerBookProvider);
    final health = ref.watch(providerHealthProvider);
    final cs = Theme.of(context).colorScheme;

    Future<void> add(ProviderKind k) async {
      final id = await ref.read(providerBookProvider.notifier).add(k);
      if (context.mounted)
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ProviderEditScreen(providerId: id),
          ),
        );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('PROVIDERS'),
        actions: [
          IconButton(
            tooltip: 'Model routing',
            icon: const Icon(Icons.alt_route),
            onPressed: () => context.push('/routing'),
          ),
          PopupMenuButton<ProviderKind>(
            tooltip: 'Add provider',
            icon: const Icon(Icons.add),
            onSelected: add,
            itemBuilder: (_) => [
              for (final k in ProviderKind.values)
                PopupMenuItem(value: k, child: Text(providerSpecs[k]!.label)),
            ],
          ),
        ],
      ),
      body: bookAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load providers: $e')),
        data: (book) {
          if (book.configs.isEmpty) return _Empty(onAdd: add);
          return ReorderableListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            onReorder: (o, n) =>
                ref.read(providerBookProvider.notifier).reorder(o, n),
            header: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Drag to set priority. #1 is the primary provider; the rest are tried in order if it fails. Private data is never sent to a fallback unless you allow it for that provider.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
            footer: _Usage(book: book, health: health),
            children: [
              for (final (i, c) in book.configs.indexed)
                Padding(
                  key: ValueKey(c.id),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ProviderEditScreen(providerId: c.id),
                        ),
                      ),
                      leading: CircleAvatar(
                        backgroundColor: i == 0
                            ? cs.primary
                            : cs.surfaceContainerHighest,
                        foregroundColor: i == 0 ? cs.onPrimary : cs.onSurface,
                        child: Text('${i + 1}'),
                      ),
                      title: Text(c.displayName),
                      subtitle: Text(
                        '${c.model.isEmpty ? 'no model' : c.model}\n${_status(book, c, health.of(c.id))}',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                      isThreeLine: true,
                      trailing: Switch(
                        value: c.enabled,
                        onChanged: (v) => ref
                            .read(providerBookProvider.notifier)
                            .saveConfig(c.copyWith(enabled: v)),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static String _status(ProviderBook book, ProviderConfig c, ProviderStats s) {
    if (!c.enabled) return 'Disabled';
    if (!book.isUsable(c)) return 'No API key';
    if (s.healthy == false)
      return switch (s.lastFailureKind) {
        AiFailureKind.auth => 'Key rejected',
        AiFailureKind.rateLimit => 'Rate limited',
        AiFailureKind.quota => 'Quota exhausted',
        AiFailureKind.timeout => 'Timed out',
        AiFailureKind.network => 'Network error',
        _ => 'Last request failed',
      };
    if (s.healthy == true) return 'Working';
    return 'Key saved - not tested yet';
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});
  final void Function(ProviderKind) onAdd;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.hub_outlined, size: 48),
          const SizedBox(height: 12),
          Text(
            'Add an AI provider',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Bring your own API key. Keys stay on this phone, encrypted with the Android Keystore.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final k in ProviderKind.values)
                ActionChip(
                  label: Text(providerSpecs[k]!.label),
                  onPressed: () => onAdd(k),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Usage extends ConsumerWidget {
  const _Usage({required this.book, required this.health});
  final ProviderBook book;
  final HealthState health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(color: cs.onSurfaceVariant, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Usage this session',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const Spacer(),
                  if (health.history.isNotEmpty)
                    TextButton(
                      onPressed: () =>
                          ref.read(providerHealthProvider.notifier).clear(),
                      child: const Text('Clear'),
                    ),
                ],
              ),
              if (health.stats.isEmpty) Text('No requests yet.', style: small),
              for (final c in book.configs)
                if (health.stats.containsKey(c.id))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '${c.displayName}: ${health.of(c.id).requests} requests, ${health.of(c.id).failures} failed, ${health.of(c.id).fallbacks} fallbacks, ${health.of(c.id).inputTokens + health.of(c.id).outputTokens} tokens',
                    ),
                  ),
              const SizedBox(height: 8),
              Text(
                'Token counts are what each provider reports. Cost is not estimated (no live pricing data). Stats reset when the app restarts.',
                style: small,
              ),
              if (health.history.any((e) => !e.success)) ...[
                const Divider(height: 24),
                Text(
                  'Recent failures',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final e in health.history.where((e) => !e.success).take(8))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '${_t(e.at)}  ${e.providerName}: ${e.failure?.name}${e.fellBack ? ' → fell back' : ''}',
                      style: small,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _t(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';
}
