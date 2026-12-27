import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/models/track.dart';
import 'package:mp3_by_glasi/services/spinning_playlist_service.dart';
import 'package:mp3_by_glasi/services/spinning_plan_review.dart';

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
