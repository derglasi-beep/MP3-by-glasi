import 'dart:math';

import '../models/track.dart';

enum SpinningPhase { warmup, build, load, peak, cooldown, recovery }

enum SpinningTrainingProfile { cadence, heartRate, power, interval }

class CustomBpmSegment {
  final String label;
  final Duration duration;
  final int minBpm;
  final int maxBpm;
  final int? minHeartRatePercent;
  final int? maxHeartRatePercent;
  final SpinningPhase phase;

  const CustomBpmSegment({
    required this.label,
    required this.duration,
    required this.minBpm,
    required this.maxBpm,
    this.minHeartRatePercent,
    this.maxHeartRatePercent,
    required this.phase,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'durationSeconds': duration.inSeconds,
        'minBpm': minBpm,
        'maxBpm': maxBpm,
        'minHeartRatePercent': minHeartRatePercent,
        'maxHeartRatePercent': maxHeartRatePercent,
        'phase': phase.name,
      };

  factory CustomBpmSegment.fromJson(Map<String, dynamic> json) {
    final phaseName = json['phase']?.toString();
    final phase = SpinningPhase.values.firstWhere(
      (value) => value.name == phaseName,
      orElse: () => SpinningPhase.load,
    );
    return CustomBpmSegment(
      label: json['label']?.toString() ?? 'Intervall',
      duration: Duration(
        seconds: (json['durationSeconds'] as num?)?.toInt() ?? 300,
      ),
      minBpm: (json['minBpm'] as num?)?.toInt() ?? 120,
      maxBpm: (json['maxBpm'] as num?)?.toInt() ?? 140,
      minHeartRatePercent: (json['minHeartRatePercent'] as num?)?.toInt(),
      maxHeartRatePercent: (json['maxHeartRatePercent'] as num?)?.toInt(),
      phase: phase,
    );
  }
}

class CustomBpmProfile {
  final String id;
  final String name;
  final int? maxHeartRate;
  final List<CustomBpmSegment> segments;

  const CustomBpmProfile({
    required this.id,
    required this.name,
    this.maxHeartRate,
    required this.segments,
  });

  Duration get duration => segments.fold(
        Duration.zero,
        (total, segment) => total + segment.duration,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'maxHeartRate': maxHeartRate,
        'segments': segments.map((segment) => segment.toJson()).toList(),
      };

  factory CustomBpmProfile.fromJson(Map<String, dynamic> json) =>
      CustomBpmProfile(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Eigenes Profil',
        maxHeartRate: (json['maxHeartRate'] as num?)?.toInt(),
        segments: [
          for (final item in (json['segments'] as List? ?? const []))
            if (item is Map)
              CustomBpmSegment.fromJson(Map<String, dynamic>.from(item)),
        ],
      );
}

class _SpinningCurveBlock {
  final SpinningPhase phase;
  final double share;
  final List<double> pattern;

  const _SpinningCurveBlock(this.phase, this.share, this.pattern);
}

class SpinningPhaseSpec {
  final SpinningPhase phase;
  final String label;
  final int minBpm;
  final int maxBpm;
  final double share;

  const SpinningPhaseSpec({
    required this.phase,
    required this.label,
    required this.minBpm,
    required this.maxBpm,
    required this.share,
  });
}

class SpinningCurvePoint {
  final Duration position;
  final double targetBpm;
  final SpinningPhase phase;
  final double tolerance;

  const SpinningCurvePoint({
    required this.position,
    required this.targetBpm,
    required this.phase,
    required this.tolerance,
  });
}

class SpinningSelection {
  final Track track;
  final double targetBpm;
  final SpinningPhase phase;
  final double score;

  const SpinningSelection({
    required this.track,
    required this.targetBpm,
    required this.phase,
    required this.score,
  });
}

class SpinningPlan {
  final Duration duration;
  final List<Track> tracks;
  final List<SpinningPhaseSpec> phases;
  final List<SpinningCurvePoint> curve;
  final List<SpinningSelection> selections;
  final Map<SpinningPhase, Duration> phaseDurations;

  const SpinningPlan({
    required this.duration,
    required this.tracks,
    required this.phases,
    this.curve = const [],
    this.selections = const [],
    this.phaseDurations = const <SpinningPhase, Duration>{},
  });
}

class SpinningPlaylistService {
  final Random _random = Random();
  static const defaultPhases = <SpinningPhaseSpec>[
    SpinningPhaseSpec(phase: SpinningPhase.warmup, label: 'Warm-up', minBpm: 90, maxBpm: 110, share: .15),
    SpinningPhaseSpec(phase: SpinningPhase.build, label: 'Aufbau', minBpm: 110, maxBpm: 130, share: .20),
    SpinningPhaseSpec(phase: SpinningPhase.load, label: 'Belastung', minBpm: 125, maxBpm: 145, share: .30),
    SpinningPhaseSpec(phase: SpinningPhase.peak, label: 'Peak', minBpm: 140, maxBpm: 160, share: .20),
    SpinningPhaseSpec(phase: SpinningPhase.cooldown, label: 'Cool-down', minBpm: 90, maxBpm: 110, share: .15),
  ];

  static const heartRatePhases = <SpinningPhaseSpec>[
    SpinningPhaseSpec(phase: SpinningPhase.warmup, label: 'Warm-up', minBpm: 90, maxBpm: 108, share: .20),
    SpinningPhaseSpec(phase: SpinningPhase.build, label: 'Aufbau', minBpm: 105, maxBpm: 125, share: .25),
    SpinningPhaseSpec(phase: SpinningPhase.load, label: 'Belastung', minBpm: 120, maxBpm: 140, share: .30),
    SpinningPhaseSpec(phase: SpinningPhase.peak, label: 'Peak', minBpm: 135, maxBpm: 150, share: .10),
    SpinningPhaseSpec(phase: SpinningPhase.cooldown, label: 'Cool-down', minBpm: 90, maxBpm: 110, share: .15),
  ];

  static const intervalPhases = <SpinningPhaseSpec>[
    SpinningPhaseSpec(phase: SpinningPhase.warmup, label: 'Warm-up', minBpm: 90, maxBpm: 110, share: .15),
    SpinningPhaseSpec(phase: SpinningPhase.build, label: 'Aufbau', minBpm: 110, maxBpm: 130, share: .08),
    SpinningPhaseSpec(phase: SpinningPhase.recovery, label: 'Erholung', minBpm: 100, maxBpm: 120, share: .24),
    SpinningPhaseSpec(phase: SpinningPhase.load, label: 'Bergfahrt', minBpm: 125, maxBpm: 145, share: .26),
    SpinningPhaseSpec(phase: SpinningPhase.peak, label: 'Schnelles Intervall', minBpm: 150, maxBpm: 165, share: .12),
    SpinningPhaseSpec(phase: SpinningPhase.cooldown, label: 'Cool-down', minBpm: 90, maxBpm: 108, share: .15),
  ];

