import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';
import '../../skills/registry/skill_registry.dart';
import '../../skills/cloud/skill_cloud.dart';
import 'skill_import.dart';
import 'skill_studio.dart';

class SkillsScreen extends ConsumerStatefulWidget {
  const SkillsScreen({super.key});
  @override
  ConsumerState<SkillsScreen> createState() => _SkillsScreenState();
}

class _SkillsScreenState extends ConsumerState<SkillsScreen> {
  String _q = '';
  String? _cat;

  Future<void> _cloudSheet(BuildContext context) async {
    final cloud = ref.read(skillCloudProvider);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: 0.7,
          child: FutureBuilder<List<CloudSkill>>(
            future: cloud.catalog(),
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('${snap.error}', textAlign: TextAlign.center),
                  ),
                );
              }
              final items = snap.data ?? const <CloudSkill>[];
              if (items.isEmpty) {
                return const Center(child: Text('The cloud catalog is empty.'));
              }
              final have = {for (final s in ref.read(skillRegistryProvider).valueOrNull?.all ?? const []) s.skill.name};
              final missing = [for (final s in items) if (!have.contains(s.name)) s];
              return ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Row(children: [
                      Expanded(child: Text('${items.length} skills in the catalog · ${items.length - missing.length} on this phone', style: const TextStyle(fontWeight: FontWeight.w700))),
                      FilledButton.icon(
                        icon: const Icon(Icons.download_for_offline_outlined),
                        label: Text(missing.isEmpty ? 'All downloaded' : 'Download all (${missing.length})'),
                        onPressed: missing.isEmpty
                            ? null
                            : () async {
                                final messenger = ScaffoldMessenger.of(context);
                                Navigator.pop(ctx);
                                var ok = 0, bad = 0;
                                messenger.showSnackBar(SnackBar(content: Text('Downloading ${missing.length} skills…')));
                                for (final s in missing) {
                                  try {
                                    final pk = await cloud.fetch(s);
                                    final err = await ref.read(skillControllerProvider).install(pk.skillMd, manifest: pk.manifestYaml);
                                    err == null ? ok++ : bad++;
                                  } catch (_) {
                                    bad++;
                                  }
                                }
                                messenger.showSnackBar(SnackBar(content: Text('Downloaded $ok skills${bad > 0 ? ', $bad could not be installed' : ''}. They are all switched OFF until you turn them on.')));
                              },
                      ),
                    ]),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      'Cloud skills are text only. You see exactly what a skill can use before it is installed, and it installs switched OFF.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  for (final s in items)
                    ListTile(
                      title: Text('${s.name}  v${s.version}'),
                      subtitle: Text(s.description),
                      trailing: const Icon(Icons.download_outlined),
                      onTap: () async {
                        try {
                          final pk = await cloud.fetch(s);
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!context.mounted) return;
                          await importSkillDialog(
                            context,
                            ref,
                            initialSkill: pk.skillMd,
                            initialManifest: pk.manifestYaml,
                          );
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(
                              ctx,
                            ).showSnackBar(SnackBar(content: Text('$e')));
                          }
                        }
                      },
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reg = ref.watch(skillRegistryProvider);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SKILLS'),
        actions: [
          IconButton(
            tooltip: 'Skill Studio (AI draft)',
            icon: const Icon(Icons.auto_awesome),
            onPressed: () => skillStudioDialog(context, ref),
          ),
          IconButton(
            tooltip: 'Cloud skills',
            icon: const Icon(Icons.cloud_download_outlined),
            onPressed: () => _cloudSheet(context),
          ),
          IconButton(
            tooltip: 'Import a skill',
            icon: const Icon(Icons.download_outlined),
            onPressed: () => importSkillDialog(context, ref),
          ),
        ],
      ),
      body: reg.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Failed to load skills: $e')),
        data: (r) {
          final cats = {for (final s in r.all) s.skill.category}.toList()
            ..sort();
          final list = r.all.where((s) {
            if (_cat != null && s.skill.category != _cat) return false;
            if (_q.isEmpty) return true;
            final q = _q.toLowerCase();
            return s.skill.name.contains(q) ||
                s.skill.description.toLowerCase().contains(q) ||
                s.skill.tools.any((t) => t.contains(q));
          }).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  onChanged: (v) => setState(() => _q = v.trim()),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search skills or tools',
                  ),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ChoiceChip(
                        label: const Text('All'),
                        selected: _cat == null,
                        onSelected: (_) => setState(() => _cat = null),
                      ),
                    ),
                    for (final c in cats)
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: ChoiceChip(
                          label: Text(c),
                          selected: _cat == c,
                          onSelected: (_) =>
                              setState(() => _cat = _cat == c ? null : c),
                        ),
                      ),
                  ],
                ),
              ),
              for (final s in list)
                Card(
                  margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: ListTile(
                    leading: Icon(
                      s.status == SkillStatus.functional
                          ? Icons.extension
                          : Icons.warning_amber,
                      color: s.status == SkillStatus.functional
                          ? null
                          : cs.error,
                    ),
                    title: Text(s.skill.name),
                    subtitle: Text(
                      'v${s.skill.version} · ${s.builtIn ? 'built-in' : 'installed'} · ${s.skill.description}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: s.status == SkillStatus.functional
                        ? Icon(
                            s.enabled
                                ? Icons.toggle_on
                                : Icons.toggle_off_outlined,
                            size: 32,
                          )
                        : null,
                    onTap: () => context.push('/skill/${s.skill.name}'),
                  ),
                ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No skills match.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
