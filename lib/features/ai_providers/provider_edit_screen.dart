import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/providers/ai_provider.dart';
import '../../core/providers/provider_config.dart';
import '../../core/providers/provider_factory.dart';
import '../../core/providers/provider_router.dart';

class ProviderEditScreen extends ConsumerStatefulWidget {
  const ProviderEditScreen({super.key, required this.providerId});
  final String providerId;
  @override
  ConsumerState<ProviderEditScreen> createState() => _ProviderEditScreenState();
}

class _ProviderEditScreenState extends ConsumerState<ProviderEditScreen> {
  final _name = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _url = TextEditingController();
  final _timeout = TextEditingController();
  Set<DataClass> _data = {};
  bool _loaded = false;
  bool _obscure = true;
  bool _busy = false;
  bool? _ok;
  String? _status;
  List<String> _models = const [];

  @override
  void dispose() {
    for (final c in [_name, _key, _model, _url, _timeout]) {
      c.dispose();
    }
    super.dispose();
  }

  ProviderConfig _draft(ProviderConfig base) => base.copyWith(
    name: _name.text.trim().isEmpty ? null : _name.text.trim(),
    model: _model.text.trim(),
    baseUrl: _url.text.trim(),
    timeoutSeconds:
        int.tryParse(_timeout.text.trim())?.clamp(5, 300) ??
        base.timeoutSeconds,
    allowedData: _data,
  );

  Future<void> _test(ProviderConfig base, ProviderBook book) async {
    final key = _key.text.trim().isNotEmpty
        ? _key.text.trim()
        : book.keys[base.id];
    final spec = providerSpecs[base.kind]!;
    if ((key == null || key.isEmpty) && !spec.keyOptional) {
      setState(() {
        _ok = false;
        _status = 'Enter an API key first.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    final cfg = _draft(base);
    final p = buildProvider(cfg, key);
    final health = ref.read(providerHealthProvider.notifier);
    try {
      await p.testConnection();
      List<String> models = const [];
      try {
        models = await p.listModels();
      } on AiException {
        /* list is optional */
      }
      health.record(
        ProviderEvent(
          providerId: base.id,
          providerName: base.displayName,
          at: DateTime.now(),
          success: true,
        ),
      );
      setState(() {
        _ok = true;
        _models = models;
        _status = models.isEmpty
            ? 'Connected.'
            : 'Connected. ${models.length} models available.';
      });
    } on AiException catch (e) {
      health.record(
        ProviderEvent(
          providerId: base.id,
          providerName: base.displayName,
          at: DateTime.now(),
          success: false,
          failure: e.kind,
          message: e.message,
        ),
      );
      setState(() {
        _ok = false;
        _status = '${e.kind.name}: ${e.message}';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(ProviderConfig base) async {
    final n = ref.read(providerBookProvider.notifier);
    if (_key.text.trim().isNotEmpty) {
      await n.setKey(base.id, _key.text);
      _key.clear();
    }
    await n.saveConfig(_draft(base));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved. Keys are stored in the Android Keystore.'),
        ),
      );
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookAsync = ref.watch(providerBookProvider);
    final book = bookAsync.value;
    final base = book?.byId(widget.providerId);
    if (book == null || base == null)
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    if (!_loaded) {
      _loaded = true;
      _name.text = base.name ?? '';
      _model.text = base.model;
      _url.text = base.baseUrl;
      _timeout.text = '${base.timeoutSeconds}';
      _data = {...base.allowedData};
    }
    final spec = providerSpecs[base.kind]!;
    final cs = Theme.of(context).colorScheme;
    final saved = book.hasKey(base.id);
    final modelChoices = {
      ..._models,
      ...spec.suggestedModels,
      if (_model.text.isNotEmpty) _model.text,
    }.toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          spec.label.toUpperCase(),
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            tooltip: 'Delete provider',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final nav = Navigator.of(context);
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Delete provider?'),
                  content: const Text(
                    'Its API key is removed from this phone.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await ref.read(providerBookProvider.notifier).remove(base.id);
                nav.pop();
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (base.kind == ProviderKind.custom || base.name != null) ...[
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name (optional)'),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _key,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: saved
                  ? 'API key (saved - type to replace)'
                  : 'API key',
              helperText: spec.keyHint,
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          if (saved)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await ref
                      .read(providerBookProvider.notifier)
                      .deleteKey(base.id);
                  setState(() {
                    _ok = null;
                    _status = 'Key removed.';
                  });
                },
                icon: const Icon(Icons.key_off_outlined),
                label: const Text('Remove saved key'),
              ),
            ),
          const SizedBox(height: 12),
          DropdownMenu<String>(
            controller: _model,
            expandedInsets: EdgeInsets.zero,
            label: const Text('Model'),
            helperText:
                'Pick one or type any model id. Run Test to load this key\'s model list.',
            requestFocusOnTap: true,
            enableFilter: false,
            dropdownMenuEntries: [
              for (final m in modelChoices)
                DropdownMenuEntry(value: m, label: m),
            ],
            onSelected: (m) => setState(() => _model.text = m ?? _model.text),
          ),
          const SizedBox(height: 12),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Advanced'),
            children: [
              TextField(
                controller: _url,
                enabled: true,
                decoration: InputDecoration(
                  labelText: 'Base URL',
                  helperText: spec.baseUrlEditable
                      ? 'Any OpenAI-compatible /v1 endpoint'
                      : 'Change only if you use a proxy',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _timeout,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Timeout (seconds)',
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Private data this provider may receive',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            'Off by default. If this provider fails, requests carrying private data are never sent to another provider unless you allow it there.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final d in DataClass.values)
                FilterChip(
                  label: Text(d.name),
                  selected: _data.contains(d),
                  onSelected: (v) =>
                      setState(() => v ? _data.add(d) : _data.remove(d)),
                ),
            ],
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _ok == true
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 18,
                    color: _ok == false ? cs.error : cs.onSurface,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_status!)),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _test(base, book),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: const Text('Test'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _save(base),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