  static const powerPhases = <SpinningPhaseSpec>[
    SpinningPhaseSpec(phase: SpinningPhase.warmup, label: 'Warm-up', minBpm: 90, maxBpm: 110, share: .15),
    SpinningPhaseSpec(phase: SpinningPhase.build, label: 'Aufbau', minBpm: 110, maxBpm: 135, share: .15),
    SpinningPhaseSpec(phase: SpinningPhase.load, label: 'Belastung', minBpm: 125, maxBpm: 150, share: .25),
    SpinningPhaseSpec(phase: SpinningPhase.peak, label: 'Peak', minBpm: 145, maxBpm: 165, share: .30),
    SpinningPhaseSpec(phase: SpinningPhase.cooldown, label: 'Cool-down', minBpm: 90, maxBpm: 110, share: .15),
  ];

  /// HFmax-Ziele der Standardprofile. Herztraining setzt bewusst auf
  /// moderate Ausdauerbelastung statt Spitzen in Zone 5.
  /// Calculates the actual session HF limit, never allowing a track-specific
  /// or manual adjustment to raise the phase ceiling.
  ///
  /// The minimum is reduced to the effective ceiling if needed, so displayed
  /// target ranges remain valid even when a lower limit was selected.
  static ({int min, int max}) effectiveHeartRateRange({
    required ({int min, int max}) phaseRange,
    int? trackMaxPercent,
    int? manualMaxPercent,
  }) {
    var ceiling = phaseRange.max;
    if (trackMaxPercent != null && trackMaxPercent < ceiling) {
      ceiling = trackMaxPercent;
    }
    if (manualMaxPercent != null && manualMaxPercent < ceiling) {
      ceiling = manualMaxPercent;
    }
    return (
      min: phaseRange.min > ceiling ? ceiling : phaseRange.min,
      max: ceiling,
    );
  }

  static ({int min, int max}) heartRateRange(
    SpinningTrainingProfile profile,
    SpinningPhase phase,
  ) {
    if (profile == SpinningTrainingProfile.interval) {
      return switch (phase) {
        SpinningPhase.warmup => (min: 60, max: 69),
        SpinningPhase.build => (min: 65, max: 74),
        SpinningPhase.recovery => (min: 60, max: 74),
        SpinningPhase.load => (min: 75, max: 85),
        SpinningPhase.peak => (min: 85, max: 89),
        SpinningPhase.cooldown => (min: 60, max: 65),
      };
    }
    if (profile == SpinningTrainingProfile.heartRate) {
      return switch (phase) {
        SpinningPhase.warmup => (min: 60, max: 65),
        SpinningPhase.build => (min: 65, max: 69),
        SpinningPhase.recovery => (min: 60, max: 69),
        SpinningPhase.load => (min: 70, max: 79),
        SpinningPhase.peak => (min: 80, max: 85),
        SpinningPhase.cooldown => (min: 60, max: 65),
      };
    }
    return switch (phase) {
      SpinningPhase.warmup => (min: 60, max: 69),
      SpinningPhase.build => (min: 70, max: 79),
      SpinningPhase.recovery => (min: 60, max: 74),
      SpinningPhase.load => (min: 80, max: 89),
      SpinningPhase.peak => (min: 90, max: 95),
      SpinningPhase.cooldown => (min: 60, max: 65),
    };
  }

  static List<SpinningPhaseSpec> phasesForProfile(
    SpinningTrainingProfile profile,
  ) =>
      switch (profile) {
        SpinningTrainingProfile.cadence => defaultPhases,
        SpinningTrainingProfile.heartRate => heartRatePhases,
        SpinningTrainingProfile.power => powerPhases,
        SpinningTrainingProfile.interval => intervalPhases,
      };

