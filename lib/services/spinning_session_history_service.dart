import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class SpinningSessionHistoryEntry {
  final String id;
  final DateTime startedAt;
  final int durationSeconds;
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': startedAt.toIso8601String(),
        'durationSeconds': durationSeconds,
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
        'heartRateSamples': heartRateSamples
            .map((sample) => sample.toJson()).toList(growable: false),
        'completed': completed,
        'name': name,
        'note': note,
      };
}

/// Real sensor reading sampled during playback, never inferred from music.
class SpinningHeartRateSample {
  final int secondsFromStart;
  final int bpm;

  const SpinningHeartRateSample({
    required this.secondsFromStart,
    required this.bpm,
  });

  static SpinningHeartRateSample? fromJson(Map<String, dynamic> json) {
    final seconds = (json['secondsFromStart'] as num?)?.toInt();
    final bpm = (json['bpm'] as num?)?.toInt();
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

  Future<List<SpinningSessionHistoryEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      return const <SpinningSessionHistoryEntry>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const <SpinningSessionHistoryEntry>[];
      }

      final result = <SpinningSessionHistoryEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          final entry = SpinningSessionHistoryEntry.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (entry.id.isNotEmpty) result.add(entry);
        }
      }
      result.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      return result;
    } catch (_) {
      return const <SpinningSessionHistoryEntry>[];
    }
  }

  Future<void> add(SpinningSessionHistoryEntry entry) async {
    final entries = await load();
    final next = <SpinningSessionHistoryEntry>[
      entry,
      ...entries.where((item) => item.id != entry.id),
    ];
    if (next.length > _maxEntries) {
      next.removeRange(_maxEntries, next.length);
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(next.map((item) => item.toJson()).toList(growable: false)),
    );
  }

  Future<void> updateDetails({
    required String id,
    required String name,
    required String note,
  }) async {
    final entries = await load();
    final next = <SpinningSessionHistoryEntry>[
      for (final entry in entries)
        if (entry.id == id)
          SpinningSessionHistoryEntry(
            id: entry.id,
            startedAt: entry.startedAt,
            durationSeconds: entry.durationSeconds,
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

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(next.map((item) => item.toJson()).toList(growable: false)),
    );
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
