import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../../core/security/tool_guard.dart';
import '../../skills/registry/skill_registry.dart';

class SkillDetailScreen extends ConsumerWidget {
  const SkillDetailScreen({super.key, required this.name});
  final String name;

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    InstalledSkill s,
    bool on,
  ) async {
    final c = ref.read(skillControllerProvider);
    if (on && !s.builtIn) {
      // A user-installed skill gains access only after the user reviews its tools.
      final tools = ref.read(toolRegistryProvider);
      final lines = [
        for (final t in s.skill.tools)
          () {
            final d = tools.lookup(t);
            if (d == null) return '• $t (unavailable)';
            final cap = capabilityOf(d);
            return '• $t — ${d.sensitivity.name} risk${cap != null ? ', needs $cap' : ''}${d.dataClass != null ? ', returns ${d.dataClass!.name} data' : ''}';
          }(),
      ];
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Allow "${s.skill.name}"?'),
          content: SingleChildScrollView(
            child: Text(
              'The assistant will be able to use:\n\n${lines.join('\n')}\n\nMedium and high risk tools still ask you every time. You can switch the skill off at any time.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Allow'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await c.setEnabled(s.skill.name, on);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reg = ref.watch(skillRegistryProvider).value;
    final s = reg?.all.where((e) => e.skill.name == name).firstOrNull;
    final cs = Theme.of(context).colorScheme;
    if (s == null)
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Skill not found.')),
      );
    final tools = ref.watch(toolRegistryProvider);
    final pk = ref.watch(skillPackagesProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(s.skill.name.toUpperCase())),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            s.skill.description,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            '${s.skill.id}\nv${s.skill.version} · ${s.skill.author} · ${s.skill.category} · ${s.builtIn ? 'built-in' : 'installed by you'}${s.skill.minAndroid != null ? ' · Android ${s.skill.minAndroid}+' : ''}',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              s.status == SkillStatus.functional ? 'Enabled' : 'Not functional',
            ),
            subtitle: Text(
              s.status == SkillStatus.functional
                  ? 'When off, the assistant and typed commands cannot use its tools.'
                  : 'Fix the problems below.',
            ),
            value: s.enabled,
            onChanged: s.status == SkillStatus.functional
                ? (v) => _toggle(context, ref, s, v)
                : null,
          ),
          for (final i in s.issues)
            Text(
              '${i.fatal ? '✗' : '!'} ${i.message}',
              style: TextStyle(color: i.fatal ? cs.error : cs.onSurfaceVariant),
            ),
          const Divider(height: 28),
          Text('Tools', style: Theme.of(context).textTheme.titleMedium),
          for (final t in s.skill.tools)
            Builder(
              builder: (_) {
                final d = tools.lookup(t);
                final cap = d == null ? null : capabilityOf(d);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    t,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  subtitle: Text(
                    d == null
                        ? 'not available in this build'
                        : '${d.description}\nRisk: ${d.sensitivity.name}${cap != null ? ' · needs: $cap' : ''}${d.dataClass != null ? ' · returns ${d.dataClass!.name} data' : ''} · timeout ${d.timeout.inSeconds}s',
                  ),
                );
              },
            ),
          if (s.skill.requires.isNotEmpty)
            Text('Depends on: ${s.skill.requires.join(', ')}'),
          if (s.skill.permissions.isNotEmpty)
            Text(
              'Android permissions (informational; only you can grant them): ${s.skill.permissions.join(', ')}',
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => context.push('/permissions'),
            icon: const Icon(Icons.shield_outlined),
            label: const Text('Permission center'),
          ),
          const Divider(height: 28),
          Text('SKILL.md', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              s.markdown.isEmpty ? s.skill.instructions : s.markdown,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: s.markdown));
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('SKILL.md copied')),
                    );
                },
                icon: const Icon(Icons.ios_share),
                label: const Text('Export (copy)'),
              ),
              if (!s.builtIn && pk != null && pk.hasPrevious(name))
                OutlinedButton.icon(
                  onPressed: () async =>
                      ref.read(skillControllerProvider).rollback(name),
                  icon: const Icon(Icons.undo),
                  label: const Text('Roll back version'),
                ),
              if (!s.builtIn)
                OutlinedButton.icon(
                  onPressed: () async {
                    await ref.read(skillControllerProvider).uninstall(name);
                    if (context.mounted) context.pop();
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Uninstall'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