  SpinningPlan build({
    required List<Track> library,
    required Duration duration,
    List<SpinningPhaseSpec> phases = defaultPhases,
    SpinningTrainingProfile profile = SpinningTrainingProfile.cadence,
    Map<String, Set<SpinningPhase>> phaseEligibility = const {},
    List<SpinningCurvePoint>? curveOverride,
  }) {
    final usable = library.where((t) => t.bpm != null && t.bpm! > 0).toList();
    final phaseDurations = curveOverride == null
        ? standardPhaseDurations(duration, phases: phases)
        : _phaseDurationsFromCurve(curveOverride, duration);
    if (usable.isEmpty || duration <= Duration.zero) {
      return SpinningPlan(
        duration: duration,
        tracks: const [],
        phases: phases,
        phaseDurations: phaseDurations,
      );
    }

    final curve = curveOverride ??
        buildCurve(duration, phases: phases, profile: profile);
    final selected = <Track>[];
    final selections = <SpinningSelection>[];
    final used = <String>{};
    var elapsed = Duration.zero;
    Track? previous;
    // The same recovery song is replayed from the beginning in each interval
    // recovery block, giving all recoveries exactly the same music duration.
    Track? intervalRecoveryTrack;

    // Preserve every actual curve block, including phases that recur later
    // (for example Build -> Load -> Build -> Peak). The old loop sampled
    // only at song start times and silently skipped short intervening blocks.
    final blocks = <({Duration start, Duration end, SpinningPhase phase})>[];
    if (curve.isNotEmpty) {
      var blockStart = Duration.zero;
      var blockPhase = curve.first.phase;
      for (final point in curve) {
        if (point.phase == blockPhase) continue;
        if (point.position > blockStart) {
          blocks.add((
            start: blockStart,
            end: point.position,
            phase: blockPhase,
          ));
        }
        blockStart = point.position;
        blockPhase = point.phase;
      }
      if (blockStart < duration) {
        blocks.add((
          start: blockStart,
          end: duration,
          phase: blockPhase,
        ));
      }
    }

    final intervalSongMode =
        profile == SpinningTrainingProfile.interval && curveOverride == null;

    // Reserve one recovery song before selecting effort songs. Otherwise a
    // small library can use every available track in early blocks, leaving
    // no recovery candidate at the first interval break.
    if (intervalSongMode) {
      final recoveryBlocks =
          blocks.where((block) => block.phase == SpinningPhase.recovery);
      if (recoveryBlocks.isNotEmpty) {
        final recoveryStart = recoveryBlocks.first.start;
        final point = _curveAt(curve, recoveryStart);
        var candidates = usable.where((track) {
          final allowed = phaseEligibility[track.id];
          return allowed == null ||
              allowed.isEmpty ||
              allowed.contains(SpinningPhase.recovery);
        }).toList();
        if (candidates.isEmpty) {
          candidates = usable.where((track) {
            final allowed = phaseEligibility[track.id];
            return allowed == null || allowed.isEmpty;
          }).toList();
        }
        if (candidates.isNotEmpty) {
          candidates.sort((a, b) {
            double score(Track track) {
              final seconds = _planningDuration(track).inSeconds;
              return _score(track, point, null, const Duration(minutes: 3)) -
                  (seconds - 180).abs() / 120 * .2;
            }
            return score(b).compareTo(score(a));
          });
          intervalRecoveryTrack = candidates.first;
        }
      }
    }

    bool eligibleFor(Track track, SpinningPhase phase) {
      final allowed = phaseEligibility[track.id];
      return allowed == null || allowed.isEmpty || allowed.contains(phase);
    }

    for (var blockIndex = 0; blockIndex < blocks.length; blockIndex++) {
      final block = blocks[blockIndex];
      final intervalRecovery =
          intervalSongMode && block.phase == SpinningPhase.recovery;
      var firstInBlock = true;
      // The overall song duration stays close to the plan; overshoot in one
      // block reduces the number of extra songs in later blocks. We still
      // reserve one song per block whenever enough eligible music exists.
      while (firstInBlock ||
          (!intervalRecovery &&
              (intervalSongMode || selected.length < usable.length) &&
              // Small libraries need one song for each distinct training
              // block before any phase can consume a second song.
              (intervalSongMode || usable.length > blocks.length) &&
              !(intervalSongMode && (block.phase == SpinningPhase.warmup ||
                  block.phase == SpinningPhase.build)) &&
              elapsed + const Duration(seconds: 60) < block.end)) {
        final rawPosition = elapsed > block.start ? elapsed : block.start;
        final position =
            rawPosition < block.end ? rawPosition : block.start;
        var point = _curveAt(curve, position);
        if (point.phase != block.phase) {
          point = _curveAt(curve, block.start);
        }
        final remaining = block.end > elapsed
            ? block.end - elapsed
            : Duration.zero;
        Track chosen;
        if (intervalRecovery && intervalRecoveryTrack != null) {
          chosen = intervalRecoveryTrack;
        } else {
          var candidates = usable.where((track) {
            if (used.contains(track.id) ||
                (intervalSongMode && !intervalRecovery &&
                    track.id == intervalRecoveryTrack?.id)) {
              return false;
            }
            final allowed = phaseEligibility[track.id];
            return allowed == null ||
                allowed.isEmpty ||
                allowed.contains(block.phase);
          }).toList();

          // Keep backwards compatibility for libraries without phase tagging.
          if (candidates.isEmpty) {
            candidates = usable.where((track) {
              if (used.contains(track.id) ||
                  (intervalSongMode && !intervalRecovery &&
                      track.id == intervalRecoveryTrack?.id)) {
                return false;
              }
              final allowed = phaseEligibility[track.id];
              return allowed == null || allowed.isEmpty;
            }).toList();
          }
          if (candidates.isEmpty && firstInBlock && !intervalRecovery) {
            // Reserve at least one song for each phase. A short music library
            // should not turn Warm-up -> Aufbau -> Peak into Warm-up -> Peak.
            candidates = usable.where((track) {
              if (intervalSongMode &&
                  track.id == intervalRecoveryTrack?.id) return false;
              final allowed = phaseEligibility[track.id];
              return allowed != null && allowed.contains(block.phase);
            }).toList();
            if (candidates.isEmpty) {
              candidates = usable.where((track) {
                if (intervalSongMode &&
                    track.id == intervalRecoveryTrack?.id) return false;
                final allowed = phaseEligibility[track.id];
                return allowed == null || allowed.isEmpty;
              }).toList();
            }
          }
          if (candidates.isEmpty && intervalSongMode && !intervalRecovery) {
            // Repeated recovery selections count toward selected.length, but
            // must never exhaust the number of permitted effort blocks.
            // Prefer unused effort songs; once exhausted, reuse an eligible
            // effort track rather than silently omitting Load/Peak.
            candidates = usable.where((track) {
              if (track.id == intervalRecoveryTrack?.id) return false;
              final allowed = phaseEligibility[track.id];
              return allowed == null ||
                  allowed.isEmpty ||
                  allowed.contains(block.phase);
            }).toList();
            if (candidates.isEmpty) {
              candidates = usable.where((track) =>
                  track.id != intervalRecoveryTrack?.id &&
                  (phaseEligibility[track.id] == null ||
                      phaseEligibility[track.id]!.isEmpty)).toList();
            }
          }
          if (candidates.isEmpty) break;

          // Preserve scarce unused songs for later phases. In particular,
          // a flexible song must not be consumed by Warm-up when it is
          // the only remaining candidate for Aufbau or Cool-down.
          // Prefer the best remaining option rather than dropping the
          // current block if every candidate is needed later.
          if (!intervalRecovery && candidates.length > 1) {
            final reservedIds = <String>{};
            final futurePhases = blocks
                .skip(blockIndex + 1)
                .map((future) => future.phase)
                .where((phase) =>
                    phase != block.phase &&
                    !(intervalSongMode &&
                        phase == SpinningPhase.recovery &&
                        intervalRecoveryTrack != null))
                .toSet();
            for (final futurePhase in futurePhases) {
              final alternatives = usable.where((track) =>
                  !used.contains(track.id) &&
                  !(intervalSongMode &&
                      track.id == intervalRecoveryTrack?.id) &&
                  eligibleFor(track, futurePhase)).toList();
              if (alternatives.length == 1) {
                reservedIds.add(alternatives.single.id);
              }
            }
            final unreserved = candidates.where((track) =>
                !reservedIds.contains(track.id)).toList();
            if (unreserved.isNotEmpty) candidates = unreserved;
          }

          if (intervalRecovery) {
            // Prefer a short, reliably repeatable song for recovery.
            // Longer or variable-length work tracks remain unrestricted.
            candidates.sort((a, b) {
              double recoveryScore(Track track) {
                final seconds = _planningDuration(track).inSeconds;
                final durationPenalty = (seconds - 180).abs() / 120;
                return _score(track, point, previous, remaining) -
                    durationPenalty * .2;
              }
              return recoveryScore(b).compareTo(recoveryScore(a));
            });
            chosen = candidates.first;
            intervalRecoveryTrack = chosen;
          } else {
            candidates.sort((a, b) => _score(b, point, previous, remaining)
                .compareTo(_score(a, point, previous, remaining)));

            final topCount = min(8, candidates.length);
            final top = candidates.take(topCount).toList();
            if (previous != null) {
              final distinctArtists = top.where((track) =>
                  track.artist.trim().toLowerCase() !=
                  previous!.artist.trim().toLowerCase()).toList();
              if (distinctArtists.isNotEmpty) {
                top
                  ..clear()
                  ..addAll(distinctArtists);
              }
            }
            chosen = top[_random.nextInt(top.length)];
          }
        }
        final score = _score(chosen, point, previous, remaining);
        selected.add(chosen);
        selections.add(SpinningSelection(
          track: chosen,
          targetBpm: point.targetBpm,
          phase: block.phase,
          score: score,
        ));
        used.add(chosen.id);
        previous = chosen;
        elapsed += _planningDuration(chosen);
        firstInBlock = false;
      }
    }

    // A full-length song can carry the running time past the last
    // phase boundary. Reserve a separate Cool-down song nonetheless, so
    // manual or automatic phase navigation can always reach it.
    final hasCooldown = selections.any(
      (selection) => selection.phase == SpinningPhase.cooldown,
    );
    final cooldownDuration =
        phaseDurations[SpinningPhase.cooldown] ?? Duration.zero;
    if (!hasCooldown && cooldownDuration > Duration.zero) {
      final cooldownStart = duration - cooldownDuration;
      final cooldownPoint = _curveAt(curve, cooldownStart);
      var candidates = usable.where((track) {
        if (used.contains(track.id)) return false;
        final allowed = phaseEligibility[track.id];
        return allowed == null ||
            allowed.isEmpty ||
            allowed.contains(SpinningPhase.cooldown);
      }).toList();
      if (candidates.isEmpty && intervalSongMode) {
        candidates = usable.where((track) {
          if (track.id == intervalRecoveryTrack?.id) return false;
          final allowed = phaseEligibility[track.id];
          return allowed == null ||
              allowed.isEmpty ||
              allowed.contains(SpinningPhase.cooldown);
        }).toList();
      }
      candidates.sort((a, b) =>
          _score(b, cooldownPoint, previous, cooldownDuration).compareTo(
            _score(a, cooldownPoint, previous, cooldownDuration),
          ));
      if (candidates.isNotEmpty) {
        final chosen = candidates.first;
        selected.add(chosen);
        selections.add(
          SpinningSelection(
            track: chosen,
            targetBpm: cooldownPoint.targetBpm,
            phase: SpinningPhase.cooldown,
            score: _score(
              chosen,
              cooldownPoint,
              previous,
              cooldownDuration,
            ),
          ),
        );
      }
    }

    return SpinningPlan(
      duration: duration,
      tracks: selected,
      phases: phases,
      curve: curve,
      selections: selections,
      phaseDurations: phaseDurations,
    );
  }

