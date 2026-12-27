import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mp3_by_glasi/services/training_secure_storage.dart';
import 'package:mp3_by_glasi/services/training_privacy_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mp3_by_glasi/services/spinning_session_history_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await TrainingPrivacyService.initialize();
    await TrainingPrivacyService.setConsent(true);
  });

  SpinningSessionHistoryEntry session(int id) => SpinningSessionHistoryEntry(
        id: '$id',
        startedAt: DateTime.utc(2026, 12, 13).add(Duration(minutes: id)),
        durationSeconds: 1800,
        averageHeartRate: 135,
        maxHeartRate: 165,
        configuredMaxHeartRate: 185,
        zoneSeconds: const {1: 120, 2: 900, 3: 780},
        tracks: const [SpinningHistoryTrack(title: 'Track', artist: 'Artist')],
        heartRateSamples: const [
          SpinningHeartRateSample(secondsFromStart: 5, bpm: 115),
          SpinningHeartRateSample(secondsFromStart: 10, bpm: 120),
        ],
        completed: true,
      );

  test('planning snapshot survives reload, note edits and pulse removal', () async {
    final service = SpinningSessionHistoryService();
    final planned = SpinningSessionHistoryEntry.fromJson(session(11).toJson()
        ..['plannedDurationSeconds'] = 1860
        ..['estimatedPlaybackSeconds'] = 1780);
    await service.add(planned);
    await service.updateDetails(id: '11', name: 'Test', note: 'Notiz');
    final restored = (await service.load()).single;
    expect(restored.plannedDurationSeconds, 1860);
    expect(restored.estimatedPlaybackSeconds, 1780);
    expect(restored.goalDeviationSeconds, -60);
    expect(restored.estimateDeviationSeconds, 20);
    final stripped = restored.withoutHeartRate();
    expect(stripped.plannedDurationSeconds, 1860);
    expect(stripped.estimatedPlaybackSeconds, 1780);
    expect(stripped.averageHeartRate, isNull);
  });

  test('legacy history has no invented planning snapshot', () {
    final restored = SpinningSessionHistoryEntry.fromJson(session(12).toJson());
    expect(restored.plannedDurationSeconds, isNull);
    expect(restored.estimatedPlaybackSeconds, isNull);
    expect(restored.goalDeviationSeconds, isNull);
    expect(restored.estimateDeviationSeconds, isNull);
    expect(restored.toJson().containsKey('plannedDurationSeconds'), isFalse);
  });

  test('timed and stopped sessions do not report playlist prediction error', () {
    for (final raw in [
      session(13).toJson()..['timedSession'] = true,
      session(14).toJson()..['completed'] = false,
    ]) {
      raw['plannedDurationSeconds'] = 1860;
      raw['estimatedPlaybackSeconds'] = 1780;
      final restored = SpinningSessionHistoryEntry.fromJson(raw);
      expect(restored.goalDeviationSeconds, -60);
      expect(restored.estimateDeviationSeconds, isNull);
      final reloaded = SpinningSessionHistoryEntry.fromJson(restored.toJson());
      expect(reloaded.timedSession, restored.timedSession);
      expect(reloaded.estimateDeviationSeconds, isNull);
    }
  });

  test('invalid planning metadata does not discard an old session', () {
    final restored = SpinningSessionHistoryEntry.fromJson(session(15).toJson()
        ..['plannedDurationSeconds'] = -1
        ..['estimatedPlaybackSeconds'] = 'unknown');
    expect(restored.id, '15');
    expect(restored.plannedDurationSeconds, isNull);
    expect(restored.estimatedPlaybackSeconds, isNull);
  });

  test('new history uses compact pulse arrays and restores every sample', () async {
    final service = SpinningSessionHistoryService();
    await service.add(session(9));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('spinning_session_history_v1'), isFalse);
    final history = jsonDecode((await TrainingSecureStorage.readString('spinning_session_history_v1'))!)
        as List<dynamic>;
    final stored = (history.single as Map<String, dynamic>)['heartRateSamples'];
    expect(stored, [[5, 115], [10, 120]]);
    final loaded = (await service.load()).single;
    expect(loaded.heartRateSamples.length, 2);
    expect(loaded.heartRateSamples.first.secondsFromStart, 5);
    expect(loaded.heartRateSamples.last.bpm, 120);
  });

  test('legacy named pulse samples and mixed-format snapshots still load', () {
    final raw = session(1).toJson();
    raw['heartRateSamples'] = [
      {'secondsFromStart': 5, 'bpm': 115},
      [10, 120],
      [20, 260], // invalid bpm must not enter the real HR timeline
      [-1, 125],
      [30],
      {'secondsFromStart': 35, 'bpm': 135},
    ];
    final restored = SpinningSessionHistoryEntry.fromJson(raw);
    expect(restored.heartRateSamples.map((s) => s.secondsFromStart).toList(),
        [5, 10, 35]);
    expect(restored.heartRateSamples.map((s) => s.bpm).toList(),
        [115, 120, 135]);
  });

  test('long pulse timeline has much smaller JSON than legacy records', () {
    final samples = [
      for (var index = 0; index < 720; index++)
        SpinningHeartRateSample(secondsFromStart: index * 5, bpm: 120),
    ];
    final compact = session(1).toJson()
      ..['heartRateSamples'] = [
        for (final sample in samples) [sample.secondsFromStart, sample.bpm],
      ];
    final legacy = session(1).toJson()
      ..['heartRateSamples'] = [
        for (final sample in samples) sample.toJson(),
      ];
    expect(jsonEncode(compact).length, lessThan(jsonEncode(legacy).length ~/ 2));
    expect(
      SpinningSessionHistoryEntry.fromJson(compact).heartRateSamples.length,
      720,
    );
  });

  test('concurrent saves from separate instances retain every session', () async {
    final first = SpinningSessionHistoryService();
    final second = SpinningSessionHistoryService();
    await Future.wait([
      first.add(session(1)),
      second.add(session(2)),
      first.add(session(3)),
    ]);
    final entries = await second.load();
    expect(entries.map((entry) => entry.id).toSet(), {'1', '2', '3'});
    expect(entries.first.id, '3');
  });

  test('opening history during a save sees the completed write', () async {
    final writer = SpinningSessionHistoryService();
    final reader = SpinningSessionHistoryService();
    final save = writer.add(session(7));
    final loaded = reader.load();
    await save;
    final entries = await loaded;
    expect(entries.map((entry) => entry.id).toList(), ['7']);
  });

  test('editing a note while adding a session preserves both writes', () async {
    final first = SpinningSessionHistoryService();
    final second = SpinningSessionHistoryService();
    await first.add(session(1));
    await Future.wait([
      first.updateDetails(id: '1', name: 'Intervalle', note: 'Sehr gut'),
      second.add(session(2)),
    ]);
    final entries = await first.load();
    expect(entries.length, 2);
    final edited = entries.singleWhere((entry) => entry.id == '1');
    expect(edited.name, 'Intervalle');
    expect(edited.note, 'Sehr gut');
    expect(edited.heartRateSamples.length, 2);
    expect(edited.zoneSeconds[2], 900);
  });

  test('concurrent delete and add are ordered, not interleaved', () async {
    final first = SpinningSessionHistoryService();
    final second = SpinningSessionHistoryService();
    await first.add(session(1));
    await Future.wait([
      first.clear(),
      second.add(session(2)),
    ]);
    final entries = await first.load();
    expect(entries.map((entry) => entry.id).toList(), ['2']);
  });

  test('corrupt persisted history cannot be silently overwritten', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('spinning_session_history_v1', '{invalid json');
    final service = SpinningSessionHistoryService();
    expect(await service.load(), isEmpty);
    await expectLater(service.add(session(1)), throwsFormatException);
    expect(prefs.containsKey('spinning_session_history_v1'), isFalse);
    expect(await TrainingSecureStorage.readString('spinning_session_history_v1'), '{invalid json');
  });

  test('damaged entry does not hide intact sessions and is backed up', () async {
    final prefs = await SharedPreferences.getInstance();
    final broken = session(2).toJson()..['durationSeconds'] = 'broken';
    final raw = jsonEncode([session(1).toJson(), broken]);
    await prefs.setString('spinning_session_history_v1', raw);
    final service = SpinningSessionHistoryService();
    expect((await service.load()).map((entry) => entry.id), ['1']);
    await service.add(session(3));
    expect((await service.load()).map((entry) => entry.id), ['3', '1']);
    expect(await service.recoverySnapshots(), [raw]);
    await service.clear();
    expect(await service.recoverySnapshots(), isEmpty);
  });

  test('bad legacy pulse fields do not hide the rest of the session', () {
    final raw = session(1).toJson()..['heartRateSamples'] = [
      {'secondsFromStart': 'bad', 'bpm': 140},
      {'secondsFromStart': 10, 'bpm': 140},
    ];
    final restored = SpinningSessionHistoryEntry.fromJson(raw);
    expect(restored.heartRateSamples.single.bpm, 140);
  });

  test('new history timestamps preserve the instant in UTC', () {
    final raw = session(1).toJson();
    expect((raw['startedAt'] as String).endsWith('Z'), isTrue);
    expect(SpinningSessionHistoryEntry.fromJson(raw).startedAt,
        session(1).startedAt);
  });

  test('without opt-in a new session stores no health measurements', () async {
    await TrainingPrivacyService.setConsent(false);
    final service = SpinningSessionHistoryService();
    await service.add(session(1));
    final saved = (await service.load()).single;
    expect(saved.averageHeartRate, isNull);
    expect(saved.maxHeartRate, isNull);
    expect(saved.configuredMaxHeartRate, isNull);
    expect(saved.heartRateSamples, isEmpty);
    expect(saved.zoneSeconds, isEmpty);
    expect(saved.tracks, isNotEmpty);
  });

  test('withdrawal preserves previous encrypted history but blocks new health data', () async {
    final service = SpinningSessionHistoryService();
    await service.add(session(1));
    await TrainingPrivacyService.setConsent(false);
    await service.add(session(2));
    final entries = await service.load();
    expect(entries.first.heartRateSamples, isEmpty);
    expect(entries.last.heartRateSamples, isNotEmpty);
  });

  test('retains the newest one hundred sessions', () async {
    final service = SpinningSessionHistoryService();
    for (var i = 0; i < 105; i++) {
      await service.add(session(i));
    }
    final entries = await service.load();
    expect(entries.length, 100);
    expect(entries.first.id, '104');
    expect(entries.last.id, '5');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('spinning_session_history_v1'), isFalse);
    expect(jsonDecode((await TrainingSecureStorage.readString('spinning_session_history_v1'))!), isList);
  });
}
