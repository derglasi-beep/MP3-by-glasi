import 'dart:convert';

import 'training_secure_storage.dart';
import 'training_privacy_service.dart';

class SpinningSessionHistoryEntry {
  final String id;
  final DateTime startedAt;
  final int durationSeconds;
  // Planning snapshot, absent for history recorded before this feature.
  final int? plannedDurationSeconds;
  final int? estimatedPlaybackSeconds;
  final bool timedSession;
  int? get goalDeviationSeconds => plannedDurationSeconds == null
      ? null : durationSeconds - plannedDurationSeconds!;
  // A stopped session or a clock-driven session is not a full playlist pass.
  int? get estimateDeviationSeconds => !completed || timedSession || estimatedPlaybackSeconds == null
      ? null : durationSeconds - estimatedPlaybackSeconds!;
  // Wall-clock span including interruptions; null for older recordings.
  final int? elapsedSeconds;
  // Alternating actual timer starts/stops, in seconds since first playback.
  final List<int> timerTransitions;
  int? get pauseSeconds => elapsedSeconds == null ? null : totalElapsedSeconds - durationSeconds;
  int get totalElapsedSeconds => (elapsedSeconds ?? durationSeconds) < durationSeconds
      ? durationSeconds : (elapsedSeconds ?? durationSeconds);
  final int? averageHeartRate;
  final int? maxHeartRate;
  final int? configuredMaxHeartRate;
  final Map<int, int> zoneSeconds;
  // Null for sessions recorded before target-limit tracking was available.
  final int? aboveTargetSeconds;
  final int? targetMeasuredSeconds;
  final List<SpinningHistoryTrack> tracks;
  final List<SpinningHeartRateSample> heartRateSamples;
  final bool completed;
  final String name;
  final String note;

  const SpinningSessionHistoryEntry({
    required this.id,
    required this.startedAt,
    required this.durationSeconds,
    this.plannedDurationSeconds,
    this.estimatedPlaybackSeconds,
    this.timedSession = false,
    this.elapsedSeconds,
    this.timerTransitions = const [],
    required this.averageHeartRate,
    required this.maxHeartRate,
    required this.configuredMaxHeartRate,
    required this.zoneSeconds,
    this.aboveTargetSeconds,
    this.targetMeasuredSeconds,
    required this.tracks,
    this.heartRateSamples = const [],
    required this.completed,
    this.name = '',
    this.note = '',
  });

  SpinningSessionHistoryEntry withoutHeartRate() => SpinningSessionHistoryEntry(
    id: id, startedAt: startedAt, durationSeconds: durationSeconds,
    elapsedSeconds: elapsedSeconds, timerTransitions: timerTransitions,
    plannedDurationSeconds: plannedDurationSeconds,
    estimatedPlaybackSeconds: estimatedPlaybackSeconds, timedSession: timedSession,
    averageHeartRate: null, maxHeartRate: null, configuredMaxHeartRate: null,
    zoneSeconds: const {}, tracks: tracks, completed: completed,
    name: name, note: note,
  );

  factory SpinningSessionHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawZones = json['zoneSeconds'];
    final zones = <int, int>{};
    if (rawZones is Map) {
      for (final entry in rawZones.entries) {
        final zone = int.tryParse(entry.key.toString());
        final seconds = entry.value;
        if (zone != null && seconds is num) {
          zones[zone] = seconds.toInt();
        }
      }
    }