  SpinningPlan buildFromTracks({
    required List<Track> tracks,
    required Duration duration,
    List<SpinningPhaseSpec> phases = defaultPhases,
    SpinningTrainingProfile profile = SpinningTrainingProfile.cadence,
    List<SpinningCurvePoint>? curveOverride,
  }) {
    final usable = tracks.where((t) => t.bpm != null && t.bpm! > 0).toList();
    final curve = curveOverride ??
        buildCurve(duration, phases: phases, profile: profile);
    final phaseDurations = curveOverride == null
        ? standardPhaseDurations(duration, phases: phases)
        : _phaseDurationsFromCurve(curve, duration);
    final selections = <SpinningSelection>[];
    var elapsed = Duration.zero;

    for (final track in usable) {
      final point = _curveAt(curve, elapsed);
      selections.add(
        SpinningSelection(
          track: track,
          targetBpm: point.targetBpm,
          phase: point.phase,
          score: _score(track, point, selections.isEmpty ? null : selections.last.track, duration - elapsed),
        ),
      );
      elapsed += _planningDuration(track);
    }

    return SpinningPlan(
      duration: duration,
      tracks: usable,
      phases: phases,
      curve: curve,
      selections: selections,
      phaseDurations: phaseDurations,
    );
  }

  SpinningPlan buildFromPhaseTracks({
    required Map<SpinningPhase, List<Track>> phaseTracks,
    required Duration duration,
    List<SpinningPhaseSpec> phases = defaultPhases,
    SpinningTrainingProfile profile = SpinningTrainingProfile.cadence,
  }) {
    final curve = buildCurve(duration, phases: phases, profile: profile);
    final phaseDurations = standardPhaseDurations(duration, phases: phases);
    final selections = <SpinningSelection>[];
    final tracks = <Track>[];
    final used = <String>{};
    Track? previous;

    if (profile == SpinningTrainingProfile.interval) {
      // Use the first chosen recovery song repeatedly in curve order.
      final specs = {for (final spec in phases) spec.phase: spec};
      final positions = <SpinningPhase, int>{};
      final recoverySongs = phaseTracks[SpinningPhase.recovery] ?? const <Track>[];
      Track? recoverySong;
      for (final song in recoverySongs) {
        if (song.bpm != null && song.bpm! > 0) {
          recoverySong = song;
          break;
        }
      }
      SpinningPhase? lastPhase;
      for (final point in curve) {
        if (point.phase == lastPhase) continue;
        lastPhase = point.phase;
        final phase = point.phase;
        final available = phaseTracks[phase] ?? const <Track>[];
        Track? chosen;
        if (phase == SpinningPhase.recovery) {
          chosen = recoverySong;
        } else {
          var index = positions[phase] ?? 0;
          while (index < available.length) {
            final candidate = available[index++];
            if (candidate.bpm != null && candidate.bpm! > 0 &&
                used.add(candidate.id)) {
              chosen = candidate;
              break;
            }
          }
          positions[phase] = index;
        }
        if (chosen == null) continue;
        final spec = specs[phase];
        if (spec == null) continue;
        tracks.add(chosen);
        selections.add(SpinningSelection(
          track: chosen,
          targetBpm: (spec.minBpm + spec.maxBpm) / 2,
          phase: phase,
          score: _score(chosen, point, previous, _planningDuration(chosen)),
        ));
        previous = chosen;
      }
      return SpinningPlan(
        duration: duration,
        tracks: tracks,
        phases: phases,
        curve: curve,
        selections: selections,
        phaseDurations: phaseDurations,
      );
    }

    for (final spec in phases) {
      final selectedForPhase = phaseTracks[spec.phase] ?? const <Track>[];
      for (final track in selectedForPhase) {
        if (track.bpm == null || track.bpm! <= 0 || !used.add(track.id)) {
          continue;
        }

        final targetBpm = (spec.minBpm + spec.maxBpm) / 2;
        final point = SpinningCurvePoint(
          position: Duration.zero,
          targetBpm: targetBpm,
          phase: spec.phase,
          tolerance: spec.phase == SpinningPhase.peak ? 5 : 7,
        );

        tracks.add(track);
        selections.add(
          SpinningSelection(
            track: track,
            targetBpm: targetBpm,
            phase: spec.phase,
            score: _score(
              track,
              point,
              previous,
              _planningDuration(track),
            ),
          ),
        );
        previous = track;
      }
    }

    return SpinningPlan(
      duration: duration,
      tracks: tracks,
      phases: phases,
      curve: curve,
      selections: selections,
      phaseDurations: phaseDurations,
    );
  }

