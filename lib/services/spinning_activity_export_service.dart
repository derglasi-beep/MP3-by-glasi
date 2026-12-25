import 'dart:convert';
import 'dart:typed_data';

import 'spinning_session_history_service.dart';

/// Exports indoor cycling workout summaries without inventing GPS positions,
/// cadence, distance, calories, or per-second heart-rate measurements.
class SpinningActivityExportService {
  static const _fitEpochUnixSeconds = 631065600; // 1989-12-31 00:00 UTC

  /// Semicolon-delimited measured pulse timeline for spreadsheets.
  /// Only the actual BLE samples are listed; missing sensor intervals are
  /// not interpolated into made-up values.
  String pulseTimelineCsv(SpinningSessionHistoryEntry entry) {
    final samples = entry.heartRateSamples
        .where((sample) =>
            sample.secondsFromStart >= 0 &&
            sample.secondsFromStart <= entry.durationSeconds &&
            sample.bpm > 0 &&
            sample.bpm < 255)
        .toList()
      ..sort((a, b) => a.secondsFromStart.compareTo(b.secondsFromStart));
    final output = StringBuffer(
      'Trainingssekunde;Trainingszeit;Puls bpm;Puls % HFmax',
    );
    final maxHr = entry.configuredMaxHeartRate;
    for (final sample in samples) {
      final seconds = sample.secondsFromStart;
      final hours = seconds ~/ 3600;
      final minutes = (seconds % 3600) ~/ 60;
      final remainder = seconds % 60;
      final clock = '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${remainder.toString().padLeft(2, '0')}';
      final percent = maxHr != null && maxHr > 0
          ? (sample.bpm * 100 / maxHr).round().toString()
          : '';
      output.write('\r\n$seconds;$clock;${sample.bpm};$percent');
    }
    return output.toString();
  }

