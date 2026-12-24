import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/features/automations/automations.dart';

void main() {
  final now = DateTime(2026, 3, 10, 12, 0);
  Automation a(DateTime at, Repeat r) =>
      Automation(id: '1', name: 'n', command: 'do it', at: at, repeat: r);

  test('future one-time fires at its time; past one-time is expired', () {
    expect(
      a(DateTime(2026, 3, 11, 8), Repeat.none).nextRun(now),
      DateTime(2026, 3, 11, 8),
    );
    expect(a(DateTime(2026, 3, 9, 8), Repeat.none).nextRun(now), isNull);
  });

  test('daily and weekly roll forward to the next future slot', () {
    expect(
      a(DateTime(2026, 3, 1, 8), Repeat.daily).nextRun(now),
      DateTime(2026, 3, 11, 8),
    );
    expect(
      a(DateTime(2026, 3, 1, 14), Repeat.daily).nextRun(now),
      DateTime(2026, 3, 10, 14),
    );
    expect(
      a(DateTime(2026, 3, 1, 8), Repeat.weekly).nextRun(now),
      DateTime(2026, 3, 15, 8),
    );
  });

  test('json round trip and bad data rejected', () {
    final x = a(DateTime(2026, 5, 1, 9, 30), Repeat.weekly)..enabled = false;
    final y = Automation.fromJson(x.toJson())!;
    expect(
      (y.command, y.repeat, y.enabled, y.at),
      ('do it', Repeat.weekly, false, x.at),
    );
    expect(Automation.fromJson({'id': 1}), isNull);
    expect(Automation.fromJson('x'), isNull);
  });

  test('plan states it only notifies and never runs alone', () {
    final p = a(DateTime(2026, 5, 1, 9, 5), Repeat.daily).plan();
    expect(p, contains('Every day at 09:05'));
    expect(p, contains('never runs on its own'));
  });
}