  List<Duration> scaledCustomSegmentDurations(
    CustomBpmProfile profile,
    Duration targetDuration,
  ) {
    if (profile.segments.isEmpty || targetDuration <= Duration.zero) {
      return const <Duration>[];
    }

    var fixedMs = 0;
    var flexibleSourceMs = 0;
    for (final segment in profile.segments) {
      if (segment.phase == SpinningPhase.warmup ||
          segment.phase == SpinningPhase.cooldown) {
        fixedMs += segment.duration.inMilliseconds;
      } else {
        flexibleSourceMs += segment.duration.inMilliseconds;
      }
    }

    final targetMs = targetDuration.inMilliseconds;
    if (targetMs < fixedMs) {
      return const <Duration>[];
    }

    if (flexibleSourceMs <= 0) {
      return targetMs == fixedMs
          ? profile.segments.map((segment) => segment.duration).toList()
          : const <Duration>[];
    }

    final flexibleTargetMs = targetMs - fixedMs;
    final scale = flexibleTargetMs / flexibleSourceMs;
    final resultMs = List<int>.filled(profile.segments.length, 0);
    var allocatedFlexibleMs = 0;
    var lastFlexibleIndex = -1;

    for (var i = 0; i < profile.segments.length; i++) {
      final segment = profile.segments[i];
      if (segment.phase == SpinningPhase.warmup ||
          segment.phase == SpinningPhase.cooldown) {
        resultMs[i] = segment.duration.inMilliseconds;
      } else {
        lastFlexibleIndex = i;
        final value = (segment.duration.inMilliseconds * scale).round();
        resultMs[i] = max(0, value);
        allocatedFlexibleMs += resultMs[i];
      }
    }

    final residue = flexibleTargetMs - allocatedFlexibleMs;
    if (lastFlexibleIndex >= 0 && residue != 0) {
      resultMs[lastFlexibleIndex] =
          max(0, resultMs[lastFlexibleIndex] + residue);
    }

    return [
      for (final value in resultMs) Duration(milliseconds: value),
    ];
  }

  List<SpinningCurvePoint> buildCustomCurve(
    CustomBpmProfile profile, {
    Duration? targetDuration,
  }) {
    if (profile.segments.isEmpty) return const <SpinningCurvePoint>[];

    final sourceDuration = profile.duration;
    if (sourceDuration <= Duration.zero) {
      return const <SpinningCurvePoint>[];
    }

    final effectiveDuration = targetDuration != null &&
            targetDuration > Duration.zero
        ? targetDuration
        : sourceDuration;
    final segmentDurations =
        scaledCustomSegmentDurations(profile, effectiveDuration);
    if (segmentDurations.length != profile.segments.length) {
      return const <SpinningCurvePoint>[];
    }

    final points = <SpinningCurvePoint>[];
    var elapsed = Duration.zero;

    for (var index = 0; index < profile.segments.length; index++) {
      final segment = profile.segments[index];
      final segmentDuration = segmentDurations[index];
      if (segmentDuration <= Duration.zero) continue;
      final min = segment.minBpm.toDouble();
      final max = segment.maxBpm.toDouble();
      final startTarget = min <= max ? min : max;
      final endTarget = min <= max ? max : min;
      final midpoint = (startTarget + endTarget) / 2;

      points.add(
        SpinningCurvePoint(
          position: elapsed,
          targetBpm: midpoint,
          phase: segment.phase,
          tolerance: ((endTarget - startTarget) / 2).clamp(4, 15).toDouble(),
        ),
      );

      elapsed += segmentDuration;

      points.add(
        SpinningCurvePoint(
          position: elapsed,
          targetBpm: midpoint,
          phase: segment.phase,
          tolerance: ((endTarget - startTarget) / 2).clamp(4, 15).toDouble(),
        ),
      );
    }

    return points;
  }

  Map<SpinningPhase, Duration> _phaseDurationsFromCurve(
    List<SpinningCurvePoint> curve,
    Duration totalDuration,
  ) {
    if (curve.isEmpty || totalDuration <= Duration.zero) {
      return const <SpinningPhase, Duration>{};
    }

    final resultMs = <SpinningPhase, int>{
      for (final phase in SpinningPhase.values) phase: 0,
    };

    for (var i = 0; i < curve.length; i++) {
      final start = curve[i].position;
      final end = i + 1 < curve.length
          ? curve[i + 1].position
          : totalDuration;
      final delta = end - start;
      if (delta > Duration.zero) {
        resultMs[curve[i].phase] =
            (resultMs[curve[i].phase] ?? 0) + delta.inMilliseconds;
      }
    }

    return {
      for (final phase in SpinningPhase.values)
        phase: Duration(milliseconds: resultMs[phase] ?? 0),
    };
  }