  String tcx(SpinningSessionHistoryEntry entry) {
    final start = entry.startedAt.toUtc();
    final duration = entry.durationSeconds < 0 ? 0 : entry.durationSeconds;
    final id = start.toIso8601String();
    final avgHr = entry.averageHeartRate;
    final maxHr = entry.maxHeartRate;
    final notes = [entry.name, entry.note]
        .where((text) => text.trim().isNotEmpty)
        .join(' — ');
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<TrainingCenterDatabase '
          'xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2" '
          'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
          'xsi:schemaLocation="http://www.garmin.com/xmlschemas/'
          'TrainingCenterDatabase/v2 '
          'http://www.garmin.com/xmlschemas/TrainingCenterDatabasev2.xsd">')
      ..writeln('  <Activities>')
      ..writeln('    <Activity Sport="Biking">')
      ..writeln('      <Id>$id</Id>')
      ..writeln('      <Lap StartTime="$id">')
      ..writeln('        <TotalTimeSeconds>$duration</TotalTimeSeconds>')
      ..writeln('        <DistanceMeters>0.0</DistanceMeters>')
      // TCX Lap requires calories; zero means unavailable, not estimated.
      ..writeln('        <Calories>0</Calories>');
    if (avgHr != null && avgHr > 0) {
      buffer.writeln(
        '        <AverageHeartRateBpm><Value>$avgHr</Value></AverageHeartRateBpm>',
      );
    }
    if (maxHr != null && maxHr > 0) {
      buffer.writeln(
        '        <MaximumHeartRateBpm><Value>$maxHr</Value></MaximumHeartRateBpm>',
      );
    }
    buffer
      ..writeln('        <Intensity>Active</Intensity>')
      ..writeln('        <TriggerMethod>Manual</TriggerMethod>');
    final recorded = entry.heartRateSamples
        .where((sample) =>
            sample.secondsFromStart >= 0 &&
            sample.secondsFromStart <= duration &&
            sample.exportSeconds >= 0 &&
            sample.exportSeconds <= entry.totalElapsedSeconds &&
            sample.bpm > 0 && sample.bpm < 255)
        .toList()
      ..sort((a, b) => a.secondsFromStart.compareTo(b.secondsFromStart));
    if (recorded.isNotEmpty) {
      buffer.writeln('        <Track>');
      for (final sample in recorded) {
        final time = start
            .add(Duration(seconds: sample.exportSeconds))
            .toIso8601String();
        buffer
          ..writeln('          <Trackpoint>')
          ..writeln('            <Time>$time</Time>')
          ..writeln('            <HeartRateBpm><Value>${sample.bpm}'
              '</Value></HeartRateBpm>')
          ..writeln('          </Trackpoint>');
      }
      buffer.writeln('        </Track>');
    }
    buffer.writeln('      </Lap>');
    if (notes.isNotEmpty) {
      buffer.writeln('      <Notes>${_xmlEscape(notes)}</Notes>');
    }
    buffer
      ..writeln('      <Creator xsi:type="Application_t">')
      ..writeln('        <Name>MP3 by Glasi</Name>')
      ..writeln('        <Build><Version><VersionMajor>0</VersionMajor>'
          '<VersionMinor>5</VersionMinor></Version></Build>')
      ..writeln('        <LangID>de</LangID><PartNumber>MP3-GLASI</PartNumber>')
      ..writeln('      </Creator>')
      ..writeln('    </Activity>')
      ..writeln('  </Activities>')
      ..writeln('</TrainingCenterDatabase>');
    return buffer.toString();
  }

  String _xmlEscape(String value) => String.fromCharCodes(
        value.runes.where((code) =>
            code == 0x9 || code == 0xA || code == 0xD ||
            (code >= 0x20 && code <= 0xD7FF) ||
            (code >= 0xE000 && code <= 0xFFFD) ||
            (code >= 0x10000 && code <= 0x10FFFF)),
      )
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// Writes a FIT Activity file with valid definitions, timestamp-only records,
  /// start/stop events, lap/session summaries and CRC. Never synthesizes HR
  /// samples; existing history stores only aggregate HR values.
  Uint8List fit(SpinningSessionHistoryEntry entry) {
    final duration = entry.durationSeconds < 0 ? 0 : entry.durationSeconds;
    final start = _fitTime(entry.startedAt);
    final wallDuration = entry.totalElapsedSeconds.clamp(0, 4294967).toInt();
    final end = start + wallDuration;
    final elapsedMillis = wallDuration * 1000;
    final timerMillis = duration * 1000;
    final bytes = BytesBuilder(copy: false);

    void definition(int local, int global, List<({int num, int size, int type})> fields) {
      bytes.add([0x40 | local, 0, 0, global & 255, (global >> 8) & 255,
        fields.length]);
      for (final field in fields) {
        bytes.add([field.num, field.size, field.type]);
      }
    }

    void data(int local, List<List<int>> fields) {
      bytes.add([local]);
      for (final field in fields) {
        bytes.add(field);
      }
    }

    List<int> u8(int value) => [value & 255];
    List<int> u16(int value) => [value & 255, (value >> 8) & 255];
    List<int> u32(int value) => [
      value & 255, (value >> 8) & 255, (value >> 16) & 255,
      (value >> 24) & 255,
    ];
    // Base types: enum=0, uint8=2, uint16=132, uint32=134.
    // 0 file_id
    definition(0, 0, [
      (num: 0, size: 1, type: 0), // activity
      (num: 1, size: 2, type: 132), // manufacturer: development
      (num: 2, size: 2, type: 132), // app product identifier
      (num: 3, size: 4, type: 140), // local export serial (uint32z)
      (num: 4, size: 4, type: 134), // creation time
    ]);
    // Distinct per workout, avoiding duplicate file identity on import.
    data(0, [u8(4), u16(255), u16(1), u32(start == 0 ? 1 : start), u32(start)]);

    // 21 event: timer start
    definition(1, 21, [
      (num: 253, size: 4, type: 134),
      (num: 0, size: 1, type: 0),
      (num: 1, size: 1, type: 0),
    ]);
    // Older sessions have no exact interruption timestamps. Do not infer them.
    final transitions = entry.timerTransitions;
    final validTransitions = transitions.length >= 2 &&
        transitions.length.isEven &&
        transitions.first == 0 &&
        transitions.last <= wallDuration &&
        List.generate(transitions.length - 1, (i) => i)
            .every((i) => transitions[i] <= transitions[i + 1]);
    final timerEvents = validTransitions ? transitions : [0, wallDuration];
    var nextEvent = 0;
    void emitEventsThrough(int seconds) {
      while (nextEvent < timerEvents.length && timerEvents[nextEvent] <= seconds) {
        data(1, [u32(start + timerEvents[nextEvent]), u8(0),
          u8(nextEvent.isEven ? 0 : 1)]);
        nextEvent++;
      }
    }
    emitEventsThrough(0);

    // FIT Activity files expect Record messages. Only attach actual HR
    // samples when they were recorded; old sessions get time markers only.
    final samples = entry.heartRateSamples
        .where((sample) =>
            sample.secondsFromStart >= 0 &&
            sample.secondsFromStart <= duration &&
            sample.exportSeconds >= 0 &&
            sample.exportSeconds <= wallDuration &&
            sample.bpm > 0 &&
            sample.bpm < 255)
        .toList()
      ..sort((a, b) => a.secondsFromStart.compareTo(b.secondsFromStart));
    if (samples.isEmpty) {
      definition(2, 20, [(num: 253, size: 4, type: 134)]);
      data(2, [u32(start)]);
      emitEventsThrough(wallDuration);
      if (duration > 0) data(2, [u32(end)]);
    } else {
      definition(2, 20, [
        (num: 253, size: 4, type: 134),
        (num: 3, size: 1, type: 2), // recorded heart rate
      ]);
      for (final sample in samples) {
        emitEventsThrough(sample.exportSeconds);
        data(2, [u32(start + sample.exportSeconds), u8(sample.bpm)]);
      }
    }

    // Flush remaining actual timer transitions before lap/session summaries.
    emitEventsThrough(wallDuration);

    // 19 lap. Scaled uint32 durations are milliseconds.
    final lapFields = <({int num, int size, int type})>[
      (num: 253, size: 4, type: 134),
      (num: 2, size: 4, type: 134),
      (num: 7, size: 4, type: 134),
      (num: 8, size: 4, type: 134),
      (num: 0, size: 1, type: 0),
      (num: 1, size: 1, type: 0),
      (num: 15, size: 1, type: 2),
      (num: 16, size: 1, type: 2),
    ];
    definition(3, 19, lapFields);
    data(3, [
      u32(end), u32(start), u32(elapsedMillis), u32(timerMillis),
      u8(9), u8(1), // lap / stop
      u8(_validHeartRate(entry.averageHeartRate)),
      u8(_validHeartRate(entry.maxHeartRate)),
    ]);

    // Legacy history may only have a summary. Reuse real zone times if
    // available, including below-zone-1 = 0 (not tracked separately).
    final zoneTotal = entry.zoneSeconds.values.fold<int>(
      0,
      (total, seconds) => total + (seconds > 0 ? seconds : 0),
    );
    final configuredMax = entry.configuredMaxHeartRate;
    final hasZones = zoneTotal > 0 && configuredMax != null &&
        configuredMax > 0 && configuredMax < 255;
    final zoneTimes = <int>[
      0, // below zone 1, not separately recorded
      for (var zone = 1; zone <= 5; zone++)
        ((entry.zoneSeconds[zone] ?? 0).clamp(0, duration)).toInt() * 1000,
    ];

    // 18 session: indoor cycling (sport=2, sub_sport=6).
    definition(4, 18, [
      (num: 253, size: 4, type: 134),
      (num: 2, size: 4, type: 134),
      (num: 7, size: 4, type: 134),
      (num: 8, size: 4, type: 134),
      (num: 5, size: 1, type: 0),
      (num: 6, size: 1, type: 0),
      (num: 0, size: 1, type: 0),
      (num: 1, size: 1, type: 0),
      (num: 16, size: 1, type: 2),
      (num: 17, size: 1, type: 2),
      if (hasZones) (num: 65, size: 24, type: 134),
    ]);
    data(4, [
      u32(end), u32(start), u32(elapsedMillis), u32(timerMillis),
      u8(2), u8(6), u8(8), u8(1), // cycling / indoor / session / stop
      u8(_validHeartRate(entry.averageHeartRate)),
      u8(_validHeartRate(entry.maxHeartRate)),
      if (hasZones) [
        for (final millis in zoneTimes) ...u32(millis),
      ],
    ]);

    // 216 time_in_zone: time distributions and boundaries are from the
    // recorded workout, not guessed from its average heart rate. Zone 1
    // covers <60% HFmax; zones 2–5 begin at 60/70/80/90%.
    if (hasZones) {
      final boundaries = <int>[
        for (final percent in [60, 70, 80, 90])
          (configuredMax * percent / 100).round().clamp(1, 254).toInt(),
        254,
      ];
      definition(6, 216, [
        (num: 0, size: 2, type: 132), // referenced message: session
        (num: 1, size: 2, type: 132), // session index: 0
        (num: 2, size: 24, type: 134), // six uint32 times, scale 1000
        (num: 6, size: 5, type: 2), // zone upper boundaries in bpm
      ]);
      data(6, [
        u16(18),
        u16(0),
        [for (final millis in zoneTimes) ...u32(millis)],
        boundaries,
      ]);
    }

    // 34 activity: total time and a single completed workout.
    definition(5, 34, [
      (num: 253, size: 4, type: 134),
      (num: 0, size: 4, type: 134),
      (num: 1, size: 2, type: 132),
      (num: 2, size: 1, type: 0),
      (num: 3, size: 1, type: 0),
      (num: 4, size: 1, type: 0),
    ]);
    // Activity type=manual (0), event=activity (26), event_type=stop (1).
    data(5, [u32(end), u32(timerMillis), u16(1), u8(0), u8(26), u8(1)]);

    final dataBytes = bytes.toBytes();
    final header = BytesBuilder()
      ..add([14, 0x10, 0, 0])
      ..add(u32(dataBytes.length))
      ..add(ascii.encode('.FIT'));
    final headerBytes = header.toBytes();
    header.add(u16(_crc(headerBytes)));
    final file = BytesBuilder()
      ..add(header.toBytes())
      ..add(dataBytes);
    final fileBytes = file.toBytes();
    file.add(u16(_crc(fileBytes)));
    return file.toBytes();
  }

  int _validHeartRate(int? bpm) =>
      bpm == null || bpm <= 0 || bpm >= 255 ? 255 : bpm;

  int _fitTime(DateTime time) {
    final seconds = time.toUtc().millisecondsSinceEpoch ~/ 1000 -
        _fitEpochUnixSeconds;
    return seconds < 0 ? 0 : seconds;
  }

  /// FIT SDK CRC-16, polynomial 0xA001 (reflected).
  int _crc(List<int> data) {
    var crc = 0;
    for (final byte in data) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1;
      }
    }
    return crc & 0xFFFF;
  }
}
