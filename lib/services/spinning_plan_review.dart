import 'spinning_playlist_service.dart';
import 'spinning_playback_timing.dart';

/// Review the actual playlist before playback; retain source durations and
/// estimate playback separately using the current player settings.
class SpinningPlanReview {
  final Duration knownMusicDuration;
  final Duration estimatedPlaybackDuration;
  final Duration estimatedCrossfadeSavings;
  final int unknownDurationCount;
  final List<SpinningPhase> plannedBlocks;
  final List<SpinningPhase> selectedBlocks;
  final List<SpinningPhase> missingBlocks;
  final List<String> conflictingTrackTitles;
  final int unassignedTracks;
  final bool timed;
  final Set<int> problemTrackIndexes;
  const SpinningPlanReview._({
    required this.knownMusicDuration,
    required this.estimatedPlaybackDuration,
    required this.estimatedCrossfadeSavings,
    required this.unknownDurationCount,
    required this.plannedBlocks,
    required this.selectedBlocks,
    required this.missingBlocks,
    required this.conflictingTrackTitles,
    required this.unassignedTracks,
    required this.timed,
    required this.problemTrackIndexes,
  });

  // Inclusive estimated-playback tolerance for all training targets.
  static const shortTolerance = Duration(minutes: 2);
  static const longTolerance = Duration(minutes: 1);

  static Duration durationOutsideBuffer(Duration music, Duration target) {
    final delta = music - target;
    if (delta.isNegative && delta.abs() > shortTolerance) {
      return delta.abs() - shortTolerance;
    }
    if (delta > longTolerance) return delta - longTolerance;
    return Duration.zero;
  }

  bool durationWithinBuffer(Duration target) =>
      unknownDurationCount == 0 &&
      durationOutsideBuffer(estimatedPlaybackDuration, target) == Duration.zero;

  bool get phaseOrderDiffers {
    if (timed || plannedBlocks.isEmpty) return false;
    if (plannedBlocks.length != selectedBlocks.length) return true;
    for (var i = 0; i < plannedBlocks.length; i++) {
      if (plannedBlocks[i] != selectedBlocks[i]) return true;
    }
    return false;
  }

  bool get needsPhaseReview => !timed &&
      (phaseOrderDiffers || unassignedTracks > 0);

  // The song-controlled live controller keys phases by track ID.
  bool get hasPhaseConflict => !timed && conflictingTrackTitles.isNotEmpty;

  static List<SpinningPhase> _blocks(Iterable<SpinningPhase> phases) {
    final result = <SpinningPhase>[];
    for (final phase in phases) {
      if (result.isEmpty || result.last != phase) result.add(phase);
    }
    return result;
  }

  factory SpinningPlanReview.inspect(SpinningPlan plan, {bool timed = false,
      SpinningPlaybackTiming timing = const SpinningPlaybackTiming()}) {
    var known = Duration.zero;
    var unknown = 0;
    for (final track in plan.tracks) {
      final duration = track.duration;
      if (duration == null || duration <= Duration.zero) {
        unknown++;
      } else {
        known += duration;
      }
    }
    final planned = _blocks(plan.curve.isNotEmpty
        ? plan.curve.where((p) => p.position < plan.duration).map((p) => p.phase)
        : plan.phases
            .where((p) => (plan.phaseDurations[p.phase] ?? Duration.zero) > Duration.zero)
            .map((p) => p.phase));
    final selected = <SpinningPhase>[];
    final blockTracks = <List<int>>[];
    final problemIndexes = <int>{};
    final seen = <String, SpinningPhase>{};
    final conflicts = <String, String>{};
    var unassigned = 0;
    for (var i = 0; i < plan.tracks.length; i++) {
      final track = plan.tracks[i];
      if (i >= plan.selections.length ||
          plan.selections[i].track.id != track.id) {
        unassigned++;
        problemIndexes.add(i);
        continue;
      }
      final phase = plan.selections[i].phase;
      if (selected.isEmpty || selected.last != phase) {
        selected.add(phase);
        blockTracks.add(<int>[]);
      }
      blockTracks.last.add(i);
      final previous = seen[track.id];
      if (previous != null && previous != phase) {
        conflicts[track.id] = track.title;
      }
      seen[track.id] = phase;
    }

    // Longest ordered common subsequence keeps repeated blocks distinct.
    final dp = List.generate(planned.length + 1,
        (_) => List<int>.filled(selected.length + 1, 0));
    for (var i = planned.length - 1; i >= 0; i--) {
      for (var j = selected.length - 1; j >= 0; j--) {
        dp[i][j] = planned[i] == selected[j]
            ? 1 + dp[i + 1][j + 1]
            : dp[i + 1][j] >= dp[i][j + 1]
                ? dp[i + 1][j]
                : dp[i][j + 1];
      }
    }
    final missing = <SpinningPhase>[];
    final matched = <int>{};
    var i = 0;
    var j = 0;
    while (i < planned.length) {
      if (j < selected.length && planned[i] == selected[j]) {
        matched.add(j);
        i++;
        j++;
      } else if (j < selected.length && dp[i][j + 1] > dp[i + 1][j]) {
        j++;
      } else {
        missing.add(planned[i++]);
      }
    }
    if (planned.isNotEmpty) {
      for (var k = 0; k < blockTracks.length; k++) {
        if (!matched.contains(k)) problemIndexes.addAll(blockTracks[k]);
      }
    }
    for (var k = 0; k < plan.tracks.length; k++) {
      if (conflicts.containsKey(plan.tracks[k].id)) problemIndexes.add(k);
    }
    return SpinningPlanReview._(
      knownMusicDuration: known,
      estimatedPlaybackDuration: timing.estimate(plan.tracks),
      estimatedCrossfadeSavings: timing.crossfadeSavings(plan.tracks),
      unknownDurationCount: unknown,
      plannedBlocks: List.unmodifiable(planned),
      selectedBlocks: List.unmodifiable(selected),
      missingBlocks: List.unmodifiable(missing),
      conflictingTrackTitles: List.unmodifiable(conflicts.values),
      unassignedTracks: unassigned,
      timed: timed,
      problemTrackIndexes: Set.unmodifiable(timed ? <int>{} : problemIndexes),
    );
  }
}
