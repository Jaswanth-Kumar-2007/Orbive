import 'dart:convert';
import 'dart:io';

enum TaskStatus { queued, running, paused, done, failed, cancelled }

/// A command the agent should run (now, later, or when its turn comes).
class AgentTask {
  AgentTask({
    required this.id,
    required this.command,
    this.title,
    this.status = TaskStatus.queued,
    this.priority = 1,
    this.deadline,
    DateTime? createdAt,
    this.startedAt,
    this.finishedAt,
    this.progress = '',
    this.result = '',
    this.source = 'user',
    this.retries = 0,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String command;
  String? title;
  TaskStatus status;

  /// 0 low, 1 normal, 2 high
  int priority;
  DateTime? deadline;
  final DateTime createdAt;
  DateTime? startedAt, finishedAt;
  String progress, result;
  final String source; // user | automation | web | reminder
  int retries;

  String get label => (title == null || title!.isEmpty) ? command : title!;
  bool get isOpen =>
      status == TaskStatus.queued ||
      status == TaskStatus.running ||
      status == TaskStatus.paused;
  bool get overdue =>
      deadline != null && isOpen && deadline!.isBefore(DateTime.now());

  Map<String, dynamic> toJson() => {
    'id': id,
    'command': command,
    'title': title,
    'status': status.name,
    'priority': priority,
    'deadline': deadline?.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'startedAt': startedAt?.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'progress': progress,
    'result': result,
    'source': source,
    'retries': retries,
  };

  factory AgentTask.fromJson(Map<String, dynamic> j) => AgentTask(
    id: '${j['id']}',
    command: '${j['command']}',
    title: j['title'] as String?,
    status: TaskStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => TaskStatus.failed,
    ),
    priority: (j['priority'] as num?)?.toInt() ?? 1,
    deadline: DateTime.tryParse('${j['deadline']}'),
    createdAt: DateTime.tryParse('${j['createdAt']}'),
    startedAt: DateTime.tryParse('${j['startedAt']}'),
    finishedAt: DateTime.tryParse('${j['finishedAt']}'),
    progress: '${j['progress'] ?? ''}',
    result: '${j['result'] ?? ''}',
    source: '${j['source'] ?? 'user'}',
    retries: (j['retries'] as num?)?.toInt() ?? 0,
  );
}

abstract class TaskRepository {
  Future<List<AgentTask>> load();
  Future<void> save(List<AgentTask> tasks);
}

/// One JSON file, written atomically. Behind an interface so it can move to
/// Drift later without touching the runner or UI.
class FileTaskRepository implements TaskRepository {
  FileTaskRepository(this.file);
  final File file;

  @override
  Future<List<AgentTask>> load() async {
    if (!await file.exists()) return [];
    try {
      return [
        for (final e in jsonDecode(await file.readAsString()) as List)
          AgentTask.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(List<AgentTask> tasks) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode([for (final t in tasks) t.toJson()]),
      flush: true,
    );
    await tmp.rename(file.path);
  }
}

/// Order the queue: higher priority first, then earlier deadline, then oldest.
int compareForRun(AgentTask a, AgentTask b) {
  final p = b.priority.compareTo(a.priority);
  if (p != 0) return p;
  final da = a.deadline, db = b.deadline;
  if (da != null && db != null) {
    final d = da.compareTo(db);
    if (d != 0) return d;
  } else if (da != null) {
    return -1;
  } else if (db != null) {
    return 1;
  }
  return a.createdAt.compareTo(b.createdAt);
}
