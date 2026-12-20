import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/spinning_period_stats.dart';
import 'package:mp3_by_glasi/services/spinning_session_history_service.dart';

SpinningSessionHistoryEntry session(DateTime date, int seconds,
    {int? bpm, int recorded = 0, bool completed = true}) =>
    SpinningSessionHistoryEntry(
      id: date.toIso8601String(), startedAt: date,
      durationSeconds: seconds, averageHeartRate: bpm,
      maxHeartRate: bpm, configuredMaxHeartRate: 185,
      zoneSeconds: {2: recorded}, tracks: const [], completed: completed,
    );

void main() {
  test('calendar week starts Monday and uses exclusive upper boundary', () {
    final entries = [
      session(DateTime(2026, 12, 13, 23, 59), 60),
      session(DateTime(2026, 12, 14), 120),
      session(DateTime(2026, 12, 20, 23, 59), 180, completed: false),
      session(DateTime(2026, 12, 21), 240),
    ];
    final stats = SpinningPeriodComparison.week(entries, DateTime(2026, 12, 20));
    expect(stats.current.sessionCount, 2);
    expect(stats.current.activeSeconds, 300);
    expect(stats.current.completedCount, 1);
    expect(stats.previous.activeSeconds, 60);
  });

  test('month comparison handles year boundary and weights measured HR only', () {
    final entries = [
      session(DateTime(2026, 12, 31), 120),
      session(DateTime(2027, 1, 1), 100, bpm: 120, recorded: 100),
      session(DateTime(2027, 1, 5), 300, bpm: 160, recorded: 300),
      session(DateTime(2027, 1, 6), 500),
      session(DateTime(2027, 2, 1), 600),
    ];
    final stats = SpinningPeriodComparison.month(entries, DateTime(2027, 1, 20));
    expect(stats.current.activeSeconds, 900);
    expect(stats.current.sessionCount, 3);
    expect(stats.current.averageHeartRate, 150);
    expect(stats.previous.sessionCount, 1);
    expect(stats.previous.averageHeartRate, isNull);
  });

  test('empty period has zero duration and unknown pulse', () {
    final stats = SpinningPeriodComparison.week([], DateTime(2026, 12, 20));
    expect(stats.current.sessionCount, 0);
    expect(stats.current.activeSeconds, 0);
    expect(stats.current.averageHeartRate, isNull);
  });

  test('weekly history includes eight ordered weeks and missing pulse gaps', () {
    final weeks = SpinningWeeklyStats.recent([
      session(DateTime(2026, 10, 25), 999),
      session(DateTime(2026, 10, 26), 600),
      session(DateTime(2026, 12, 14), 1800, bpm: 142, recorded: 1200),
      session(DateTime(2026, 12, 21), 999),
    ], DateTime(2026, 12, 20));
    expect(weeks.length, 8);
    expect(weeks.first.start, DateTime(2026, 10, 26));
    expect(weeks.last.start, DateTime(2026, 12, 14));
    expect(weeks.first.stats.activeSeconds, 600);
    expect(weeks.first.stats.averageHeartRate, isNull);
    expect(weeks[1].stats.sessionCount, 0);
    expect(weeks[1].stats.averageHeartRate, isNull);
    expect(weeks.last.stats.activeSeconds, 1800);
    expect(weeks.last.stats.averageHeartRate, 142);
  });

}
