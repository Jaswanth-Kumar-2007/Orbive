import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../app_state.dart';
import '../../core/tasks/task_models.dart';

/// Persistent task queue. Runs one task at a time through the normal agent
/// pipeline (same guard, same confirmations). Tasks survive restarts; one that
/// was running when the app died is marked failed ("interrupted") and can be
/// retried - it is never silently re-run.
class TaskManager extends AsyncNotifier<List<AgentTask>> {
  bool _pumping = false;
  TaskRepository? _repo;

  @override
  Future<List<AgentTask>> build() async {
    _repo = await ref.watch(taskRepoProvider.future);
    final tasks = await _repo!.load();
    var changed = false;
    for (final t in tasks) {
      if (t.status == TaskStatus.running || t.status == TaskStatus.paused) {
        t.status = TaskStatus.failed;
        t.result =
            'Interrupted: the app was closed while this was running. Tap retry to run it again.';
        t.finishedAt = DateTime.now();
        changed = true;
      }
    }
    if (changed) await _repo!.save(tasks);
    Future.microtask(_pump);
    return tasks;
  }

  List<AgentTask> get _list => state.value ?? const [];

  Future<void> _commit(List<AgentTask> tasks) async {
    state = AsyncData([...tasks]);
    try {
      await _repo?.save(tasks);
    } catch (e) {
      debugPrint('save tasks failed: $e');
    }
  }

  Future<AgentTask> enqueue(
    String command, {
    String? title,
    int priority = 1,
    DateTime? deadline,
    String source = 'user',
  }) async {
    final t = AgentTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      command: command.trim(),
      title: title,
      priority: priority,
      deadline: deadline,
      source: source,
    );
    await _commit([t, ..._list]);
    unawaited(_pump());
    return t;
  }

  Future<void> cancel(String id) async {
    final tasks = [..._list];
    final t = tasks.where((e) => e.id == id).firstOrNull;
    if (t == null || !t.isOpen) return;
    if (t.status == TaskStatus.running || t.status == TaskStatus.paused) {
      ref
          .read(terminalProvider.notifier)
          .stop(); // the pump records the outcome
      return;
    }
    t.status = TaskStatus.cancelled;
    t.finishedAt = DateTime.now();
    await _commit(tasks);
  }

  Future<void> pause(String id) async {
    final t = _list
        .where((e) => e.id == id && e.status == TaskStatus.running)
        .firstOrNull;
    if (t == null) return;
    ref.read(terminalProvider.notifier).pause();
    t.status = TaskStatus.paused;
    await _commit([..._list]);
  }

  Future<void> resume(String id) async {
    final t = _list
        .where((e) => e.id == id && e.status == TaskStatus.paused)
        .firstOrNull;
    if (t == null) return;
    ref.read(terminalProvider.notifier).resume();
    t.status = TaskStatus.running;
    await _commit([..._list]);
  }

  Future<void> retry(String id) async {
    final t = _list.where((e) => e.id == id).firstOrNull;
    if (t == null || t.isOpen) return;
    final n = await enqueue(
      t.command,
      title: t.title,
      priority: t.priority,
      deadline: t.deadline,
      source: t.source,
    );
    n.retries = t.retries + 1;
    await _commit([..._list]);
  }

  Future<void> remove(String id) async =>
      _commit(_list.where((e) => e.id != id || e.isOpen).toList());

  Future<void> clearFinished() async =>
      _commit(_list.where((e) => e.isOpen).toList());

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (true) {
        if (ref.read(terminalProvider).busy) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        final next =
            (_list.where((t) => t.status == TaskStatus.queued).toList()
                  ..sort(compareForRun))
                .firstOrNull;
        if (next == null) break;
        next.status = TaskStatus.running;
        next.startedAt = DateTime.now();
        next.progress = 'Running';
        await _commit([..._list]);
        final out = await ref
            .read(terminalProvider.notifier)
            .runCommand(next.command);
        next.finishedAt = DateTime.now();
        next.result = out.text;
        next.progress = '';
        next.status = switch (out.status) {
          'done' => TaskStatus.done,
          'cancelled' => TaskStatus.cancelled,
          _ => TaskStatus.failed,
        };
        await _commit([..._list]);
      }
    } finally {
      _pumping = false;
    }
  }
}

final taskManagerProvider = AsyncNotifierProvider<TaskManager, List<AgentTask>>(
  TaskManager.new,
);
