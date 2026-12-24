import 'dart:convert';

import 'package:flutter/material.dart';
import '../../l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../shared/widgets/orb.dart';
import '../settings/privacy_controller.dart';
import 'voice_controller.dart';

class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key});
  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final t = _ctrl.text;
    _ctrl.clear();
    ref.read(terminalProvider.notifier).send(t);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(terminalProvider);
    final voice = ref.watch(voiceProvider);
    ref.listen(terminalProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients)
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
      });
    });
    ref.listen(voiceProvider.select((v) => v.error), (_, e) {
      if (e != null)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
    });
    final mode = voice.listening
        ? OrbMode.listening
        : (st.busy ? OrbMode.working : OrbMode.idle);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ORBIVE'),
        actions: [
          Builder(builder: (context) {
            final priv = ref.watch(privacyProvider).value ?? false;
            return IconButton(
              tooltip: priv ? 'Privacy mode is on. Tap to turn it off' : 'Turn on privacy mode',
              icon: Icon(priv ? Icons.shield : Icons.shield_outlined),
              onPressed: () => ref.read(privacyProvider.notifier).set(!priv),
            );
          }),
          IconButton(
            tooltip: 'Live agent',
            icon: const Icon(Icons.sensors),
            onPressed: () => context.push('/live'),
          ),
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history),
            onPressed: () => context.push('/history'),
          ),
          IconButton(
            tooltip: 'New conversation',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: () => ref.read(terminalProvider.notifier).clear(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: st.items.isEmpty
                ? _Hero(
                    mode: mode,
                    level: voice.level,
                    partial: voice.partial,
                    onOrb: () => ref.read(voiceProvider.notifier).orbTap(),
                    onChip: (s) => ref.read(terminalProvider.notifier).send(s),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    itemCount: st.items.length,
                    itemBuilder: (_, i) => _Row(
                      item: st.items[i],
                      index: i,
                      isLast: i == st.items.length - 1,
                      busy: st.busy,
                    ),
                  ),
          ),
          if (voice.listening && st.items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                voice.partial.isEmpty ? 'Listening…' : voice.partial,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: st.busy ? AppLocalizations.of(context)!.redirectHint : AppLocalizations.of(context)!.commandHint,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (st.busy && _ctrl.text.trim().isEmpty)
                    IconButton.filledTonal(
                      tooltip: 'Cancel',
                      onPressed: () =>
                          ref.read(terminalProvider.notifier).cancel(),
                      icon: const Icon(Icons.stop),
                    )
                  else if (_ctrl.text.trim().isNotEmpty)
                    IconButton.filled(
                      tooltip: 'Send',
                      onPressed: _send,
                      icon: const Icon(Icons.arrow_upward),
                    )
                  else
                    Orb(
                      size: 58,
                      mode: mode,
                      level: voice.level,
                      onTap: () => ref.read(voiceProvider.notifier).orbTap(),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.mode,
    required this.level,
    required this.partial,
    required this.onOrb,
    required this.onChip,
  });
  final OrbMode mode;
  final double level;
  final String partial;
  final VoidCallback onOrb;
  final void Function(String) onChip;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final caption = switch (mode) {
      OrbMode.listening => partial.isEmpty ? 'Listening…' : partial,
      OrbMode.working => 'Working…',
      OrbMode.idle => AppLocalizations.of(context)!.tapOrbToSpeak,
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Orb(
              size: MediaQuery.sizeOf(context).width * 0.68,
              mode: mode,
              level: level,
              onTap: onOrb,
            ),
            const SizedBox(height: 20),
            Text(
              caption,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w300,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              AppLocalizations.of(context)!.simpleCommandsNote,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final s in const [
                  'Open WhatsApp',
                  'Open YouTube',
                  'Open Settings',
                  'Open Camera',
                  'Find chrome',
                  'Summarize my messages',
                  'Summarize my mail',
                ])
                  ActionChip(label: Text(s), onPressed: () => onChip(s)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row({
    required this.item,
    required this.index,
    required this.isLast,
    required this.busy,
  });
  final TermItem item;
  final int index;
  final bool isLast, busy;

  Future<void> _actions(
    BuildContext context,
    WidgetRef ref,
    String text, {
    required bool user,
    bool error = false,
  }) async {
    final n = ref.read(terminalProvider.notifier);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy'),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
            if (user && !busy)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit and resend'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
            if (!user && isLast && !busy)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: Text(error ? 'Retry' : 'Regenerate'),
                onTap: () => Navigator.pop(ctx, 'regen'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Copied'),
              duration: Duration(seconds: 1),
            ),
          );
      case 'edit':
        final ctl = TextEditingController(text: text);
        final edited = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Edit command'),
            content: TextField(
              controller: ctl,
              autofocus: true,
              maxLines: null,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
                child: const Text('Resend'),
              ),
            ],
          ),
        );
        if (edited != null && edited.isNotEmpty) n.resendFrom(index, edited);
      case 'regen':
        n.regenerate();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    switch (item) {
      case UserItem(:final text):
        return Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onLongPress: () => _actions(context, ref, text, user: true),
            child: _bubble(context, text, cs.primary, cs.onPrimary, null),
          ),
        );
      case AssistantItem(:final text, :final isError):
        return Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onLongPress: () =>
                _actions(context, ref, text, user: false, error: isError),
            child: _bubble(
              context,
              text,
              isError ? cs.errorContainer : cs.surfaceContainerHigh,
              isError ? cs.onErrorContainer : cs.onSurface,
              isError ? null : cs.outlineVariant,
            ),
          ),
        );
      case ToolItem(:final tool, :final args, :final result):
        final done = result != null;
        final ok = result?.ok ?? false;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Card(
            child: ListTile(
              dense: true,
              onTap: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(tool),
                  content: SingleChildScrollView(
                    child: SelectableText(
                      'Status: ${!done
                          ? 'running'
                          : ok
                          ? 'done'
                          : (result.errorCode ?? 'failed')}\n\nArguments:\n${const JsonEncoder.withIndent('  ').convert(args)}\n\nResult:\n${!done ? '(waiting)' : const JsonEncoder.withIndent('  ').convert(result.toJson())}',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              leading: done
                  ? Icon(
                      ok ? Icons.check_circle_outline : Icons.error_outline,
                      color: ok ? cs.onSurface : cs.error,
                    )
                  : const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    ),
              title: Text(
                tool,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
              subtitle: Text(
                done
                    ? (ok
                          ? jsonEncode(
                              result.data,
                            ).replaceAll(RegExp(r'\s+'), ' ')
                          : '${result.errorCode}: ${result.message}')
                    : jsonEncode(args),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ),
        );
    }
  }

  Widget _bubble(
    BuildContext context,
    String text,
    Color bg,
    Color fg,
    Color? border,
  ) => Container(
    margin: const EdgeInsets.symmetric(vertical: 4),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
    constraints: BoxConstraints(
      maxWidth: MediaQuery.sizeOf(context).width * 0.82,
    ),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      border: border == null ? null : Border.all(color: border),
    ),
    child: SelectableText(text, style: TextStyle(color: fg, height: 1.35)),
  );
}
