import 'spinning_session_history_service.dart';

/// Local calendar periods, with Monday as the first day of the week.
/// Sessions belong to their start date; no missing HR is estimated.
class SpinningPeriodStats {
  final int sessionCount;
  final int activeSeconds;
  final int completedCount;
  final int? averageHeartRate;

  const SpinningPeriodStats(this.sessionCount, this.activeSeconds,
      this.completedCount, this.averageHeartRate);

  factory SpinningPeriodStats.between(
    Iterable<SpinningSessionHistoryEntry> entries,
    DateTime start,
    DateTime end,
  ) {
    var count = 0;
    var active = 0;
    var completed = 0;
    var weighted = 0;
    var weight = 0;
    for (final entry in entries) {
      final date = entry.startedAt.toLocal();
      if (date.isBefore(start) || !date.isBefore(end)) continue;
      count++;
      final duration = entry.durationSeconds < 0 ? 0 : entry.durationSeconds;
      active += duration;
      if (entry.completed) completed++;
      final recorded = entry.zoneSeconds.values
          .fold<int>(0, (sum, seconds) => sum + (seconds > 0 ? seconds : 0))
          .clamp(0, duration).toInt();
      final bpm = entry.averageHeartRate;
      if (bpm != null && bpm > 0 && bpm < 255 && recorded > 0) {
        weighted += bpm * recorded;
        weight += recorded;
      }
    }
    return SpinningPeriodStats(count, active, completed,
        weight == 0 ? null : (weighted / weight).round());
  }
}

class SpinningPeriodComparison {
  final SpinningPeriodStats current;
  final SpinningPeriodStats previous;
  const SpinningPeriodComparison(this.current, this.previous);

  factory SpinningPeriodComparison.week(
    Iterable<SpinningSessionHistoryEntry> entries, DateTime now,
  ) {
    final local = now.toLocal();
    final monday = DateTime(local.year, local.month,
        local.day - local.weekday + DateTime.monday);
    final previous = DateTime(monday.year, monday.month, monday.day - 7);
    final next = DateTime(monday.year, monday.month, monday.day + 7);
    return SpinningPeriodComparison(
      SpinningPeriodStats.between(entries, monday, next),
      SpinningPeriodStats.between(entries, previous, monday),
    );
  }

  factory SpinningPeriodComparison.month(
    Iterable<SpinningSessionHistoryEntry> entries, DateTime now,
  ) {
    final local = now.toLocal();
    final first = DateTime(local.year, local.month);
    return SpinningPeriodComparison(
      SpinningPeriodStats.between(entries, first,
          DateTime(local.year, local.month + 1)),
      SpinningPeriodStats.between(entries,
          DateTime(local.year, local.month - 1), first),
    );
  }
}

class SpinningWeeklyStats {
  final DateTime start;
  final SpinningPeriodStats stats;
  const SpinningWeeklyStats(this.start, this.stats);

  /// Oldest first, including empty weeks and the current calendar week.
  static List<SpinningWeeklyStats> recent(
    Iterable<SpinningSessionHistoryEntry> entries, DateTime now,
  ) {
    final local = now.toLocal();
    final monday = DateTime(local.year, local.month,
        local.day - local.weekday + DateTime.monday);
    final result = <SpinningWeeklyStats>[];
    for (var offset = 7; offset >= 0; offset--) {
      final start = DateTime(monday.year, monday.month, monday.day - offset * 7);
      final end = DateTime(start.year, start.month, start.day + 7);
      result.add(SpinningWeeklyStats(start,
          SpinningPeriodStats.between(entries, start, end)));
    }
    return result;
  }
}
