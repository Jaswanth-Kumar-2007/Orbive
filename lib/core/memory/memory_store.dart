import 'dart:convert';

import '../security/secure_store.dart';

/// What a memory is for. Each category can be viewed, edited, cleared and
/// switched off for the AI on its own.
enum MemoryCategory {
  preference('Preferences', 'Apps, voice, style and how you like things done'),
  conversation('Conversations', 'Summaries and instructions worth keeping'),
  task('Tasks', 'Unfinished work, corrections, repeatable patterns'),
  workflow('Workflows', 'Routines you approved');

  const MemoryCategory(this.label, this.hint);
  final String label;
  final String hint;

  static MemoryCategory parse(Object? v) => MemoryCategory.values.firstWhere(
    (c) => c.name == v,
    orElse: () => MemoryCategory.preference,
  );
}

class MemoryEntry {
  const MemoryEntry(this.text, this.category, this.at);
  final String text;
  final MemoryCategory category;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    't': text,
    'c': category.name,
    'at': at.millisecondsSinceEpoch,
  };
}

/// User-approved memory ("remember that ..."). Local only. Anything that looks
/// like a secret is refused: memory is sent to the AI as context. Nothing is
/// recorded silently; every entry was added by the user or by an explicit
/// "remember" request.
class MemoryStore {
  MemoryStore(this._store, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;
  final SecureStore _store;
  final DateTime Function() _now;
  static const _legacy = 'memory.items';
  static const _key = 'memory.entries';
  static const maxItems = 100;
  static final _secret = RegExp(
    r'(AIza[0-9A-Za-z_\-]{20,}|sk-[A-Za-z0-9_\-]{20,}|gsk_[A-Za-z0-9]{20,}|password\s*(is|:|=)|\b\d{12,19}\b)',
    caseSensitive: false,
  );

  Future<List<MemoryEntry>> entries({int retentionDays = 0}) async {
    var list = await _load();
    if (retentionDays > 0) {
      final cutoff = _now().subtract(Duration(days: retentionDays));
      final keep = list.where((e) => e.at.isAfter(cutoff)).toList();
      if (keep.length != list.length) {
        list = keep;
        await _save(list);
      }
    }
    return list;
  }

  /// Texts only (all categories).
  Future<List<String>> all() async => [for (final e in await _load()) e.text];

  Future<List<MemoryEntry>> _load() async {
    final raw = await _store.read(_key);
    if (raw != null) {
      try {
        return [
          for (final e in jsonDecode(raw) as List)
            MemoryEntry(
              '${(e as Map)['t']}',
              MemoryCategory.parse(e['c']),
              DateTime.fromMillisecondsSinceEpoch(
                (e['at'] as num?)?.toInt() ?? 0,
              ),
            ),
        ];
      } catch (_) {
        return [];
      }
    }
    // First run after the upgrade: bring old plain notes over (kept as Preferences).
    final old = await _store.read(_legacy);
    if (old == null) return [];
    try {
      final migrated = [
        for (final e in jsonDecode(old) as List)
          MemoryEntry('$e', MemoryCategory.preference, _now()),
      ];
      await _save(migrated);
      return migrated;
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<MemoryEntry> l) =>
      _store.write(_key, jsonEncode([for (final e in l) e.toJson()]));

  String? _check(String note) {
    final t = note.trim();
    if (t.isEmpty) return 'Nothing to remember.';
    if (t.length > 300) return 'That note is too long (300 characters max).';
    if (_secret.hasMatch(t)) {
      return 'That looks like a secret (key, password or card number). I won\'t store it.';
    }
    return null;
  }

  /// Returns an error message, or null when saved.
  Future<String?> add(
    String note, {
    MemoryCategory category = MemoryCategory.preference,
  }) async {
    final bad = _check(note);
    if (bad != null) return bad;
    final t = note.trim();
    final items = await _load();
    if (items.any((e) => e.text == t)) return null;
    if (items.length >= maxItems) {
      return 'Memory is full ($maxItems notes). Delete some first.';
    }
    await _save([...items, MemoryEntry(t, category, _now())]);
    return null;
  }

  Future<String?> update(
    String oldText,
    String newText, {
    MemoryCategory? category,
  }) async {
    final bad = _check(newText);
    if (bad != null) return bad;
    final items = await _load();
    final i = items.indexWhere((e) => e.text == oldText);
    if (i < 0) return 'That note no longer exists.';
    final t = newText.trim();
    if (t != oldText && items.any((e) => e.text == t)) {
      return 'You already have that note.';
    }
    items[i] = MemoryEntry(t, category ?? items[i].category, items[i].at);
    await _save(items);
    return null;
  }

  Future<void> remove(String note) async =>
      _save((await _load()).where((e) => e.text != note).toList());

  Future<void> clearCategory(MemoryCategory c) async =>
      _save((await _load()).where((e) => e.category != c).toList());

  Future<void> clear() async {
    await _store.delete(_key);
    await _store.delete(_legacy);
  }
}
