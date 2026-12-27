import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/models/track.dart';
import 'package:mp3_by_glasi/services/spinning_playlist_service.dart';
import 'package:mp3_by_glasi/services/spinning_plan_review.dart';
import 'package:mp3_by_glasi/services/spinning_plan_repair.dart';
import 'package:mp3_by_glasi/services/spinning_duration_adjustment.dart';
import 'package:mp3_by_glasi/services/spinning_playback_timing.dart';

const warm = SpinningPhase.warmup;
const build = SpinningPhase.build;
const peak = SpinningPhase.peak;
const recovery = SpinningPhase.recovery;
const cool = SpinningPhase.cooldown;

Track song(String id, {int? seconds = 180}) => Track(
    id: id, path: '$id.mp3', title: id, bpm: 120,
    duration: seconds == null ? null : Duration(seconds: seconds));

SpinningPlan plan(List<SpinningPhase> intended,
    List<({Track track, SpinningPhase phase})> actual) => SpinningPlan(
  duration: Duration(minutes: intended.length * 3),
  tracks: actual.map((s) => s.track).toList(),
  phases: SpinningPlaylistService.defaultPhases,
  curve: [
    for (var i = 0; i < intended.length; i++)
      SpinningCurvePoint(position: Duration(minutes: i * 3),
          targetBpm: 120, phase: intended[i], tolerance: 5),
  ],
  selections: [
    for (final s in actual)
      SpinningSelection(track: s.track, phase: s.phase, targetBpm: 120, score: 1),
  ],
);

