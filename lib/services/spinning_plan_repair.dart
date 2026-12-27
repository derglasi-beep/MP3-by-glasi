import '../models/track.dart';
import 'spinning_playlist_service.dart';
import 'spinning_plan_review.dart';

class SpinningPlanRepairResult {
  final SpinningPlan plan;
  final List<Track> addedTracks;
  final List<Track> unplacedTracks;
  final List<SpinningPhase> missingBlocks;

  const SpinningPlanRepairResult(this.plan, this.addedTracks,
      this.unplacedTracks, this.missingBlocks);

  bool get canApply {
    final review = SpinningPlanReview.inspect(plan);
    return missingBlocks.isEmpty && unplacedTracks.isEmpty &&
        !review.needsPhaseReview && !review.hasPhaseConflict;
  }
}

class _Block {
  final SpinningPhase phase;
  final double target;
  final double tolerance;
  final Duration start;
  Duration duration = Duration.zero;
  final List<({Track track, int index})> entries = [];

  _Block(this.phase, this.target, this.tolerance, this.start);

  double get fill => entries.fold<int>(0,
      (sum, e) => sum + (e.track.duration?.inSeconds ?? 180)) /
      (duration.inSeconds > 0 ? duration.inSeconds : 1);
}

/// Repair the song-controlled phase order, preserving existing occurrences.
/// A proposal is never applied if any original occurrence cannot be placed.
class SpinningPlanRepair {
  static SpinningPlanRepairResult propose(
    SpinningPlan plan,
    Iterable<Track> library, {
    bool Function(Track, SpinningPhase)? isEligible,
  }) {
    final blocks = <_Block>[];
    for (final point in plan.curve) {
      if (point.position >= plan.duration) continue;
      if (blocks.isEmpty || blocks.last.phase != point.phase) {
        if (blocks.isNotEmpty) {
          blocks.last.duration = point.position - blocks.last.start;
        }
        blocks.add(_Block(point.phase, point.targetBpm,
            point.tolerance, point.position));
      }
    }
    if (blocks.isNotEmpty) {
      blocks.last.duration = plan.duration - blocks.last.start;
    } else {
      var start = Duration.zero;
      for (final spec in plan.phases) {
        final duration = plan.phaseDurations[spec.phase] ?? Duration.zero;
        if (duration <= Duration.zero) continue;
        final block = _Block(spec.phase, (spec.minBpm + spec.maxBpm) / 2,
            (spec.maxBpm - spec.minBpm) / 2, start);
        block.duration = duration;
        blocks.add(block);
        start += duration;
      }
    }
    final used = <int>{};
    final phasesById = <String, SpinningPhase>{};
    final existingIds = plan.tracks.map((t) => t.id).toSet();
    final added = <Track>[];
    final unplaced = <Track>[];
    final missing = <SpinningPhase>[];

    SpinningPhase? oldPhase(int i) =>
        i < plan.selections.length &&
                plan.selections[i].track.id == plan.tracks[i].id
            ? plan.selections[i].phase
            : null;

    double distance(Track track, _Block block) {
      final bpm = track.bpm;
      if (bpm == null || !bpm.isFinite || bpm <= 0) return double.infinity;
      return [bpm, bpm / 2, bpm * 2]
          .map((tempo) => (tempo - block.target).abs())
          .reduce((a, b) => a < b ? a : b);
    }

    bool fits(Track track, _Block block) {
      final bpm = track.bpm;
      if (bpm == null || !bpm.isFinite || bpm <= 0) return false;
      for (final spec in plan.phases) {
        if (spec.phase != block.phase) continue;
        if ([bpm, bpm / 2, bpm * 2]
            .any((v) => v >= spec.minBpm && v <= spec.maxBpm)) return true;
      }
      return distance(track, block) <= block.tolerance;
    }

    bool allowed(Track track, _Block block) =>
        (isEligible?.call(track, block.phase) ?? true) &&
        (phasesById[track.id] == null ||
            phasesById[track.id] == block.phase);

    void put(Track track, int index, _Block block) {
      block.entries.add((track: track, index: index));
      phasesById[track.id] = block.phase;
      if (index < plan.tracks.length) used.add(index);
    }

    int? bestExisting(_Block block, {required bool samePhase}) {
      int? best;
      var bestDistance = double.infinity;
      for (var i = 0; i < plan.tracks.length; i++) {
        final track = plan.tracks[i];
        if (used.contains(i) || !allowed(track, block)) continue;
        if (samePhase ? oldPhase(i) != block.phase : !fits(track, block)) {
          continue;
        }
        final d = distance(track, block);
        if (best == null || d < bestDistance) {
          best = i;
          bestDistance = d;
        }
      }
      return best;
    }

    // Reserve the already assigned songs before using any for another phase.
    for (final block in blocks) {
      final i = bestExisting(block, samePhase: true);
      if (i != null) put(plan.tracks[i], i, block);
    }
    for (final block in blocks.where((b) => b.entries.isEmpty)) {
      final i = bestExisting(block, samePhase: false);
      if (i != null) {
        put(plan.tracks[i], i, block);
        continue;
      }
      Track? best;
      var bestDistance = double.infinity;
      for (final track in library) {
        if (existingIds.contains(track.id) ||
            phasesById.containsKey(track.id) ||
            !allowed(track, block) || !fits(track, block) ||
            track.duration == null || track.duration! <= Duration.zero) {
          continue;
        }
        final d = distance(track, block);
        if (best == null || d < bestDistance) {
          best = track;
          bestDistance = d;
        }
      }
      if (best == null) {
        missing.add(block.phase);
      } else {
        put(best, plan.tracks.length + added.length, block);
        added.add(best);
      }
    }

    // Keep every remaining original occurrence, balancing repeated blocks.
    for (var i = 0; i < plan.tracks.length; i++) {
      if (used.contains(i)) continue;
      final track = plan.tracks[i];
      final eligible = blocks.where((b) => allowed(track, b) &&
          (oldPhase(i) == b.phase || fits(track, b))).toList();
      eligible.sort((a, b) {
        final aOld = oldPhase(i) == a.phase;
        final bOld = oldPhase(i) == b.phase;
        if (aOld != bOld) return aOld ? -1 : 1;
        if (a.phase == b.phase) return a.fill.compareTo(b.fill);
        return distance(track, a).compareTo(distance(track, b));
      });
      if (eligible.isEmpty) {
        unplaced.add(track);
      } else {
        put(track, i, eligible.first);
      }
    }

    final selections = <SpinningSelection>[];
    for (final block in blocks) {
      block.entries.sort((a, b) => a.index.compareTo(b.index));
      for (final entry in block.entries) {
        final previous = entry.index < plan.selections.length &&
            entry.index < plan.tracks.length
            ? plan.selections[entry.index] : null;
        final same = previous != null && previous.track.id == entry.track.id &&
            previous.phase == block.phase;
        selections.add(SpinningSelection(
          track: entry.track, phase: block.phase,
          targetBpm: same ? previous!.targetBpm : block.target,
          score: same ? previous!.score : 0,
        ));
      }
    }
    final repaired = SpinningPlan(
      duration: plan.duration, phases: plan.phases, curve: plan.curve,
      phaseDurations: plan.phaseDurations,
      tracks: selections.map((s) => s.track).toList(),
      selections: selections,
    );
    return SpinningPlanRepairResult(repaired,
        List.unmodifiable(added), List.unmodifiable(unplaced),
        List.unmodifiable(missing));
  }
}
