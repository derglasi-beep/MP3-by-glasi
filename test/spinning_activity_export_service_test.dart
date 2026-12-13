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
}