    final rawTracks = json['tracks'];
    final tracks = <SpinningHistoryTrack>[];
    if (rawTracks is List) {
      for (final item in rawTracks) {
        if (item is Map) {
          tracks.add(
            SpinningHistoryTrack.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final pulseSamples = <SpinningHeartRateSample>[];
    if (json['heartRateSamples'] case final List samples) {
      for (final item in samples) {
        if (item is Map) {
          final sample = SpinningHeartRateSample.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (sample != null) pulseSamples.add(sample);
        } else if (item is List && (item.length == 2 || item.length == 3)) {
          // Compact format for new recordings: [elapsedSeconds, bpm].
          // Legacy recordings with named JSON fields remain readable.
          final seconds = item[0];
          final bpm = item[1];
          if (seconds is int && seconds >= 0 &&
              bpm is int && bpm > 0 && bpm < 255) {
            pulseSamples.add(SpinningHeartRateSample(
              secondsFromStart: seconds,
              bpm: bpm,
              wallSecondsFromStart: item.length == 3 && item[2] is int && (item[2] as int) >= 0 ? item[2] as int : null,
            ));
          }
        }
      }
    }

    return SpinningSessionHistoryEntry(
      id: json['id']?.toString() ?? '',
      startedAt:
          DateTime.tryParse(json['startedAt']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
      durationSeconds:
          (json['durationSeconds'] as num?)?.toInt() ?? 0,
      elapsedSeconds: (json['elapsedSeconds'] as num?)?.toInt(),
      plannedDurationSeconds: _positiveSeconds(json['plannedDurationSeconds']),
      estimatedPlaybackSeconds: _positiveSeconds(json['estimatedPlaybackSeconds']),
      timedSession: json['timedSession'] == true,
      timerTransitions: json['timerTransitions'] is List
          ? (json['timerTransitions'] as List).whereType<int>().toList(growable: false)
          : const [],
      averageHeartRate:
          (json['averageHeartRate'] as num?)?.toInt(),
      maxHeartRate: (json['maxHeartRate'] as num?)?.toInt(),
      configuredMaxHeartRate:
          (json['configuredMaxHeartRate'] as num?)?.toInt(),
      zoneSeconds: zones,
      aboveTargetSeconds: (json['aboveTargetSeconds'] as num?)?.toInt(),
      targetMeasuredSeconds: (json['targetMeasuredSeconds'] as num?)?.toInt(),
      tracks: tracks,
      heartRateSamples: pulseSamples,
      completed: json['completed'] == true,
      name: json['name']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
    );
  }

  static int? _positiveSeconds(Object? raw) {
    if (raw is! num || !raw.isFinite || raw <= 0) return null;
    final seconds = raw.toInt();
    return seconds > 0 ? seconds : null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'durationSeconds': durationSeconds,
        if (plannedDurationSeconds != null) 'plannedDurationSeconds': plannedDurationSeconds,
        if (estimatedPlaybackSeconds != null) 'estimatedPlaybackSeconds': estimatedPlaybackSeconds,
        if (timedSession) 'timedSession': true,
        if (elapsedSeconds != null) 'elapsedSeconds': elapsedSeconds,
        if (timerTransitions.isNotEmpty) 'timerTransitions': timerTransitions,
        'averageHeartRate': averageHeartRate,
        'maxHeartRate': maxHeartRate,
        'configuredMaxHeartRate': configuredMaxHeartRate,
        'aboveTargetSeconds': aboveTargetSeconds,
        'targetMeasuredSeconds': targetMeasuredSeconds,
        'zoneSeconds': {
          for (final entry in zoneSeconds.entries)
            entry.key.toString(): entry.value,
        },
        'tracks': tracks.map((track) => track.toJson()).toList(growable: false),
        // Store two integers rather than repeated field-name objects.
        // Old snapshots still load through the Map branch above.
        'heartRateSamples': [
          for (final sample in heartRateSamples)
            [sample.secondsFromStart, sample.bpm, if (sample.wallSecondsFromStart != null) sample.wallSecondsFromStart],
        ],
        'completed': completed,
        'name': name,
        'note': note,
      };
}

/// Real sensor reading sampled during playback, never inferred from music.
class SpinningHeartRateSample {
  final int secondsFromStart;
  final int bpm;
  final int? wallSecondsFromStart;
  int get exportSeconds => wallSecondsFromStart ?? secondsFromStart;

  const SpinningHeartRateSample({
    required this.secondsFromStart,
    required this.bpm,
    this.wallSecondsFromStart,
  });

  static SpinningHeartRateSample? fromJson(Map<String, dynamic> json) {
    final rawSeconds = json['secondsFromStart'];
    final rawBpm = json['bpm'];
    final seconds = rawSeconds is num ? rawSeconds.toInt() : null;
    final bpm = rawBpm is num ? rawBpm.toInt() : null;
    if (seconds == null || seconds < 0 ||
        bpm == null || bpm <= 0 || bpm >= 255) {
      return null;
    }
    return SpinningHeartRateSample(secondsFromStart: seconds, bpm: bpm);
  }

  Map<String, dynamic> toJson() => {
        'secondsFromStart': secondsFromStart,
        'bpm': bpm,
      };
}

class SpinningHistoryTrack {
  final String title;
  final String artist;

  const SpinningHistoryTrack({
    required this.title,
    required this.artist,
  });

  factory SpinningHistoryTrack.fromJson(Map<String, dynamic> json) =>
      SpinningHistoryTrack(
        title: json['title']?.toString() ?? '',
        artist: json['artist']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
      };
}

class SpinningSessionHistoryService {
  static const _key = 'spinning_session_history_v1';
  static const _maxEntries = 100;
  static const _recoveryKey = 'spinning_session_history_recovery_v1';

  // Serialize all read-modify-write operations, including across instances.
  // Concurrent session completion and note edits previously could overwrite
  // one another with an older history snapshot.
  static Future<void> _writeTail = Future<void>.value();

  Future<void> _enqueueWrite(Future<void> Function() action) {
    final pending = _writeTail.then((_) => action());
    // A failed save must be reported to its caller, but must not prevent
    // later saves from running.
    _writeTail = pending.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return pending;
  }

  Future<List<SpinningSessionHistoryEntry>> load() async {
    // When the history screen opens while a session is being saved, show
    // the fully written snapshot rather than the previous one.
    await _writeTail;
    return _readEntries(strict: false);
  }

  Future<List<SpinningSessionHistoryEntry>> _readEntries({
    required bool strict,
  }) async {
    final raw = await TrainingSecureStorage.readString(_key);
    if (raw == null || raw.isEmpty) {
      return const <SpinningSessionHistoryEntry>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException('Spinning-Historie hat kein Listenformat.');
      }
      final result = <SpinningSessionHistoryEntry>[];
      var damaged = false;
      for (final item in decoded) {
        try {
          if (item is! Map) {
            damaged = true;
            continue;
          }
          final entry = SpinningSessionHistoryEntry.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (entry.id.isNotEmpty) {
            result.add(entry);
          } else {
            damaged = true;
          }
        } catch (_) {
          damaged = true;
        }
      }
      // Preserve the original snapshot before any write can discard a
      // malformed entry. If the backup fails, refuse to overwrite it.
      if (damaged && strict) {
        await _preserveRecoverySnapshot(raw);
      }
      result.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      return result;
    } catch (_) {
      // The UI can show an empty view if an older snapshot is corrupt.
      // Writing must fail instead of silently replacing the saved data.
      if (strict) rethrow;
      return const <SpinningSessionHistoryEntry>[];
    }
  }

  Future<void> _preserveRecoverySnapshot(String raw) async {
    final previous = await TrainingSecureStorage.readList(_recoveryKey);
    if (previous.contains(raw)) return;
    await TrainingSecureStorage.writeList(_recoveryKey, [...previous, raw]);
  }

  /// Original damaged snapshots, retained separately for manual recovery.
  Future<List<String>> recoverySnapshots() async {
    await _writeTail;
    return List.unmodifiable(await TrainingSecureStorage.readList(_recoveryKey));
  }

  Future<void> _persist(List<SpinningSessionHistoryEntry> entries) async {
    await TrainingSecureStorage.writeString(
      _key,
      jsonEncode(entries.map((item) => item.toJson()).toList(growable: false)),
    );
  }

  Future<void> add(SpinningSessionHistoryEntry entry) => _enqueueWrite(() async {
        final entries = await _readEntries(strict: true);
        final next = <SpinningSessionHistoryEntry>[
          TrainingPrivacyService.allowed ? entry : entry.withoutHeartRate(),
          ...entries.where((item) => item.id != entry.id),
        ];
        if (next.length > _maxEntries) {
          next.removeRange(_maxEntries, next.length);
        }
        await _persist(next);
      });

  Future<void> updateDetails({
    required String id,
    required String name,
    required String note,
  }) =>
      _enqueueWrite(() async {
        final entries = await _readEntries(strict: true);
        final next = <SpinningSessionHistoryEntry>[
          for (final entry in entries)
            if (entry.id == id)
              SpinningSessionHistoryEntry(
                id: entry.id,
                startedAt: entry.startedAt,
                durationSeconds: entry.durationSeconds,
                plannedDurationSeconds: entry.plannedDurationSeconds,
                estimatedPlaybackSeconds: entry.estimatedPlaybackSeconds,
                timedSession: entry.timedSession,
                elapsedSeconds: entry.elapsedSeconds,
                timerTransitions: entry.timerTransitions,
                averageHeartRate: entry.averageHeartRate,
                maxHeartRate: entry.maxHeartRate,
                configuredMaxHeartRate: entry.configuredMaxHeartRate,
                zoneSeconds: entry.zoneSeconds,
                aboveTargetSeconds: entry.aboveTargetSeconds,
                targetMeasuredSeconds: entry.targetMeasuredSeconds,
                tracks: entry.tracks,
                heartRateSamples: entry.heartRateSamples,
                completed: entry.completed,
                name: name.trim(),
                note: note.trim(),
              )
            else
              entry,
        ];
        await _persist(next);
      });

  Future<void> clear() => _enqueueWrite(() async {
        await TrainingSecureStorage.delete(_key);
        await TrainingSecureStorage.delete(_recoveryKey);
      });
}
