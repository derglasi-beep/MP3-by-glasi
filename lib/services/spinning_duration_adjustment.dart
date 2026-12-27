import '../models/track.dart';
import 'spinning_playlist_service.dart';
import 'spinning_plan_review.dart';
import 'spinning_playback_timing.dart';

/// One explicit duration adjustment; all unaffected song occurrences keep
/// their order, phase and target. Uses the same playback estimate as review.
class SpinningDurationAdjustment {
  final SpinningPlan plan;
  final Track? added;
  final Track? removed;
  final SpinningPhase phase;

  const SpinningDurationAdjustment({
    required this.plan, required this.added, required this.removed,
    required this.phase,
  });

  static bool canAdjust(SpinningPlan plan, SpinningPlanReview review) =>
      !review.timed && !review.needsPhaseReview && !review.hasPhaseConflict &&
      review.plannedBlocks.isNotEmpty && plan.tracks.isNotEmpty &&
      review.unknownDurationCount == 0 &&
      plan.tracks.length == plan.selections.length &&
      !review.durationWithinBuffer(plan.duration);

  static SpinningDurationAdjustment? propose(
    SpinningPlan plan, Iterable<Track> library, {
    bool Function(Track, SpinningPhase)? isEligible,
    SpinningPlaybackTiming timing = const SpinningPlaybackTiming(),
  }) {
    final review = SpinningPlanReview.inspect(plan, timing: timing);
    if (!canAdjust(plan, review)) return null;
    final sourceTotal = timing.sourceTotalMs(plan.tracks);
    final total = review.estimatedPlaybackDuration.inMilliseconds;
    final target = plan.duration.inMilliseconds;
    int outsideBuffer(int ms) => SpinningPlanReview.durationOutsideBuffer(
        Duration(milliseconds: ms), plan.duration).inMilliseconds;
    var bestError = outsideBuffer(total);
    var bestNominalError = (total - target).abs();
    int? bestIndex;
    Track? bestAdded;
    var bestRemove = false;
    var bestCost = 3;
    var bestTempo = double.infinity;
    final existingIds = plan.tracks.map((t) => t.id).toSet();
    final candidates = library.where((t) =>
        !existingIds.contains(t.id) &&
        t.duration != null && t.duration! > Duration.zero &&
        t.bpm != null && t.bpm!.isFinite && t.bpm! > 0).toList();

    final toleranceByPhase = <SpinningPhase, double>{};
    for (final point in plan.curve) {
      final current = toleranceByPhase[point.phase] ?? 0;
      if (point.tolerance > current) toleranceByPhase[point.phase] = point.tolerance;
    }

    double? matchingTempo(Track t, SpinningSelection selection) {
      final phase = selection.phase;
      if (!(isEligible?.call(t, phase) ?? true)) return null;
      final bpm = t.bpm!;
      final tempos = [bpm, bpm / 2, bpm * 2];
      final tolerance = toleranceByPhase[phase] ?? 0;
      double? best;
      for (final tempo in tempos) {
        final inRange = plan.phases.any((spec) => spec.phase == phase &&
            tempo >= spec.minBpm && tempo <= spec.maxBpm);
        final distance = (tempo - selection.targetBpm).abs();
        if (!inRange && distance > tolerance) continue;
        if (best == null || distance < best) best = distance;
      }
      return best;
    }

    void consider(int index, {Track? add, bool remove = false, double tempo = 0}) {
      final candidateSource = timing.sourceTotalAfterEdit(plan.tracks, sourceTotal,
          index, add: add, remove: remove);
      final candidateTotal = timing.playbackFromSourceMs(candidateSource).inMilliseconds;
      final error = outsideBuffer(candidateTotal);
      final nominalError = (candidateTotal - target).abs();
      // Prefer keeping original songs on ties, then the better tempo match.
      final cost = remove ? (add == null ? 1 : 2) : 0;
      if (error < bestError || (bestIndex != null && error == bestError &&
          (cost < bestCost || (cost == bestCost &&
              (tempo < bestTempo ||
                  (tempo == bestTempo && nominalError < bestNominalError)))))) {
        bestError = error;
        bestNominalError = nominalError;
        bestIndex = index;
        bestAdded = add;
        bestRemove = remove;
        bestCost = cost;
        bestTempo = tempo;
      }
    }

    for (var i = 0; i < plan.selections.length; i++) {
      final selection = plan.selections[i];
      final hasPrevious = i > 0 && plan.selections[i - 1].phase == selection.phase;
      final hasNext = i + 1 < plan.selections.length &&
          plan.selections[i + 1].phase == selection.phase;
      // Removing is allowed only if this very block still has a song.
      if (hasPrevious || hasNext) consider(i, remove: true);
      for (final candidate in candidates) {
        final tempo = matchingTempo(candidate, selection);
        if (tempo == null) continue;
        consider(i, add: candidate, remove: true, tempo: tempo);
        // Insert at a block end, preserving the existing sequence.
        if (!hasNext) consider(i, add: candidate, tempo: tempo);
      }
    }
    final index = bestIndex;
    if (index == null) return null;
    final old = plan.selections[index];
    final selections = List<SpinningSelection>.of(plan.selections);
    final added = bestAdded;
    final removed = bestRemove ? old.track : null;
    if (bestRemove) selections.removeAt(index);
    if (added != null) {
      selections.insert(bestRemove ? index : index + 1,
          SpinningSelection(track: added, phase: old.phase,
              targetBpm: old.targetBpm, score: 0));
    }
    final next = SpinningPlan(duration: plan.duration,
        tracks: selections.map((s) => s.track).toList(), phases: plan.phases,
        curve: plan.curve, selections: selections,
        phaseDurations: plan.phaseDurations);
    final nextReview = SpinningPlanReview.inspect(next, timing: timing);
    if (nextReview.needsPhaseReview || nextReview.hasPhaseConflict) return null;
    return SpinningDurationAdjustment(plan: next, added: added,
        removed: removed, phase: old.phase);
  }
}
