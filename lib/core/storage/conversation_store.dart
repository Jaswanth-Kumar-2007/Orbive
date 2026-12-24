import 'dart:convert';
import 'dart:io';

import '../../features/command_terminal/term_items.dart';

class Conversation {
  Conversation({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.items,
  });
  final String id;
  String title;
  DateTime updatedAt;
  List<TermItem> items;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'updatedAt': updatedAt.toIso8601String(),
    'items': [for (final i in items) i.toJson()],
  };

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
    id: j['id'] as String,
    title: j['title'] as String? ?? 'Conversation',
    updatedAt:
        DateTime.tryParse(j['updatedAt'] as String? ?? '') ?? DateTime.now(),
    items: [
      for (final i in (j['items'] as List? ?? const []))
        TermItem.fromJson(Map<String, dynamic>.from(i as Map)),
    ],
  );

  static String titleFrom(String firstMessage) {
    final t = firstMessage.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= 40 ? t : '${t.substring(0, 40)}…';
  }
}

/// One JSON file per conversation, in the app's private storage. Behind an
/// interface so it can move to the Drift database later without UI changes.
abstract class ConversationRepository {
  Future<List<Conversation>> list();
  Future<Conversation?> load(String id);
  Future<void> save(Conversation c);
  Future<void> delete(String id);
  Future<void> deleteAll();
}

class FileConversationRepository implements ConversationRepository {
  FileConversationRepository(this.dir);
  final Directory dir;

  File _file(String id) => File(
    '${dir.path}${Platform.pathSeparator}${id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '')}.json',
  );

  @override
  Future<List<Conversation>> list() async {
    if (!await dir.exists()) return [];
    final out = <Conversation>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        out.add(
          Conversation.fromJson(
            jsonDecode(await f.readAsString()) as Map<String, dynamic>,
          ),
        );
      } catch (_) {
        // A corrupt file must not break the list; skip it.
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  @override
  Future<Conversation?> load(String id) async {
    final f = _file(id);
    if (!await f.exists()) return null;
    try {
      return Conversation.fromJson(
        jsonDecode(await f.readAsString()) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Conversation c) async {
    await dir.create(recursive: true);
    final tmp = File('${_file(c.id).path}.tmp');
    await tmp.writeAsString(jsonEncode(c.toJson()), flush: true);
    await tmp.rename(
      _file(c.id).path,
    ); // atomic replace: never leave half-written files
  }

  @override
  Future<void> delete(String id) async {
    final f = _file(id);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> deleteAll() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
