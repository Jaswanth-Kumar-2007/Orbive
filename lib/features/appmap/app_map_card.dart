import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../services/appmap/app_map.dart';

/// Setup + cloud copy of the "where is every button" map for the popular apps.
class AppMapCard extends ConsumerStatefulWidget {
  const AppMapCard({super.key});
  @override
  ConsumerState<AppMapCard> createState() => _AppMapCardState();
}

class _AppMapCardState extends ConsumerState<AppMapCard> {
  bool _busy = false;
  String _status = '';
  Map<String, (int, int, bool)> _last = {};

  @override
  void initState() {
    super.initState();
    ref.read(appMapStoreProvider).ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _run(Future<String> Function() job) async {
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      final s = await job();
      if (mounted) setState(() => _status = s);
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(appMapStoreProvider);
    final maps = store.maps.toList();
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('App control map', style: t.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'Where search, skip-ad, shutter and the other buttons are in YouTube, Chrome, WhatsApp, Camera, Instagram, Spotify and Gmail. Orbive uses it to act without asking the AI to read the screen. A scan opens each app once and only looks (it taps nothing); it stores button names and positions, never screen text.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            for (final m in maps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(m.label)),
                    Text(
                      _line(m),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonal(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final r = await ref
                              .read(appMapScannerProvider)
                              .scanAll(
                                progress: (s) {
                                  if (mounted) setState(() => _status = s);
                                },
                              );
                          _last = r;
                          final ok = r.values.where((v) => v.$3).length;
                          final found = r.values.fold<int>(0, (a, v) => a + v.$1);
                          return 'Scanned $ok apps, learned $found button positions.';
                        }),
                  child: const Text('Scan apps'),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() => ref.read(appMapSyncProvider).push()),
                  child: const Text('Save to cloud'),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final s = await ref.read(appMapSyncProvider).pull();
                          return s;
                        }),
                  child: const Text('Restore'),
                ),
              ],
            ),
            if (_busy) const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            ),
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_status, style: const TextStyle(fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }

  String _line(AppMap m) {
    final learned = m.anchors.values.where((a) => a.learnedAt != null).length;
    final r = _last[m.key];
    if (r != null && !r.$3) return 'not installed';
    return '$learned/${m.anchors.length} learned';
  }
}
