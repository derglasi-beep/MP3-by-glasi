import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/models/track.dart';
import 'package:mp3_by_glasi/services/spreadsheet_csv.dart';
import 'package:mp3_by_glasi/services/spinning_playlist_service.dart';
import 'package:mp3_by_glasi/services/spinning_session_controller.dart';
import 'package:mp3_by_glasi/services/spinning_transfer_service.dart';

void main() {
  test('Unicode metadata matches only the intended title without IDs', () {
    const library = [
      Track(id: 'a', path: '/a.mp3', title: 'Музыка', artist: 'Группа', album: 'Альбом'),
      Track(id: 'b', path: '/b.mp3', title: '音楽', artist: '歌手', album: '曲集'),
    ];
    const raw = 'Interpret;Album;Titel;Spinning;Warm-up;Aufbau;Belastung;Peak;Erholung;Cool-down\r\n'
        '歌手;曲集;音楽;1;0;1;0;0;0;0\r\n';
    final result = SpinningTransferService().importLibraryCsv(raw, library);
    expect(result.selected, {'b': true});
    expect(result.phases['b'], {SpinningPhase.build});
  });

  test('formula-like metadata is protected and round trips', () {
    const track = Track(id: '@id', path: '/song.mp3', title: '=1+1',
      artist: ' +Artist', album: "'Album");
    final service = SpinningTransferService();
    final csv = service.exportLibraryCsv(library: [track],
      spinningTrackIds: {track.id}, phasesByTrackId: {});
    expect(csv, contains('"\'=1+1"'));
    expect(csv, contains('"\'@id"'));
    expect(service.importLibraryCsv(csv, [track]).selected, {'@id': true});
    for (final text in ['=1+1', '+1', '-1', '@SUM(A1)', '  =1', '\tfoo', "'name"]) {
      expect(SpreadsheetCsv.restore(SpreadsheetCsv.protect(text)), text);
      expect(SpreadsheetCsv.protect(text).startsWith("'"), isTrue);
    }
    expect(SpreadsheetCsv.cell(-1), '-1');
  });

  test('CSV round trip retains all tracks and editable phase flags', () {
    final library = <Track>[
      const Track(
        id: 'song-1', path: r'C:\Musik\A;B.mp3', title: 'A; "B"',
        artist: 'Künstler', album: 'Ein Album', bpm: 122,
      ),
      const Track(
        id: 'song-2', path: '/music/other.mp3', title: 'Weitere Musik',
        artist: 'Andere', album: 'Album',
      ),
    ];
    final service = SpinningTransferService();
    final csv = service.exportLibraryCsv(
      library: library,
      spinningTrackIds: {'song-1'},
      phasesByTrackId: {
        'song-1': {SpinningPhase.build, SpinningPhase.peak},
      },
    );
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(SpinningTransferService.csvColumns.take(6), [
      'Interpret', 'Album', 'Titel', 'DauerSekunden', 'BPM', 'Spinning',
    ]);
    expect(SpinningTransferService.csvColumns.skip(12), ['ID', 'Pfad']);
    expect(csv, contains('"A; ""B"""'));
    final result = service.importLibraryCsv(csv, library);
    expect(result.matchedCount, 2);
    expect(result.unmatched, isEmpty);
    expect(result.selected, {'song-1': true, 'song-2': false});
    expect(result.phases['song-1'], {
      SpinningPhase.build, SpinningPhase.peak,
    });
    expect(result.phases['song-2'], isEmpty);
  });

  test('CSV import applies edited flags without changing metadata', () {
    const track = Track(
      id: 'song', path: '/music/song.mp3',
      title: 'Song', artist: 'Artist', bpm: 120,
    );
    final service = SpinningTransferService();
    final csv = service.exportLibraryCsv(
      library: [track],
      spinningTrackIds: {},
      phasesByTrackId: {},
    );
    // Edit only the Spinning and phase columns, as one would in Excel.
    final lines = csv.trim().split('\r\n');
    final last = lines.last;
    final cells = last.split(';');
    cells[5] = '"1"';
    cells[8] = '"1"';
    cells[10] = '"1"';
    final edited = '${lines.first}\r\n${cells.join(';')}\r\n';
    final result = service.importLibraryCsv(edited, [track]);
    expect(result.selected['song'], isTrue);
    expect(result.phases['song'], {
      SpinningPhase.load, SpinningPhase.recovery,
    });
    expect(track.bpm, 120);
  });


  test('Excel CSV with sep directive and omitted technical columns imports', () {
    final library = [
      const Track(
        id: 'first', path: '/music/first.mp3', title: 'Song A',
        artist: 'Künstler', album: 'Album A', bpm: 125,
      ),
    ];
    final csv = [
      'sep=;',
      '"Interpret";"Album";"Titel";"DauerSekunden";"BPM";'
          '"Spinning";"Warm-up";"Aufbau";"Belastung";"Peak";'
          '"Erholung";"Cool-down"',
      '"Künstler";"Album A";"Song A";"180";"125";'
          '"1";"0";"1";"0";"1";"0";"0"',
    ].join('\r\n');
    final result = SpinningTransferService().importLibraryCsv(csv, library);
    expect(result.matchedCount, 1);
    expect(result.selected['first'], isTrue);
    expect(result.phases['first'], {SpinningPhase.build, SpinningPhase.peak});
  });

  test('CSV missing an editable phase header names the missing column', () {
    const csv = 'Interpret;Album;Titel;Spinning;Warm-up\r\n'
        'A;B;C;1;1\r\n';
    expect(
      () => SpinningTransferService().importLibraryCsv(csv, const []),
      throwsA(isA<FormatException>().having(
        (exception) => exception.message, 'message', contains('Aufbau'),
      )),
    );
  });

  test('heart-training pulse targets stay moderate throughout the session', () {
    final expected = <SpinningPhase, ({int min, int max})>{
      SpinningPhase.warmup: (min: 60, max: 65),
      SpinningPhase.build: (min: 65, max: 69),
      SpinningPhase.recovery: (min: 60, max: 69),
      SpinningPhase.load: (min: 70, max: 79),
      SpinningPhase.peak: (min: 80, max: 85),
      SpinningPhase.cooldown: (min: 60, max: 65),
    };

    for (final phase in SpinningPhase.values) {
      expect(
        SpinningPlaylistService.heartRateRange(
          SpinningTrainingProfile.heartRate,
          phase,
        ),
        expected[phase],
      );
    }

    expect(
      SpinningPlaylistService.heartRateRange(
        SpinningTrainingProfile.cadence,
        SpinningPhase.peak,
      ).max,
      95,
    );
  });

  test('all standard Spinning curves build effort before the first peak', () {
    for (final profile in SpinningTrainingProfile.values) {
      final planner = SpinningPlaylistService();
      for (var attempt = 0; attempt < 30; attempt++) {
        final points = planner.buildCurve(
          const Duration(minutes: 45),
          profile: profile,
          phases: SpinningPlaylistService.phasesForProfile(profile),
        );
        final phases = <SpinningPhase>[
          for (final point in points)
            if (point == points.first ||
                point.phase != points[points.indexOf(point) - 1].phase)
              point.phase,
        ];
        expect(phases.first, SpinningPhase.warmup);
        expect(phases[1], SpinningPhase.build);
        final peak = phases.indexOf(SpinningPhase.peak);
        if (peak >= 0) {
          expect(phases.sublist(1, peak), contains(SpinningPhase.load));
        }
      }
    }
  });

  test('small auto-playlist retains Aufbau after Warm-up', () {
    final library = [
      for (var i = 0; i < 3; i++)
        Track(
          id: 'small-$i',
          path: '/fake/small-$i.mp3',
          title: 'Song $i',
          bpm: 105 + i * 20,
          duration: const Duration(minutes: 4),
        ),
    ];
    for (final profile in SpinningTrainingProfile.values) {
      final plan = SpinningPlaylistService().build(
        library: library,
        duration: const Duration(minutes: 45),
        profile: profile,
        phases: SpinningPlaylistService.phasesForProfile(profile),
      );
      final phases = plan.selections.map((item) => item.phase).toList();
      expect(phases.first, SpinningPhase.warmup);
      expect(phases[1], SpinningPhase.build);
    }
  });

  test('reserves the only flexible song for later eligible phases', () {
    const warm = Track(
      id: 'warm-only', path: '/fake/warm.mp3', title: 'Warm',
      bpm: 105, duration: Duration(minutes: 3),
    );
    const flexible = Track(
      id: 'flexible', path: '/fake/flexible.mp3', title: 'Flexible',
      bpm: 105, duration: Duration(minutes: 3),
    );
    const peak = Track(
      id: 'peak-only', path: '/fake/peak.mp3', title: 'Peak',
      bpm: 150, duration: Duration(minutes: 3),
    );
    final eligibility = <String, Set<SpinningPhase>>{
      warm.id: {SpinningPhase.warmup},
      flexible.id: {SpinningPhase.warmup, SpinningPhase.build,
          SpinningPhase.cooldown},
      peak.id: {SpinningPhase.peak},
    };
    const phases = [
      SpinningPhase.warmup, SpinningPhase.build,
      SpinningPhase.peak, SpinningPhase.cooldown,
    ];
    final curve = [
      for (var i = 0; i < phases.length; i++)
        SpinningCurvePoint(
          position: Duration(minutes: i * 3),
          targetBpm: i == 2 ? 150 : 105,
          phase: phases[i], tolerance: 7,
        ),
    ];
    for (var attempt = 0; attempt < 20; attempt++) {
      final plan = SpinningPlaylistService().build(
        library: [warm, flexible, peak],
        duration: const Duration(minutes: 12),
        phaseEligibility: eligibility,
        curveOverride: curve,
      );
      expect(plan.selections.map((s) => s.phase), orderedEquals(phases));
      expect(plan.selections.first.track.id, warm.id);
      expect(plan.selections[1].track.id, flexible.id);
      expect(plan.selections.last.track.id, flexible.id);
      for (final selection in plan.selections) {
        expect(eligibility[selection.track.id], contains(selection.phase));
      }
    }
  });

  test('interval mode alternates effort and recovery without losing blocks', () {
    final library = [
      for (var index = 0; index < 45; index++)
        Track(
          id: 'interval-song-$index',
          path: '/fake/interval-$index.mp3',
          title: 'Interval Song $index',
          artist: 'Artist $index',
          bpm: 140,
          duration: const Duration(minutes: 3),
        ),
    ];
    for (final minutes in [30, 45, 60]) {
      final planner = SpinningPlaylistService();
      final plan = planner.build(
        library: library,
        duration: Duration(minutes: minutes),
        profile: SpinningTrainingProfile.interval,
        phases: SpinningPlaylistService.intervalPhases,
      );
      final windows = SpinningSessionController.phaseWindowsFor(plan, null);
      final expected = windows.map((window) => window.phase).toList();
      final actual = <SpinningPhase>[];
      for (final selection in plan.selections) {
        if (actual.isEmpty || actual.last != selection.phase) {
          actual.add(selection.phase);
        }
      }
      expect(expected.first, SpinningPhase.warmup);
      expect(expected[1], SpinningPhase.build);
      expect(expected[2],
          anyOf(SpinningPhase.load, SpinningPhase.peak));
      expect(expected.last, SpinningPhase.cooldown);
      expect(actual, orderedEquals(expected));
      expect(
        plan.selections.where((s) => s.phase == SpinningPhase.warmup).length,
        1,
      );
      expect(
        plan.selections.where((s) => s.phase == SpinningPhase.build).length,
        1,
      );
      for (var index = 1; index < expected.length - 1; index++) {
        if (expected[index] == SpinningPhase.peak ||
            expected[index] == SpinningPhase.load) {
          expect(
            expected[index - 1],
            index == 2 ? SpinningPhase.build : SpinningPhase.recovery,
          );
        }
      }
      expect(
        SpinningPlaylistService.heartRateRange(
          SpinningTrainingProfile.interval,
          SpinningPhase.peak,
        ).max,
        89,
      );
    }
  });

  test('interval recovery reuses the same song and length every time', () {
    final library = [
      for (var index = 0; index < 45; index++)
        Track(
          id: 'music-$index',
          path: '/fake/music-$index.mp3',
          title: 'Music $index',
          artist: 'Artist $index',
          bpm: index.isEven ? 108 : 155,
          duration: Duration(seconds: 160 + index * 6),
        ),
    ];

    for (final minutes in [30, 45, 60]) {
      final plan = SpinningPlaylistService().build(
        library: library,
        duration: Duration(minutes: minutes),
        profile: SpinningTrainingProfile.interval,
        phases: SpinningPlaylistService.intervalPhases,
      );
      final recovery = plan.selections
          .where((selection) => selection.phase == SpinningPhase.recovery)
          .toList();
      expect(recovery.length, greaterThanOrEqualTo(3));
      expect(recovery.map((selection) => selection.track.id).toSet().length, 1);

      final first = recovery.first.track;
      expect(
        recovery.every((selection) => selection.track.duration == first.duration),
        isTrue,
      );
      final work = plan.selections
          .where((selection) => selection.phase == SpinningPhase.load ||
              selection.phase == SpinningPhase.peak)
          .toList();
      expect(work, isNotEmpty);
      expect(work.every((selection) => selection.track.id != first.id), isTrue);
    }
  });

  test('small libraries keep effort blocks between repeated recoveries', () {
    final library = [
      for (var index = 0; index < 6; index++)
        Track(
          id: 'small-library-$index',
          path: '/fake/small-$index.mp3',
          title: 'Small Library $index',
          artist: 'Artist $index',
          bpm: index == 0 ? 108 : 145,
          duration: const Duration(minutes: 3),
        ),
    ];
    for (final minutes in [30, 45, 60]) {
      final plan = SpinningPlaylistService().build(
        library: library,
        duration: Duration(minutes: minutes),
        profile: SpinningTrainingProfile.interval,
        phases: SpinningPlaylistService.intervalPhases,
      );
      final phases = <SpinningPhase>[];
      for (final selection in plan.selections) {
        if (phases.isEmpty || phases.last != selection.phase) {
          phases.add(selection.phase);
        }
      }
      final expected = SpinningSessionController.phaseWindowsFor(plan, null)
          .map((window) => window.phase)
          .toList();
      expect(phases, orderedEquals(expected));
      expect(phases[1], SpinningPhase.build);
      expect(phases[2], anyOf(SpinningPhase.load, SpinningPhase.peak));
      expect(
        plan.selections.where((s) => s.phase == SpinningPhase.warmup).length,
        1,
      );
      expect(
        plan.selections.where((s) => s.phase == SpinningPhase.build).length,
        1,
      );
      for (var i = 1; i < phases.length; i++) {
        expect(
          !(phases[i] == SpinningPhase.recovery &&
              phases[i - 1] == SpinningPhase.recovery),
          isTrue,
        );
      }
      expect(phases.last, SpinningPhase.cooldown);
      final recovery = plan.selections
          .where((selection) => selection.phase == SpinningPhase.recovery)
          .toList();
      expect(recovery.map((selection) => selection.track.id).toSet().length, 1);
    }
  });

  test('manual interval playlist repeats its chosen recovery track', () {
    final recovery = Track(
      id: 'recovery',
      path: '/fake/recovery.mp3',
      title: 'My recovery song',
      bpm: 108,
      duration: const Duration(minutes: 3),
    );
    final work = [
      for (var index = 0; index < 8; index++)
        Track(
          id: 'effort-$index',
          path: '/fake/effort-$index.mp3',
          title: 'Effort $index',
          bpm: index.isEven ? 140 : 158,
          duration: const Duration(minutes: 3),
        ),
    ];
    final planner = SpinningPlaylistService();
    final plan = planner.buildFromPhaseTracks(
      phaseTracks: {
        SpinningPhase.recovery: [recovery],
        SpinningPhase.load: work,
        SpinningPhase.peak: work,
      },
      duration: const Duration(minutes: 45),
      phases: SpinningPlaylistService.intervalPhases,
      profile: SpinningTrainingProfile.interval,
    );
    final recoveries = plan.selections
        .where((selection) => selection.phase == SpinningPhase.recovery)
        .toList();
    expect(recoveries.length, greaterThanOrEqualTo(3));
    expect(recoveries.every((selection) => selection.track.id == recovery.id),
        isTrue);
  });

  test('repeated curve phases keep their original sequence', () {
    const minute = Duration(minutes: 1);
    const phases = <SpinningPhase>[
      SpinningPhase.warmup,
      SpinningPhase.build,
      SpinningPhase.load,
      SpinningPhase.build,
      SpinningPhase.peak,
      SpinningPhase.load,
      SpinningPhase.peak,
      SpinningPhase.cooldown,
    ];
    final curve = <SpinningCurvePoint>[
      for (var i = 0; i < phases.length; i++)
        SpinningCurvePoint(
          position: minute * i,
          phase: phases[i],
          targetBpm: 120,
          tolerance: 7,
        ),
    ];
    final plan = SpinningPlan(
      duration: minute * phases.length,
      tracks: const [],
      phases: const [],
      curve: curve,
    );

    final windows = SpinningSessionController.phaseWindowsFor(plan, null);

    expect(windows.map((item) => item.phase), orderedEquals(phases));
    expect(windows.map((item) => item.start),
        orderedEquals([for (var i = 0; i < phases.length; i++) minute * i]));
    expect(windows.last.end, plan.duration);
    expect(windows[2].nextPhase, SpinningPhase.build);
    expect(windows.last.nextPhase, isNull);
  });

  test('automatic playlist includes every repeated curve block', () {
    final library = [
      for (var index = 0; index < 60; index++)
        Track(
          id: 'song-$index',
          path: '/fake/song-$index.mp3',
          title: 'Song $index',
          artist: 'Artist $index',
          bpm: 124,
          duration: const Duration(minutes: 4),
        ),
    ];

    final plan = SpinningPlaylistService().build(
      library: library,
      duration: const Duration(minutes: 45),
    );
    final expected = SpinningSessionController.phaseWindowsFor(plan, null)
        .map((window) => window.phase)
        .toList();
    final actual = <SpinningPhase>[];
    for (final selection in plan.selections) {
      if (actual.isEmpty || actual.last != selection.phase) {
        actual.add(selection.phase);
      }
    }

    expect(expected, isNotEmpty);
    expect(actual, orderedEquals(expected));
    expect(actual.last, SpinningPhase.cooldown);
  });

  test('zero-duration segments cannot shift later custom HF targets', () {
    const profile = CustomBpmProfile(
      id: 'zero', name: 'Zero duration',
      segments: [
        CustomBpmSegment(label: 'Start', duration: Duration(minutes: 3),
          minBpm: 90, maxBpm: 110, phase: SpinningPhase.warmup,
          minHeartRatePercent: 50, maxHeartRatePercent: 60),
        CustomBpmSegment(label: 'Skipped', duration: Duration.zero,
          minBpm: 140, maxBpm: 150, phase: SpinningPhase.peak,
          minHeartRatePercent: 90, maxHeartRatePercent: 95),
        CustomBpmSegment(label: 'Recovery', duration: Duration(minutes: 2),
          minBpm: 100, maxBpm: 110, phase: SpinningPhase.recovery,
          minHeartRatePercent: 60, maxHeartRatePercent: 70),
        CustomBpmSegment(label: 'Finish', duration: Duration(minutes: 3),
          minBpm: 90, maxBpm: 100, phase: SpinningPhase.cooldown,
          minHeartRatePercent: 45, maxHeartRatePercent: 55),
      ],
    );
    final plan = SpinningPlan(
      duration: profile.duration, tracks: const [], phases: const [],
    );
    final windows = SpinningSessionController.phaseWindowsFor(plan, profile);
    final segments =
        SpinningSessionController.activeCustomSegmentsFor(plan, profile);
    expect(windows.map((w) => w.label), ['Start', 'Recovery', 'Finish']);
    expect(segments.map((s) => s.label), windows.map((w) => w.label));
    for (final training in SpinningTrainingProfile.values) {
      final targets = [
        for (var i = 0; i < windows.length; i++)
          SpinningSessionController.heartRateRangeForWindow(
            profile: training, phase: windows[i].phase, segment: segments[i],
          ),
      ];
      expect(targets, [(min: 50, max: 60), (min: 60, max: 70),
          (min: 45, max: 55)]);
    }
  });

  test('custom segments retain repeated phases and durations', () {
    final profile = CustomBpmProfile(
      id: 'regression',
      name: 'Repeated phases',
      segments: const [
        CustomBpmSegment(
          label: 'Start',
          duration: Duration(minutes: 3),
          minBpm: 90,
          maxBpm: 105,
          phase: SpinningPhase.warmup,
        ),
        CustomBpmSegment(
          label: 'Load',
          duration: Duration(minutes: 4),
          minBpm: 120,
          maxBpm: 140,
          phase: SpinningPhase.load,
        ),
        CustomBpmSegment(
          label: 'Recover',
          duration: Duration(minutes: 2),
          minBpm: 100,
          maxBpm: 120,
          phase: SpinningPhase.build,
        ),
        CustomBpmSegment(
          label: 'Load again',
          duration: Duration(minutes: 4),
          minBpm: 120,
          maxBpm: 140,
          phase: SpinningPhase.load,
        ),
        CustomBpmSegment(
          label: 'Finish',
          duration: Duration(minutes: 3),
          minBpm: 90,
          maxBpm: 105,
          phase: SpinningPhase.cooldown,
        ),
      ],
    );
    final plan = SpinningPlan(
      duration: profile.duration,
      tracks: const [],
      phases: const [],
    );
    final windows = SpinningSessionController.phaseWindowsFor(plan, profile);
    expect(windows.length, 5);
    expect(windows[1].nextPhase, SpinningPhase.build);
    expect(windows[2].nextPhase, SpinningPhase.load);
    expect(windows.map((window) => window.label),
        ['Start', 'Load', 'Recover', 'Load again', 'Finish']);
    expect(windows.last.end, profile.duration);
  });
}