  Map<SpinningPhase, Duration> standardPhaseDurations(
    Duration duration, {
    List<SpinningPhaseSpec> phases = defaultPhases,
  }) {
    if (duration <= Duration.zero || phases.isEmpty) {
      return <SpinningPhase, Duration>{};
    }

    final totalMs = duration.inMilliseconds;
    final weights = <SpinningPhase, double>{};
    for (final spec in phases) {
      weights[spec.phase] = (weights[spec.phase] ?? 0) + spec.share;
    }

    final totalWeight = weights.values.fold<double>(0, (sum, value) => sum + value);
    if (totalWeight <= 0) return <SpinningPhase, Duration>{};

    double rawMs(SpinningPhase phase) =>
        totalMs * ((weights[phase] ?? 0) / totalWeight);

    final shortSession = duration <= const Duration(minutes: 45);
    final warmupCap = shortSession
        ? const Duration(minutes: 8)
        : const Duration(minutes: 10);
    final cooldownCap = shortSession
        ? const Duration(minutes: 6)
        : const Duration(minutes: 8);

    final warmupMs = min(
      rawMs(SpinningPhase.warmup),
      warmupCap.inMilliseconds.toDouble(),
    );
    final cooldownMs = min(
      rawMs(SpinningPhase.cooldown),
      cooldownCap.inMilliseconds.toDouble(),
    );

    final workPhases = <SpinningPhase>[
      SpinningPhase.build,
      SpinningPhase.load,
      SpinningPhase.peak,
      SpinningPhase.recovery,
    ];
    final workWeight = workPhases.fold<double>(
      0,
      (sum, phase) => sum + (weights[phase] ?? 0),
    );
    final remainingMs = max(0.0, totalMs - warmupMs - cooldownMs);

    final resultMs = <SpinningPhase, int>{
      SpinningPhase.warmup: warmupMs.round(),
      SpinningPhase.cooldown: cooldownMs.round(),
    };

    var allocatedWorkMs = 0;
    for (var i = 0; i < workPhases.length; i++) {
      final phase = workPhases[i];
      final isLast = i == workPhases.length - 1;
      final value = isLast
          ? remainingMs.round() - allocatedWorkMs
          : workWeight <= 0
              ? 0
              : (remainingMs * ((weights[phase] ?? 0) / workWeight)).round();
      resultMs[phase] = max(0, value);
      allocatedWorkMs += max(0, value);
    }

    // Any millisecond-level rounding residue goes to a working phase, never
    // to warm-up/cool-down, so their hard caps remain exact.
    final allocatedTotal = resultMs.values.fold<int>(0, (sum, value) => sum + value);
    final residue = totalMs - allocatedTotal;
    if (residue != 0) {
      final phase = workPhases.firstWhere(
        (item) => (weights[item] ?? 0) > 0,
        orElse: () => SpinningPhase.load,
      );
      resultMs[phase] = max(0, (resultMs[phase] ?? 0) + residue);
    }

    return {
      for (final phase in SpinningPhase.values)
        phase: Duration(milliseconds: resultMs[phase] ?? 0),
    };
  }

  List<SpinningCurvePoint> buildCurve(
    Duration duration, {
    List<SpinningPhaseSpec> phases = defaultPhases,
    SpinningTrainingProfile profile = SpinningTrainingProfile.cadence,
  }) {
    if (duration <= Duration.zero || phases.isEmpty) {
      return const <SpinningCurvePoint>[];
    }

    final variant = _random.nextInt(3);
    final specs = {for (final spec in phases) spec.phase: spec};
    final blocks = _curveBlocks(profile, variant);
    final phaseDurations = standardPhaseDurations(
      duration,
      phases: phases,
    );

    final phaseBlockWeights = <SpinningPhase, double>{};
    for (final block in blocks) {
      phaseBlockWeights[block.phase] =
          (phaseBlockWeights[block.phase] ?? 0) + block.share;
    }

    final blockDurationsMs = List<int>.filled(blocks.length, 0);
    final allocatedByPhase = <SpinningPhase, int>{};
    final lastIndexByPhase = <SpinningPhase, int>{};
    for (var i = 0; i < blocks.length; i++) {
      lastIndexByPhase[blocks[i].phase] = i;
    }

    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final phaseBudgetMs =
          phaseDurations[block.phase]?.inMilliseconds ?? 0;
      final phaseWeight = phaseBlockWeights[block.phase] ?? 0;
      final isLastForPhase = lastIndexByPhase[block.phase] == i;

      final value = isLastForPhase
          ? phaseBudgetMs - (allocatedByPhase[block.phase] ?? 0)
          : phaseWeight <= 0
              ? 0
              : (phaseBudgetMs * (block.share / phaseWeight)).round();

      blockDurationsMs[i] = max(0, value);
      allocatedByPhase[block.phase] =
          (allocatedByPhase[block.phase] ?? 0) + blockDurationsMs[i];
    }

    final points = <SpinningCurvePoint>[];
    var elapsed = Duration.zero;
    double? previousTarget;
    var globalSample = 0;

    for (var blockIndex = 0; blockIndex < blocks.length; blockIndex++) {
      final block = blocks[blockIndex];
      final spec = specs[block.phase];
      if (spec == null) continue;

      final blockDuration = Duration(
        milliseconds: blockDurationsMs[blockIndex],
      );
      if (blockDuration <= Duration.zero) continue;

      final min = spec.minBpm.toDouble();
      final max = spec.maxBpm.toDouble();
      final span = max - min;
      final anchors = <double>[
        for (final value in block.pattern)
          min + span * value.clamp(0.0, 1.0),
      ];
      if (anchors.isEmpty) continue;

      if (previousTarget != null) {
        final blend = profile == SpinningTrainingProfile.heartRate ? .72 : .45;
        anchors[0] = (
          previousTarget * blend + anchors.first * (1 - blend)
        ).clamp(min, max).toDouble();
      }

      if (profile == SpinningTrainingProfile.power) {
        for (var i = 0; i < anchors.length; i++) {
          final fraction =
              anchors.length == 1 ? 0.0 : i / (anchors.length - 1);
          points.add(
            SpinningCurvePoint(
              position: elapsed +
                  Duration(
                    milliseconds:
                        (blockDuration.inMilliseconds * fraction).round(),
                  ),
              targetBpm: anchors[i],
              phase: block.phase,
              tolerance: block.phase == SpinningPhase.peak ? 5 : 7,
            ),
          );
        }
      } else {
        final samplesPerSegment =
            profile == SpinningTrainingProfile.heartRate ? 7 : 4;

        if (anchors.length == 1) {
          points.add(
            SpinningCurvePoint(
              position: elapsed,
              targetBpm: anchors.first,
              phase: block.phase,
              tolerance: block.phase == SpinningPhase.peak ? 5 : 7,
            ),
          );
        } else {
          for (var segment = 0; segment < anchors.length - 1; segment++) {
            final startTarget = anchors[segment];
            final endTarget = anchors[segment + 1];

            for (var sample = 0; sample < samplesPerSegment; sample++) {
              if (segment > 0 && sample == 0) continue;

              final local = sample / samplesPerSegment;
              final eased = local * local * (3 - 2 * local);
              var target =
                  startTarget + (endTarget - startTarget) * eased;

              final waveStrength =
                  profile == SpinningTrainingProfile.heartRate ? .045 : .02;
              target += sin((globalSample + variant * 3) * .68) *
                  span *
                  waveStrength;
              target = target.clamp(min, max).toDouble();

              final blockFraction =
                  (segment + local) / (anchors.length - 1);
              points.add(
                SpinningCurvePoint(
                  position: elapsed +
                      Duration(
                        milliseconds: (blockDuration.inMilliseconds *
                                blockFraction)
                            .round(),
                      ),
                  targetBpm: target,
                  phase: block.phase,
                  tolerance: block.phase == SpinningPhase.peak ? 5 : 7,
                ),
              );
              globalSample++;
            }
          }

          points.add(
            SpinningCurvePoint(
              position: elapsed + blockDuration,
              targetBpm: anchors.last,
              phase: block.phase,
              tolerance: block.phase == SpinningPhase.peak ? 5 : 7,
            ),
          );
        }
      }

      previousTarget = anchors.last;
      elapsed += blockDuration;
    }

