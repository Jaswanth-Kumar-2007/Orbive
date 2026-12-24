import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../services/compat/compat.dart';

/// One page that says what this phone can do, what is left to switch on (one button each), and the
/// maker's own settings that can stop Orbive from running. Re-checks when you come back from Settings.
class PhoneCheckScreen extends ConsumerStatefulWidget {
  const PhoneCheckScreen({super.key});
  @override
  ConsumerState<PhoneCheckScreen> createState() => _S();
}

class _S extends ConsumerState<PhoneCheckScreen> with WidgetsBindingObserver {
  DeviceInfo? _d;
  VendorGuide? _g;
  Map<String, String> _apps = {};
  AppRegistry? _reg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final r = CompatReader(ref.read(nativeGatewayProvider));
    final d = await r.device();
    final g = await VendorGuide.forDevice(d);
    final reg = await AppRegistry.load();
    final apps = await r.installed();
    if (mounted) {
      setState(() {
        _d = d;
        _g = g;
        _reg = reg;
        _apps = apps;
      });
    }
  }

  Future<void> _fix(String a) async {
    final n = ref.read(nativeGatewayProvider);
    switch (a) {
      case 'accessibility':
        await n.execute('system', 'accessibility_settings', {});
      case 'overlay':
        await n.execute('system', 'overlay_permission', {});
      case 'notifications':
        await n.execute('system', 'request_permissions', {'permissions': 'android.permission.POST_NOTIFICATIONS'});
        await _load();
      case 'listener':
        await n.execute('system', 'notification_settings', {});
      case 'battery':
        await CompatReader(n).openBattery('exempt');
      default:
        await CompatReader(n).openBattery('details');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Phone check'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Text(d.label, style: t.titleLarge),
              Text('${d.skin} · Android ${d.release} (API ${d.sdk}) · ${d.screen} · ${d.refresh}', style: t.bodySmall),
              const SizedBox(height: 16),
              for (final f in FeatureCompat.evaluate(d)) _feature(f),
              const SizedBox(height: 16),
              Text('Keep Orbive running on ${_g!.name}', style: t.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Phone makers hide these in different places, and the names change between models and updates. '
                'Orbive cannot switch them for you; follow the path and use search in Settings if a name differs.',
                style: t.bodySmall,
              ),
              for (final s in _g!.steps)
                Card(
                  child: ListTile(
                    title: Text(s.title),
                    subtitle: Text('${s.path}${s.note.isEmpty ? '' : '\n${s.note}'}'),
                    isThreeLine: true,
                  ),
                ),
              OutlinedButton.icon(
                onPressed: () => _fix('details'),
                icon: const Icon(Icons.open_in_new),
                label: const Text("Open Orbive's app settings"),
              ),
              const SizedBox(height: 24),
              Text('Apps', style: t.titleMedium),
              const SizedBox(height: 4),
              Text('Installed apps Orbive knows how to work with. Sending, posting, paying and deleting always ask you first.', style: t.bodySmall),
              for (final a in _reg!.apps) _app(a),
            ]),
    );
  }

  Widget _feature(FeatureStatus f) {
    final (icon, color) = switch (f.state) {
      FeatureState.supported => (Icons.check_circle, Colors.green),
      FeatureState.restricted => (Icons.info, Colors.amber),
      FeatureState.needsSetup => (Icons.tune, Colors.orange),
      FeatureState.unsupported => (Icons.block, Colors.grey),
      FeatureState.unavailable => (Icons.hourglass_empty, Colors.grey),
    };
    return Card(
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(f.name),
        subtitle: Text(f.detail),
        trailing: f.action == null ? null : FilledButton.tonal(onPressed: () => _fix(f.action!), child: Text(f.actionLabel ?? 'Open')),
      ),
    );
  }

  Widget _app(AppEntry a) {
    final on = a.packages.any(_apps.containsKey);
    return ListTile(
      dense: true,
      leading: Icon(on ? Icons.check_circle_outline : Icons.circle_outlined, color: on ? Colors.green : Colors.grey),
      title: Text(a.name),
      subtitle: Text(on
          ? 'Via ${a.methods.map((m) => AppRegistry.methodText[m] ?? m).first}${a.sensitive.isEmpty ? '' : ' · asks first: ${a.sensitive.join(', ')}'}'
          : 'Not installed'),
    );
  }
}