void main() {
  test('playback estimate counts transitions but never fades the final song', () {
    final tracks = [song('a'), song('b'), song('c')];
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 10);
    expect(timing.estimate(tracks), const Duration(seconds: 520));
    expect(timing.crossfadeSavings(tracks), const Duration(seconds: 20));
    expect(timing.estimate([tracks.first]), const Duration(seconds: 180));
    expect(const SpinningPlaybackTiming().estimate(tracks), const Duration(seconds: 540));
  });

  test('estimate mirrors the short-track guard and source-position speed', () {
    final tracks = [song('tiny', seconds: 12), song('long'), song('last')];
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 10, speed: 2);
    expect(timing.estimate(tracks), const Duration(seconds: 181));
    expect(timing.crossfadeSavings(tracks), const Duration(seconds: 5));
  });

  test('buffer uses estimated playback without changing raw music duration', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm),
      (track: song('b', seconds: 245), phase: build),
    ]);
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 10);
    final raw = SpinningPlanReview.inspect(p);
    final adjusted = SpinningPlanReview.inspect(p, timing: timing);
    expect(raw.durationWithinBuffer(p.duration), isFalse);
    expect(adjusted.knownMusicDuration, const Duration(seconds: 425));
    expect(adjusted.estimatedPlaybackDuration, const Duration(seconds: 415));
    expect(adjusted.durationWithinBuffer(p.duration), isTrue);
    expect(SpinningDurationAdjustment.propose(p, [song('new')], timing: timing), isNull);
  });

  test('constant-time edit calculation matches full estimate for every position', () {
    final tracks = [song('a'), song('tiny', seconds: 12), song('c')];
    final extra = song('new', seconds: 120);
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 10);
    final total = timing.sourceTotalMs(tracks);
    for (var i = 0; i < tracks.length; i++) {
      final inserted = List<Track>.of(tracks)..insert(i + 1, extra);
      final replaced = List<Track>.of(tracks)..[i] = extra;
      final removed = List<Track>.of(tracks)..removeAt(i);
      expect(timing.sourceTotalAfterEdit(tracks, total, i, add: extra),
          timing.sourceTotalMs(inserted));
      expect(timing.sourceTotalAfterEdit(tracks, total, i, add: extra, remove: true),
          timing.sourceTotalMs(replaced));
      expect(timing.sourceTotalAfterEdit(tracks, total, i, remove: true),
          timing.sourceTotalMs(removed));
    }
  });

  test('adjustment uses estimated duration and keeps its phases', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm),
      (track: song('b', seconds: 260), phase: build),
    ]);
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 12);
    final result = SpinningDurationAdjustment.propose(p, [song('replacement', seconds: 235)],
        timing: timing, isEligible: (track, phase) => phase == build)!;
    final review = SpinningPlanReview.inspect(result.plan, timing: timing);
    expect(result.removed!.id, 'b');
    expect(review.selectedBlocks, [warm, build]);
    expect(review.durationWithinBuffer(p.duration), isTrue);
  });

  test('unknown source lengths never yield a complete timing verdict', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm),
      (track: song('b', seconds: null), phase: build),
    ]);
    const timing = SpinningPlaybackTiming(crossfadeSeconds: 10);
    final review = SpinningPlanReview.inspect(p, timing: timing);
    expect(review.unknownDurationCount, 1);
    expect(review.durationWithinBuffer(p.duration), isFalse);
    expect(SpinningDurationAdjustment.canAdjust(p, review), isFalse);
  });

  test('45 minute buffer includes 43:00 and 46:00 exactly', () {
    const target = Duration(minutes: 45);
    for (final seconds in [2580, 2700, 2760]) {
      expect(SpinningPlanReview.durationOutsideBuffer(
          Duration(seconds: seconds), target), Duration.zero);
    }
    expect(SpinningPlanReview.durationOutsideBuffer(
        const Duration(minutes: 42, seconds: 59), target),
        const Duration(seconds: 1));
    expect(SpinningPlanReview.durationOutsideBuffer(
        const Duration(minutes: 46, seconds: 1), target),
        const Duration(seconds: 1));
  });

  test('no adjustment is offered inside the inclusive duration buffer', () {
    for (final seconds in [60, 180, 240]) {
      final p = plan([warm, build], [
        (track: song('a'), phase: warm),
        (track: song('b', seconds: seconds), phase: build),
      ]);
      final review = SpinningPlanReview.inspect(p);
      expect(review.durationWithinBuffer(p.duration), isTrue);
      expect(SpinningDurationAdjustment.canAdjust(p, review), isFalse);
      expect(SpinningDurationAdjustment.propose(p, [song('extra')]), isNull);
    }
  });

  test('duration adjustment prefers preserving songs that fit the buffer', () {
    final p = plan([warm, build], [
      (track: song('a', seconds: 120), phase: warm),
      (track: song('b', seconds: 100), phase: build),
    ]);
    final result = SpinningDurationAdjustment.propose(p, [
      song('short', seconds: 60), song('replacement', seconds: 260),
    ])!;
    expect(result.removed, isNull);
    expect(result.added!.id, 'short');
    expect(SpinningPlanReview.inspect(result.plan).durationWithinBuffer(p.duration), isTrue);
  });

  test('duration adjustment adds a missing song outside the buffer', () {
    final p = plan([warm, build], [
      (track: song('a', seconds: 120), phase: warm),
      (track: song('b', seconds: 60), phase: build),
    ]);
    final result = SpinningDurationAdjustment.propose(p, [song('extra', seconds: 180)])!;
    expect(result.removed, isNull);
    expect(result.added!.id, 'extra');
    expect(SpinningPlanReview.inspect(result.plan).knownMusicDuration, p.duration);
    expect(result.plan.tracks.where((t) => t.id != 'extra').map((t) => t.id), ['a', 'b']);
  });

  test('duration adjustment removes only a redundant song within a block', () {
    final p = plan([warm, build, peak], [
      (track: song('a'), phase: warm),
      (track: song('b'), phase: build),
      (track: song('extra', seconds: 120), phase: build),
      (track: song('c'), phase: peak),
    ]);
    final result = SpinningDurationAdjustment.propose(p, [])!;
    expect(result.removed!.id, 'extra');
    expect(result.added, isNull);
    expect(SpinningPlanReview.inspect(result.plan).selectedBlocks, [warm, build, peak]);
    expect(SpinningPlanReview.inspect(result.plan).knownMusicDuration, p.duration);
  });

  test('duration adjustment replaces a song without losing a phase', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm),
      (track: song('b', seconds: 300), phase: build),
    ]);
    final result = SpinningDurationAdjustment.propose(p, [song('shorter')],
        isEligible: (track, phase) => phase == build)!;
    expect(result.removed!.id, 'b');
    expect(result.added!.id, 'shorter');
    expect(SpinningPlanReview.inspect(result.plan).selectedBlocks, [warm, build]);
    expect(SpinningPlanReview.inspect(result.plan).knownMusicDuration, p.duration);
  });

  test('duration adjustment refuses unknown durations or broken phase order', () {
    final unknown = plan([warm, build], [
      (track: song('a', seconds: null), phase: warm),
      (track: song('b'), phase: build),
    ]);
    expect(SpinningDurationAdjustment.propose(unknown, [song('new')]), isNull);
    final broken = plan([warm, build], [(track: song('a'), phase: warm)]);
    expect(SpinningDurationAdjustment.propose(broken, [song('new')]), isNull);
  });

  test('duration adjustment cannot remove a singleton repeated phase', () {
    final p = plan([warm, recovery, peak, recovery], [
      (track: song('a'), phase: warm),
      (track: song('b'), phase: recovery),
      (track: song('c'), phase: peak),
      (track: song('d', seconds: 360), phase: recovery),
    ]);
    expect(SpinningDurationAdjustment.propose(p, []), isNull);
  });

  test('duration adjustment refuses an ineligible or non-improving candidate', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm),
      (track: song('b', seconds: 20), phase: build),
    ]);
    expect(SpinningDurationAdjustment.propose(p, [song('blocked', seconds: 5)],
        isEligible: (track, phase) => false), isNull);
    expect(SpinningDurationAdjustment.propose(p, [song('long', seconds: 500)]), isNull);
  });

  test('repair reorders originals without adding new songs', () {
    final p = plan([warm, build, peak, cool], [
      (track: song('a'), phase: warm), (track: song('c'), phase: peak),
      (track: song('b'), phase: build), (track: song('d'), phase: cool),
    ]);
    expect(SpinningPlanReview.inspect(p).problemTrackIndexes, isNotEmpty);
    final result = SpinningPlanRepair.propose(p, [song('extra')]);
    expect(result.canApply, isTrue);
    expect(result.addedTracks, isEmpty);
    expect(result.plan.tracks.map((t) => t.id), ['a', 'b', 'c', 'd']);
    expect(p.tracks.map((t) => t.id), ['a', 'c', 'b', 'd']);
  });

  test('repair uses a spare original for a missing block first', () {
    final p = plan([warm, build, peak], [
      (track: song('a'), phase: warm), (track: song('b'), phase: peak),
      (track: song('c'), phase: peak),
    ]);
    final result = SpinningPlanRepair.propose(p, [song('extra')]);
    expect(result.canApply, isTrue);
    expect(result.addedTracks, isEmpty);
    expect(result.plan.tracks.length, 3);
    expect(SpinningPlanReview.inspect(result.plan).selectedBlocks,
        [warm, build, peak]);
  });

  test('repair inserts an eligible new song only for a missing block', () {
    final p = plan([warm, build, peak], [
      (track: song('a'), phase: warm), (track: song('b'), phase: peak),
    ]);
    final result = SpinningPlanRepair.propose(p, [song('blocked'), song('new')],
        isEligible: (track, phase) => track.id != 'blocked');
    expect(result.canApply, isTrue);
    expect(result.addedTracks.map((t) => t.id), ['new']);
    expect(result.plan.tracks.map((t) => t.id), ['a', 'new', 'b']);
  });

  test('repair cannot be applied if no compatible song is available', () {
    final p = plan([warm, build, peak], [
      (track: song('a'), phase: warm), (track: song('b'), phase: peak),
    ]);
    final result = SpinningPlanRepair.propose(p, [song('blocked')],
        isEligible: (track, phase) => phase != build);
    expect(result.canApply, isFalse);
    expect(result.missingBlocks, [build]);
    expect(p.tracks.length, 2);
  });

  test('repair keeps repeated recovery blocks and same-phase duplicates', () {
    final s = song('repeat');
    final p = plan([warm, recovery, peak, recovery, cool], [
      (track: song('a'), phase: warm), (track: s, phase: recovery),
      (track: s, phase: recovery), (track: song('c'), phase: peak),
      (track: song('d'), phase: cool),
    ]);
    final result = SpinningPlanRepair.propose(p, []);
    expect(result.canApply, isTrue);
    expect(result.addedTracks, isEmpty);
    expect(SpinningPlanReview.inspect(result.plan).selectedBlocks,
        [warm, recovery, peak, recovery, cool]);
  });

  test('repair refuses to silently remove an ineligible original', () {
    final p = plan([warm, build], [
      (track: song('a'), phase: warm), (track: song('b'), phase: build),
      (track: song('blocked'), phase: build),
    ]);
    final result = SpinningPlanRepair.propose(p, [],
        isEligible: (track, phase) => track.id != 'blocked');
    expect(result.canApply, isFalse);
    expect(result.unplacedTracks.map((t) => t.id), ['blocked']);
  });

  test('complete session reports exact music duration and ordered blocks', () {
    final r = SpinningPlanReview.inspect(plan([warm, build, peak, cool], [
      (track: song('a'), phase: warm), (track: song('b'), phase: build),
      (track: song('c'), phase: build), (track: song('d'), phase: peak),
      (track: song('e'), phase: cool),
    ]));
    expect(r.knownMusicDuration, const Duration(minutes: 15));
    expect(r.selectedBlocks, [warm, build, peak, cool]);
    expect(r.needsPhaseReview, isFalse);
  });
  test('missing Aufbau is reported before start', () {
    final r = SpinningPlanReview.inspect(plan([warm, build, peak, cool], [
      (track: song('a'), phase: warm), (track: song('b'), phase: peak),
      (track: song('c'), phase: cool),
    ]));
    expect(r.missingBlocks, [build]);
    expect(r.needsPhaseReview, isTrue);
  });
  test('repeated recovery blocks are counted individually', () {
    final r = SpinningPlanReview.inspect(plan([warm, recovery, peak, recovery, cool], [
      (track: song('a'), phase: warm), (track: song('b'), phase: recovery),
      (track: song('c'), phase: peak), (track: song('d'), phase: cool),
    ]));
    expect(r.missingBlocks, [recovery]);
  });
  test('same song in different phases is unsafe for song-controlled targets', () {
    final s = song('same');
    final p = plan([warm, peak], [(track: s, phase: warm), (track: s, phase: peak)]);
    expect(SpinningPlanReview.inspect(p).hasPhaseConflict, isTrue);
    expect(SpinningPlanReview.inspect(p, timed: true).hasPhaseConflict, isFalse);
    final repeat = plan([warm, recovery, peak, recovery], [
      (track: song('a'), phase: warm), (track: s, phase: recovery),
      (track: song('c'), phase: peak), (track: s, phase: recovery),
    ]);
    expect(SpinningPlanReview.inspect(repeat).hasPhaseConflict, isFalse);
  });
  test('time-based intervals ignore phase order; unknown duration is explicit', () {
    final r = SpinningPlanReview.inspect(plan([warm, peak], [
      (track: song('a', seconds: null), phase: peak),
      (track: song('b', seconds: 123), phase: warm),
    ]), timed: true);
    expect(r.needsPhaseReview, isFalse);
    expect(r.unknownDurationCount, 1);
    expect(r.knownMusicDuration, const Duration(seconds: 123));
  });
}