    if (points.isNotEmpty && points.last.position != duration) {
      final last = points.last;
      points.add(
        SpinningCurvePoint(
          position: duration,
          targetBpm: last.targetBpm,
          phase: last.phase,
          tolerance: last.tolerance,
        ),
      );
    }

    return points;
  }

  List<_SpinningCurveBlock> _curveBlocks(
    SpinningTrainingProfile profile,
    int variant,
  ) {
    if (profile == SpinningTrainingProfile.interval) {
      // Four recovery bouts separate high and moderate efforts. Each block
      // receives at least one song from the normal session planner.
      return switch (variant) {
        0 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .15, [.08, .35, .65]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.35, .65]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.45, .78, .62]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.50, .26]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.62, .92]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.50, .28]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.48, .83, .62]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.48, .25]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.65, .95]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.48, .30]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .15, [.70, .40, .08]),
          ],
        1 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .15, [.06, .32, .62]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.35, .65]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.45, .80, .62]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.50, .25]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.60, .92]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.49, .28]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.62, .96]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.50, .26]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.47, .83, .62]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.52, .28]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .15, [.70, .38, .07]),
          ],
        _ => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .15, [.06, .34, .65]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.35, .65]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.46, .82, .61]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.51, .27]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.64, .93]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.49, .26]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.63, .96]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.48, .25]),
            _SpinningCurveBlock(SpinningPhase.load, .13, [.44, .80, .60]),
            _SpinningCurveBlock(SpinningPhase.recovery, .06, [.52, .27]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .15, [.68, .36, .08]),
          ],
      };
    }

    if (profile == SpinningTrainingProfile.heartRate) {
      return switch (variant) {
        0 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .17, [.04, .18, .36, .54, .68]),
            _SpinningCurveBlock(SpinningPhase.build, .10, [.30, .50, .70]),
            _SpinningCurveBlock(SpinningPhase.load, .12, [.40, .66, .54, .78]),
            _SpinningCurveBlock(SpinningPhase.build, .09, [.50, .36, .28]),
            _SpinningCurveBlock(SpinningPhase.load, .11, [.42, .62, .82]),
            _SpinningCurveBlock(SpinningPhase.peak, .07, [.54, .78, .92]),
            _SpinningCurveBlock(SpinningPhase.build, .10, [.60, .44, .32]),
            _SpinningCurveBlock(SpinningPhase.load, .08, [.48, .70, .60]),
            _SpinningCurveBlock(SpinningPhase.peak, .07, [.58, .86, .96]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .09, [.70, .48, .26, .08]),
          ],
        1 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .14, [.05, .22, .40, .58, .70]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.48, .30]),
            _SpinningCurveBlock(SpinningPhase.load, .11, [.36, .62, .50, .74]),
            _SpinningCurveBlock(SpinningPhase.load, .10, [.44, .68, .84]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.56, .82, .94]),
            _SpinningCurveBlock(SpinningPhase.build, .12, [.58, .42, .30]),
            _SpinningCurveBlock(SpinningPhase.load, .10, [.46, .72, .58, .80]),
            _SpinningCurveBlock(SpinningPhase.build, .07, [.52, .34]),
            _SpinningCurveBlock(SpinningPhase.peak, .08, [.60, .88, .98]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .14, [.72, .56, .38, .20, .06]),
          ],
        _ => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .18, [.04, .16, .32, .48, .62]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.28, .46, .62]),
            _SpinningCurveBlock(SpinningPhase.load, .09, [.40, .64, .52]),
            _SpinningCurveBlock(SpinningPhase.build, .10, [.50, .36, .28]),
            _SpinningCurveBlock(SpinningPhase.peak, .06, [.54, .78, .90]),
            _SpinningCurveBlock(SpinningPhase.load, .11, [.44, .68, .82]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.56, .38]),
            _SpinningCurveBlock(SpinningPhase.load, .08, [.46, .66, .76]),
            _SpinningCurveBlock(SpinningPhase.peak, .07, [.60, .86, .96]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .15, [.74, .58, .40, .22, .06]),
          ],
      };
    }

    if (profile == SpinningTrainingProfile.power) {
      return switch (variant) {
        0 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .14, [.10, .38, .66]),
            _SpinningCurveBlock(SpinningPhase.build, .08, [.28, .62]),
            _SpinningCurveBlock(SpinningPhase.load, .10, [.38, .86]),
            _SpinningCurveBlock(SpinningPhase.build, .07, [.54, .26]),
            _SpinningCurveBlock(SpinningPhase.peak, .08, [.62, .96]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.52, .24]),
            _SpinningCurveBlock(SpinningPhase.peak, .09, [.64, 1.00]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.56, .28]),
            _SpinningCurveBlock(SpinningPhase.load, .10, [.42, .90]),
            _SpinningCurveBlock(SpinningPhase.peak, .09, [.70, .98]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .13, [.72, .38, .08]),
          ],
        1 => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .15, [.08, .34, .62]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.48, .24]),
            _SpinningCurveBlock(SpinningPhase.load, .09, [.38, .80]),
            _SpinningCurveBlock(SpinningPhase.peak, .08, [.62, .94]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.50, .26]),
            _SpinningCurveBlock(SpinningPhase.load, .09, [.40, .86]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.52, .28]),
            _SpinningCurveBlock(SpinningPhase.peak, .10, [.66, 1.00]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.54, .26]),
            _SpinningCurveBlock(SpinningPhase.peak, .10, [.68, .96]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .15, [.74, .40, .08]),
          ],
        _ => const [
            _SpinningCurveBlock(SpinningPhase.warmup, .13, [.10, .40, .68]),
            _SpinningCurveBlock(SpinningPhase.build, .07, [.50, .24]),
            _SpinningCurveBlock(SpinningPhase.load, .10, [.40, .84]),
            _SpinningCurveBlock(SpinningPhase.peak, .07, [.60, .92]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.48, .22]),
            _SpinningCurveBlock(SpinningPhase.peak, .09, [.64, 1.00]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.52, .26]),
            _SpinningCurveBlock(SpinningPhase.load, .09, [.42, .88]),
            _SpinningCurveBlock(SpinningPhase.build, .06, [.50, .24]),
            _SpinningCurveBlock(SpinningPhase.peak, .11, [.66, .98]),
            _SpinningCurveBlock(SpinningPhase.cooldown, .16, [.72, .36, .08]),
          ],
      };
    }

    return switch (variant) {
      0 => const [
          _SpinningCurveBlock(SpinningPhase.warmup, .15, [.08, .30, .56, .72]),
          _SpinningCurveBlock(SpinningPhase.build, .12, [.30, .58, .76]),
          _SpinningCurveBlock(SpinningPhase.load, .13, [.42, .72, .54, .82]),
          _SpinningCurveBlock(SpinningPhase.build, .08, [.54, .30]),
          _SpinningCurveBlock(SpinningPhase.peak, .10, [.58, .88, .70]),
          _SpinningCurveBlock(SpinningPhase.load, .12, [.46, .78, .60]),
          _SpinningCurveBlock(SpinningPhase.peak, .10, [.62, .94, .74]),
          _SpinningCurveBlock(SpinningPhase.cooldown, .20, [.72, .50, .28, .08]),
        ],
      1 => const [
          _SpinningCurveBlock(SpinningPhase.warmup, .16, [.08, .28, .52, .70]),
          _SpinningCurveBlock(SpinningPhase.build, .08, [.50, .28]),
          _SpinningCurveBlock(SpinningPhase.load, .12, [.38, .68, .52]),
          _SpinningCurveBlock(SpinningPhase.load, .12, [.42, .76, .58]),
          _SpinningCurveBlock(SpinningPhase.peak, .10, [.58, .90, .70]),
          _SpinningCurveBlock(SpinningPhase.build, .08, [.54, .30]),
          _SpinningCurveBlock(SpinningPhase.peak, .11, [.62, .96, .76]),
          _SpinningCurveBlock(SpinningPhase.cooldown, .23, [.74, .54, .34, .16, .06]),
        ],
      _ => const [
          _SpinningCurveBlock(SpinningPhase.warmup, .14, [.06, .26, .50, .68]),
          _SpinningCurveBlock(SpinningPhase.build, .10, [.30, .54, .72]),
          _SpinningCurveBlock(SpinningPhase.load, .13, [.40, .72, .56, .82]),
          _SpinningCurveBlock(SpinningPhase.build, .07, [.50, .26]),
          _SpinningCurveBlock(SpinningPhase.peak, .08, [.56, .84]),
          _SpinningCurveBlock(SpinningPhase.build, .07, [.52, .28]),
          _SpinningCurveBlock(SpinningPhase.peak, .10, [.60, .92, .72]),
          _SpinningCurveBlock(SpinningPhase.load, .11, [.48, .78, .62]),
          _SpinningCurveBlock(SpinningPhase.cooldown, .20, [.72, .48, .26, .06]),
        ],
    };
  }

  Duration _planningDuration(Track track) {
    final duration = track.duration;
    if (duration == null || duration <= Duration.zero) {
      return const Duration(minutes: 4);
    }

    // Bad metadata must not make a 45-minute session stop after one title.
    // For planning purposes, clamp implausibly long single-track durations.
    if (duration > const Duration(minutes: 15)) {
      return const Duration(minutes: 5);
    }
    return duration;
  }

  double _tempoForTarget(double bpm, double targetBpm) {
    final candidates = <double>[
      bpm,
      if (bpm >= 120) bpm / 2,
      if (bpm <= 100) bpm * 2,
    ];

    var best = candidates.first;
    var bestDistance = (best - targetBpm).abs();
    for (final candidate in candidates.skip(1)) {
      final distance = (candidate - targetBpm).abs();
      if (distance < bestDistance) {
        best = candidate;
        bestDistance = distance;
      }
    }
    return best;
  }

  double _score(
    Track track,
    SpinningCurvePoint point,
    Track? previous,
    Duration remaining,
  ) {
    final bpm = _tempoForTarget(track.bpm!, point.targetBpm);
    final targetDistance = (bpm - point.targetBpm).abs();
    final targetScore = 1 - (targetDistance / 35).clamp(0, 1);
    final previousBpm = previous == null
        ? null
        : _tempoForTarget(previous.bpm!, point.targetBpm);
    final transitionDistance =
        previousBpm == null ? 0 : (bpm - previousBpm).abs();
    final transitionScore = previous == null
        ? 1
        : 1 - (transitionDistance / (point.targetBpm * .08)).clamp(0, 1);
    final confidenceScore = track.bpmConfidence ?? .55;
    final length = _planningDuration(track).inSeconds;
    final desired = remaining.inSeconds.clamp(120, 360);
    final lengthScore = 1 - ((length - desired).abs() / 360).clamp(0, 1);
    return targetScore * .40 +
        transitionScore * .25 +
        confidenceScore * .15 +
        lengthScore * .10 +
        (1 - (transitionDistance / 35).clamp(0, 1)) * .10;
  }

  SpinningCurvePoint _curveAt(List<SpinningCurvePoint> curve, Duration position) {
    if (position <= curve.first.position) return curve.first;
    for (var i = 1; i < curve.length; i++) {
      if (position <= curve[i].position) {
        final a = curve[i - 1];
        final b = curve[i];
        final span = b.position - a.position;
        final fraction = span.inMilliseconds == 0
            ? 0.0
            : (position - a.position).inMilliseconds / span.inMilliseconds;
        return SpinningCurvePoint(
          position: position,
          targetBpm: a.targetBpm + (b.targetBpm - a.targetBpm) * fraction,
          phase: b.phase,
          tolerance: b.tolerance,
        );
      }
    }
    return curve.last;
  }
}
