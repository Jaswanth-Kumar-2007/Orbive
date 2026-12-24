import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';

/// Paste a SKILL.md (and optionally a manifest.yaml), see exactly what it
/// would do, then install. Installing never turns a skill on.
Future<void> importSkillDialog(
  BuildContext context,
  WidgetRef ref, {
  String? initialSkill,
  String? initialManifest,
}) async {
  final md = TextEditingController(text: initialSkill);
  final mf = TextEditingController(text: initialManifest);
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Import a skill'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'A skill is text: instructions plus the names of tools Orbive already has. It cannot add code. Paste a SKILL.md below.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: md,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: 'SKILL.md',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: mf,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'manifest.yaml (optional)',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final reg = await ref.read(skillRegistryProvider.future);
              final pk = await ref.read(skillPackagesProvider.future);
              final manifest = mf.text.trim().isEmpty ? null : mf.text;
              final p = ref
                  .read(skillControllerProvider)
                  .preview(pk, reg, md.text, manifest);
              if (!ctx.mounted) return;
              final go = await showDialog<bool>(
                context: ctx,
                builder: (c2) => AlertDialog(
                  title: Text(
                    p.error != null
                        ? 'Not a valid skill'
                        : (p.isUpdate
                              ? 'Update ${p.skill.name}?'
                              : 'Install ${p.skill.name}?'),
                  ),
                  content: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (p.error != null) Text(p.error!),
                        if (p.skill != null) ...[
                          Text(
                            'id: ${p.skill.id}\nversion: ${p.skill.version}${p.existingVersion != null ? ' (installed: ${p.existingVersion})' : ''}\nauthor: ${p.skill.author}\n\nTools it can use:\n${(p.skill.tools as List<String>).isEmpty ? '(none)' : (p.skill.tools as List<String>).map((t) => '• $t').join('\n')}',
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'It will be installed OFF. You approve its tools when you switch it on.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                        for (final i in p.issues)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${i.fatal ? '✗' : '!'} ${i.message}',
                              style: TextStyle(
                                color: i.fatal
                                    ? Theme.of(c2).colorScheme.error
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c2, false),
                      child: const Text('Cancel'),
                    ),
                    if (p.installable)
                      FilledButton(
                        onPressed: () => Navigator.pop(c2, true),
                        child: Text(p.isUpdate ? 'Update' : 'Install'),
                      ),
                  ],
                ),
              );
              if (go != true) return;
              final err = await ref
                  .read(skillControllerProvider)
                  .install(md.text, manifest: manifest);
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      err ?? 'Installed. Turn it on from its page.',
                    ),
                  ),
                );
            },
            child: const Text('Check'),
          ),
        ],
      ),
    ),
  );
}
