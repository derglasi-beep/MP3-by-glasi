import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/spinning_activity_export_service.dart';
import 'package:mp3_by_glasi/services/spinning_session_history_service.dart';

void main() {
  final entry = SpinningSessionHistoryEntry(
    id: 'one',
    startedAt: DateTime.utc(2026, 12, 13, 16, 5),
    durationSeconds: 1800,
    averageHeartRate: 134,
    maxHeartRate: 158,
    configuredMaxHeartRate: 185,
    zoneSeconds: const {1: 100, 2: 1000, 3: 700},
    tracks: const [SpinningHistoryTrack(title: 'Example', artist: 'Artist')],
    completed: true,
    name: 'Indoor <Cycling> & more',
    note: 'Training mit HF',
  );
  final exporter = SpinningActivityExportService();

  test('TCX contains original session summary without synthetic samples', () {
    final tcx = exporter.tcx(entry);
    expect(tcx, contains('<Activity Sport="Biking">'));
    expect(tcx, contains('<TotalTimeSeconds>1800</TotalTimeSeconds>'));
    expect(tcx, contains('<AverageHeartRateBpm><Value>134</Value>'));
    expect(tcx, contains('<MaximumHeartRateBpm><Value>158</Value>'));
    expect(tcx, contains('Indoor &lt;Cycling&gt; &amp; more'));
    expect(tcx, isNot(contains('<Trackpoint>')));
    expect(tcx, isNot(contains('<Position>')));
  });

  test('TCX strips illegal XML controls but retains Unicode and line breaks', () {
    final raw = entry.toJson()
      ..['name'] = 'Training\u0000\u000B & 🚴'
      ..['note'] = 'Zeile 1\nZeile 2\uFFFE';
    final tcx = exporter.tcx(SpinningSessionHistoryEntry.fromJson(raw));
    expect(tcx, contains('Training &amp; 🚴'));
    expect(tcx, contains('Zeile 1\nZeile 2'));
    expect(tcx, isNot(contains('\u0000')));
    expect(tcx, isNot(contains('\u000B')));
    expect(tcx, isNot(contains('\uFFFE')));
  });

  int crc(Iterable<int> bytes) {
    var value = 0;
    for (final byte in bytes) {
      value ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        value = (value & 1) != 0
            ? (value >> 1) ^ 0xA001
            : value >> 1;
      }
    }
    return value & 0xFFFF;
  }

  int read16(List<int> data, int offset) =>
      data[offset] | (data[offset + 1] << 8);
  int read32(List<int> data, int offset) =>
      data[offset] | (data[offset + 1] << 8) |
      (data[offset + 2] << 16) | (data[offset + 3] << 24);

  test('FIT header length, CRC, and message definitions are consistent', () {
    final fit = exporter.fit(entry);
    expect(fit[0], 14);
    expect(ascii.decode(fit.sublist(8, 12)), '.FIT');
    expect(read32(fit, 4), fit.length - 16);
    expect(read16(fit, 12), crc(fit.sublist(0, 12)));
    expect(read16(fit, fit.length - 2),
        crc(fit.sublist(0, fit.length - 2)));
    final definitions = <int>[];
    final contentEnd = fit.length - 2;
    var at = 14;
    while (at < contentEnd) {
      final header = fit[at++];
      final local = header & 0x0F;
      if ((header & 0x40) != 0) {
        expect(header & 0x20, 0);
        final global = read16(fit, at + 2);
        final numFields = fit[at + 4];
        definitions.add(global);
        var size = 0;
        for (var field = 0; field < numFields; field++) {
          size += fit[at + 5 + field * 3 + 1];
        }
        at += 5 + numFields * 3;
        // A definition is immediately followed by its data message.
        expect(at, lessThan(contentEnd));
        expect(fit[at] & 0x0F, local);
        at += 1 + size;
      } else {
        // The only repeated data items are timestamp-only records and events.
        at += local == 1 ? 6 : local == 2 ? 4 : 0;
      }
    }
    expect(at, contentEnd);
    expect(definitions, containsAllInOrder([0, 21, 20, 19, 18, 34]));
  });

  /// Small independent FIT message decoder for verifying field numbers,
  /// values and record boundaries (not only the exported CRC).
  List<({int global, Map<int, int> fields})> decodeFit(List<int> fit) {
    final definitions = <int, ({
      int global,
      List<({int field, int size})> fields
    })>{};
    final messages = <({int global, Map<int, int> fields})>[];
    final contentEnd = fit.length - 2;
    var at = fit[0];
    while (at < contentEnd) {
      final header = fit[at++];
      final local = header & 0x0F;
      if ((header & 0x40) != 0) {
        final global = read16(fit, at + 2);
        final count = fit[at + 4];
        final fields = <({int field, int size})>[];
        for (var field = 0; field < count; field++) {
          fields.add((
            field: fit[at + 5 + field * 3],
            size: fit[at + 6 + field * 3],
          ));
        }
        definitions[local] = (global: global, fields: fields);
        at += 5 + count * 3;
      } else {
        final definition = definitions[local]!;
        final values = <int, int>{};
        for (final field in definition.fields) {
          var value = 0;
          for (var byte = 0; byte < field.size; byte++) {
            value |= fit[at++] << (8 * byte);
          }
          values[field.field] = value;
        }
        messages.add((global: definition.global, fields: values));
      }
    }
    expect(at, contentEnd);
    return messages;
  }

  test('FIT activity fields use manual / activity / stop enums', () {
    final messages = decodeFit(exporter.fit(entry));
    final activity = messages.singleWhere((message) => message.global == 34);
    expect(activity.fields[1], 1); // num_sessions
    expect(activity.fields[2], 0); // manual activity
    expect(activity.fields[3], 26); // event activity
    expect(activity.fields[4], 1); // stop
    final session = messages.singleWhere((message) => message.global == 18);
    expect(session.fields[5], 2); // cycling
    expect(session.fields[6], 6); // indoor cycling
    expect(session.fields[7], 1800000); // timer ms
    expect(session.fields[16], 134); // average HR summary
    expect(session.fields[17], 158); // max HR summary
  });

  test('FIT records contain only genuinely recorded HR samples', () {
    final withSamples = SpinningSessionHistoryEntry(
      id: 'real-sensor',
      startedAt: entry.startedAt,
      durationSeconds: 30,
      averageHeartRate: 134,
      maxHeartRate: 158,
      configuredMaxHeartRate: 185,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
      heartRateSamples: const [
        SpinningHeartRateSample(secondsFromStart: 5, bpm: 132),
        SpinningHeartRateSample(secondsFromStart: 10, bpm: 140),
      ],
    );
    final records = decodeFit(exporter.fit(withSamples))
        .where((message) => message.global == 20)
        .toList();
    expect(records.length, 2);
    expect(records.map((record) => record.fields[3]).toList(), [132, 140]);

    final legacyRecords = decodeFit(exporter.fit(entry))
        .where((message) => message.global == 20)
        .toList();
    expect(legacyRecords, isNotEmpty);
    for (final record in legacyRecords) {
      expect(record.fields.containsKey(3), false);
    }
  });

  test('FIT exports stored HR-zone duration and boundaries', () {
    final file = exporter.fit(entry);
    final messages = decodeFit(file);
    final zone = messages.singleWhere((message) => message.global == 216);
    expect(zone.fields[0], 18); // referenced FIT session message
    expect(zone.fields[1], 0); // first session
    final session = messages.singleWhere((message) => message.global == 18);
    expect(session.fields.containsKey(65), true);
    // Decode raw zone array by finding its definition (24-byte field).
    var zoneDefinition = -1;
    for (var index = 14; index + 6 < file.length - 2; index++) {
      if (file[index] == 0x46 &&
          file[index + 1] == 0 &&
          file[index + 2] == 0 &&
          file[index + 3] == 216 &&
          file[index + 4] == 0 &&
          file[index + 5] == 4) {
        zoneDefinition = index;
        break;
      }
    }
    expect(zoneDefinition, greaterThan(0));
    expect(read16(file, zoneDefinition + 3), 216);
    final count = file[zoneDefinition + 5];
    expect(count, 4);
    final dataStart = zoneDefinition + 6 + count * 3;
    expect(file[dataStart], 6);
    final zoneTimes = <int>[
      for (var index = 0; index < 6; index++)
        read32(file, dataStart + 1 + 4 + 4 * index),
    ];
    expect(zoneTimes, [0, 100000, 1000000, 700000, 0, 0]);
    final boundaries = file.sublist(dataStart + 1 + 4 + 24,
        dataStart + 1 + 4 + 24 + 5);
    expect(boundaries, [111, 130, 148, 167, 254]);
    expect(read16(file, file.length - 2),
        crc(file.sublist(0, file.length - 2)));
  });

  test('FIT omits zone boundaries when HFmax is unknown', () {
    final missingMax = SpinningSessionHistoryEntry(
      id: 'legacy',
      startedAt: entry.startedAt,
      durationSeconds: 100,
      averageHeartRate: 123,
      maxHeartRate: 155,
      configuredMaxHeartRate: null,
      zoneSeconds: const {1: 20, 2: 40},
      tracks: const [],
      completed: true,
    );
    expect(decodeFit(exporter.fit(missingMax))
        .where((message) => message.global == 216), isEmpty);
  });

  test('real pulse samples appear in FIT and TCX exports', () {
    final recorded = SpinningSessionHistoryEntry(
      id: 'samples',
      startedAt: entry.startedAt,
      durationSeconds: 30,
      averageHeartRate: 135,
      maxHeartRate: 155,
      configuredMaxHeartRate: 185,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
      heartRateSamples: const [
        SpinningHeartRateSample(secondsFromStart: 5, bpm: 132),
        SpinningHeartRateSample(secondsFromStart: 10, bpm: 140),
      ],
    );
    final tcx = exporter.tcx(recorded);
    expect('<Trackpoint>'.allMatches(tcx).length, 2);
    expect(tcx, contains('<HeartRateBpm><Value>132</Value>'));
    final fit = exporter.fit(recorded);
    expect(ascii.decode(fit.sublist(8, 12)), '.FIT');
    expect(read16(fit, fit.length - 2),
        crc(fit.sublist(0, fit.length - 2)));
  });

  test('history serialization keeps genuine pulse samples', () {
    final source = SpinningSessionHistoryEntry(
      id: 'samples',
      startedAt: entry.startedAt,
      durationSeconds: 100,
      averageHeartRate: 135,
      maxHeartRate: 155,
      configuredMaxHeartRate: 185,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
      heartRateSamples: const [
        SpinningHeartRateSample(secondsFromStart: 10, bpm: 137),
      ],
    );
    final loaded = SpinningSessionHistoryEntry.fromJson(source.toJson());
    expect(loaded.heartRateSamples.length, 1);
    expect(loaded.heartRateSamples.first.secondsFromStart, 10);
    expect(loaded.heartRateSamples.first.bpm, 137);
  });

  test('CSV lists only real pulse readings in chronological order', () {
    final recorded = SpinningSessionHistoryEntry(
      id: 'long-session',
      startedAt: entry.startedAt,
      durationSeconds: 5400,
      averageHeartRate: 134,
      maxHeartRate: 158,
      configuredMaxHeartRate: 200,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
      heartRateSamples: const [
        SpinningHeartRateSample(secondsFromStart: 3661, bpm: 142),
        SpinningHeartRateSample(secondsFromStart: 5, bpm: 120),
        SpinningHeartRateSample(secondsFromStart: 5500, bpm: 145),
      ],
    );
    final csv = exporter.pulseTimelineCsv(recorded);
    expect(csv, contains('Trainingssekunde;Trainingszeit;Puls bpm;Puls % HFmax'));
    expect(csv, contains('5;00:00:05;120;60'));
    expect(csv, contains('3661;01:01:01;142;71'));
    expect(csv, isNot(contains('5500;')));
    expect(csv.indexOf('5;00:00:05'), lessThan(csv.indexOf('3661;01:01:01')));
    expect(csv, contains('\r\n'));
  });

  test('CSV does not invent pulse or HFmax percentage for legacy sessions', () {
    final legacy = SpinningSessionHistoryEntry(
      id: 'old-session',
      startedAt: entry.startedAt,
      durationSeconds: 100,
      averageHeartRate: 120,
      maxHeartRate: 150,
      configuredMaxHeartRate: null,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
    );
    expect(exporter.pulseTimelineCsv(legacy),
        'Trainingssekunde;Trainingszeit;Puls bpm;Puls % HFmax');
  });

  test('missing heart-rate data is never synthesized', () {
    final noHr = SpinningSessionHistoryEntry(
      id: 'no-hr',
      startedAt: DateTime.utc(2026, 1, 1),
      durationSeconds: 120,
      averageHeartRate: null,
      maxHeartRate: null,
      configuredMaxHeartRate: null,
      zoneSeconds: const {},
      tracks: const [],
      completed: false,
    );
    expect(exporter.tcx(noHr), isNot(contains('HeartRateBpm')));
    expect(exporter.fit(noHr), isNotEmpty);
  });

  test('paused workout preserves actual pulse timestamps and active duration', () {
    final paused = SpinningSessionHistoryEntry(
      id: 'paused',
      startedAt: DateTime.utc(2026, 12, 20, 20),
      durationSeconds: 120,
      elapsedSeconds: 180,
      timerTransitions: const [0, 60, 120, 180],
      averageHeartRate: 140,
      maxHeartRate: 150,
      configuredMaxHeartRate: 185,
      zoneSeconds: const {},
      tracks: const [],
      completed: true,
      heartRateSamples: const [
        SpinningHeartRateSample(secondsFromStart: 10, bpm: 130,
            wallSecondsFromStart: 10),
        SpinningHeartRateSample(secondsFromStart: 90, bpm: 150,
            wallSecondsFromStart: 150),
      ],
    );
    final restored = SpinningSessionHistoryEntry.fromJson(paused.toJson());
    expect(restored.totalElapsedSeconds, 180);
    expect(restored.pauseSeconds, 60);
    expect(restored.timerTransitions, [0, 60, 120, 180]);
    expect(entry.pauseSeconds, isNull);
    expect(restored.durationSeconds, 120);
    expect(restored.heartRateSamples.last.exportSeconds, 150);
    final tcx = exporter.tcx(restored);
    expect(tcx, contains('<TotalTimeSeconds>120</TotalTimeSeconds>'));
    expect(tcx, contains('2026-12-20T20:02:30.000Z'));
    final messages = decodeFit(exporter.fit(restored));
    final events = messages.where((m) => m.global == 21).toList();
    expect(events.map((m) => m.fields[1]).toList(), [0, 1, 0, 1]);
    final start = events.first.fields[253]!;
    expect(events.map((m) => m.fields[253]! - start).toList(), [0, 60, 120, 180]);
    final summary = messages.singleWhere((m) => m.global == 18);
    expect(summary.fields[7], 180000);
    expect(summary.fields[8], 120000);
    expect(messages.where((m) => m.global == 20).last.fields[253],
        summary.fields[2]! + 150);
  });
}
