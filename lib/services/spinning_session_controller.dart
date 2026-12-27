import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'audio_player_service.dart';
import 'heart_rate_sensor_service.dart';
import 'spinning_playlist_service.dart';
import 'spinning_playback_timing.dart';
import 'spinning_session_history_service.dart';
import 'timed_interval_schedule.dart';
import 'training_privacy_service.dart';

typedef SpinningPhaseWindow = ({
  SpinningPhase phase,
  String label,
  Duration start,
  Duration end,
  SpinningPhase? nextPhase,
});

class SpinningSessionController {
  final AudioPlayerService player;
  final SpinningPlan plan;
  final CustomBpmProfile? customProfile;
  final bool sprintMode;
  final SpinningTrainingProfile trainingProfile;
  final TimedIntervalPreset intervalPreset;
  final TimedIntervalConfig? intervalConfig;
  late final TimedIntervalSchedule timedSchedule;
  late final int? _initialEstimatedPlaybackSeconds;
  int? _maxHeartRate;
  int? get maxHeartRate => TrainingPrivacyService.allowed ? _maxHeartRate : null;
  final List<Track> library;
  final Map<String, SpinningPhase> phaseByTrackId = <String, SpinningPhase>{};
  final HeartRateSensorService heartRateSensor;
  final Map<String, int> maxHeartRatePercentByTrackId;
  // Session-only: never persisted to the track or library.
  int? _manualHeartRateTargetPercent;

  int? get manualHeartRateTargetPercent => _manualHeartRateTargetPercent;

  void setManualHeartRateTargetPercent(int? percent) {
    if (percent != null && (percent < 40 || percent > 100)) {
      throw RangeError.range(percent, 40, 100, 'percent');
    }
    _manualHeartRateTargetPercent = percent;
  }

  /// Only actually ready audio playback counts as active exercise time.
  static bool shouldAdvanceTrainingClock(
    bool playing,
    ProcessingState state,
  ) => playing && state == ProcessingState.ready;

  /// Reject readings that predate the current playback interval, are stale,
  /// future-dated, or outside the valid FIT heart-rate byte range.
  static bool isUsableHeartRate({
    required int? bpm,
    required DateTime? measuredAt,
    required DateTime now,
    required DateTime runningSince,
  }) =>
      bpm != null &&
      bpm > 0 &&
      bpm < 255 &&
      measuredAt != null &&
      !measuredAt.isBefore(runningSince) &&
      !measuredAt.isAfter(now) &&
      now.difference(measuredAt) <= const Duration(seconds: 4);

  Duration _offset = Duration.zero;
  DateTime? _runningSince;
  late final List<SpinningPhaseWindow> _phaseWindows;
  int _activeWindowIndex = 0;
  Duration _phaseStartedAtElapsed = Duration.zero;
  StreamSubscription<Track?>? _trackSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  Timer? _statsTimer;
  final DateTime _createdAt = DateTime.now();
  DateTime? _firstPlaybackAt;
  DateTime? _finishedAt;
  Duration _actualPlayback = Duration.zero;
  final List<int> _timerTransitions = [];
  DateTime get startedAt => _firstPlaybackAt ?? _createdAt;

  void _startRunning({bool recordTransition = true}) {
    final now = DateTime.now();
    _firstPlaybackAt ??= now;
    _runningSince = now;
    if (recordTransition) {
      _timerTransitions.add(now.difference(startedAt).inSeconds);
    }
  }
  final Set<String> _heardTrackIds = <String>{};
  final Map<String, Track> _heardTracks = <String, Track>{};
  final Map<int, int> _zoneSeconds = <int, int>{};
  int _aboveTargetSeconds = 0;
  int _targetMeasuredSeconds = 0;
  int _heartRateSamples = 0;
  final List<SpinningHeartRateSample> _pulseTimeline = [];
  int _heartRateTotal = 0;
  int? _heartRateMax;
  late final bool _previousShuffle;
  late final LoopMode _previousLoopMode;
  bool _historySaved = false;
  Future<void>? _historySaveInFlight;
  bool completed = false;
  bool ended = false;

  SpinningSessionController({
    required this.player,
    required this.plan,
    required this.customProfile,
    required this.sprintMode,
    this.trainingProfile = SpinningTrainingProfile.cadence,
    this.intervalPreset = TimedIntervalPreset.songs,
    this.intervalConfig,
    required int? maxHeartRate,
    required this.library,
    required this.heartRateSensor,
    Map<String, int> maxHeartRatePercentByTrackId = const {},
  }) : _maxHeartRate = TrainingPrivacyService.allowed ? maxHeartRate : null,
       maxHeartRatePercentByTrackId =
           Map<String, int>.from(maxHeartRatePercentByTrackId) {
    TrainingPrivacyService.consent.addListener(_privacyChanged);
    for (final selection in plan.selections) {
      phaseByTrackId[selection.track.id] = selection.phase;
    }

    _phaseWindows = phaseWindowsFor(plan, customProfile);
    timedSchedule = TimedIntervalSchedule.build(
      plan.duration,
      trainingProfile == SpinningTrainingProfile.interval && customProfile == null
          ? intervalPreset
          : TimedIntervalPreset.songs,
      config: intervalConfig,
    );
    // Freeze the estimate before the workout starts. Changes to live
    // playback settings must not rewrite this historical comparison.
    final timing = SpinningPlaybackTiming(
      crossfadeSeconds: player.crossfadeEnabled ? player.crossfadeSeconds : 0,
      speed: player.audio.speed,
    );
    _initialEstimatedPlaybackSeconds = plan.tracks.isNotEmpty &&
        plan.tracks.every((track) => track.duration != null && track.duration! > Duration.zero)
        ? timing.estimate(plan.tracks).inSeconds : null;
    _previousShuffle = player.shuffle;
    _previousLoopMode = player.loopMode;
    player.shuffle = false;
    player.loopMode = LoopMode.off;
    player.onTrackCompleted = _onTrackCompleted;
    player.onSessionCrossfadeTarget = _nextCrossfadeTarget;
    _trackSub = player.currentTrackStream.listen((_) {
      _syncWindowToCurrentTrack();
    });
    _syncWindowToCurrentTrack();

    if (shouldAdvanceTrainingClock(
      player.audio.playing,
      player.audio.processingState,
    )) {
      _startRunning();
    }

    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (ended || completed) return;
      if (_runningSince == null) return;

      final current = player.currentTrack;
      if (current != null) {
        _heardTrackIds.add(current.id);
        _heardTracks[current.id] = current;
      }

      if (!TrainingPrivacyService.allowed) return;
      final sensorState = heartRateSensor.state;
      final bpm = sensorState.bpm;
      final measuredAt = sensorState.measuredAt;
      final now = DateTime.now();
      final runningSince = _runningSince;
      if (runningSince == null ||
          sensorState.status != HeartRateSensorStatus.connected ||
          bpm == null ||
          !isUsableHeartRate(
            bpm: bpm,
            measuredAt: measuredAt,
            now: now,
            runningSince: runningSince,
          )) {
        return;
      }

      _heartRateSamples++;
      _heartRateTotal += bpm;
      // Preserve actual sensor readings at most every 5 seconds to keep
      // historical FIT/TCX exports useful without unbounded data growth.
      final sampleSeconds = (_actualPlayback + now.difference(runningSince)).inSeconds;
      if (bpm < 255 &&
          (_pulseTimeline.isEmpty ||
              sampleSeconds - _pulseTimeline.last.secondsFromStart >= 5)) {
        _pulseTimeline.add(
          SpinningHeartRateSample(
            secondsFromStart: sampleSeconds,
            bpm: bpm,
            wallSecondsFromStart: now.difference(startedAt).inSeconds,
          ),
        );
      }
      if (_heartRateMax == null || bpm > _heartRateMax!) {
        _heartRateMax = bpm;
      }

      final zone = _zoneForHeartRate(bpm);
      if (zone != null) {
        _zoneSeconds[zone] = (_zoneSeconds[zone] ?? 0) + 1;
      }

      final max = maxHeartRate;
      if (max != null && max > 0) {
        final sessionCeiling = currentEffectiveHeartRateRange.max;
        _targetMeasuredSeconds++;
        if (bpm / max * 100 > sessionCeiling) {
          _aboveTargetSeconds++;
        }
      }
    });

    _playerStateSub = player.playerStateStream.listen((state) {
      if (ended || completed) {
        _commitRunningTime();
        return;
      }

      // Playing is merely an intent during loading/buffering. Only actual
      // ready playback advances the training clock or accumulates HR stats.
      if (shouldAdvanceTrainingClock(state.playing, state.processingState)) {
        // Song-controlled sessions may run past the planned duration.
        // Pausing and resuming must not permanently freeze that elapsed time.
        if (_runningSince == null) {
          _startRunning();
        }
      } else {
        _commitRunningTime();
      }
    });
  }

  void _privacyChanged() {
    if (TrainingPrivacyService.allowed) return;
    _maxHeartRate = null;
    _pulseTimeline.clear();
    _zoneSeconds.clear();
    _heartRateSamples = 0;
    _heartRateTotal = 0;
    _heartRateMax = null;
    _aboveTargetSeconds = 0;
    _targetMeasuredSeconds = 0;
    _manualHeartRateTargetPercent = null;
    maxHeartRatePercentByTrackId.clear();
  }

  // The music clock tracks real playback time, including any song overrun.
  // Phase changes happen only when the next tagged song starts.
  Duration get elapsed {
    final since = _runningSince;
    return since == null
        ? _offset
        : _offset + DateTime.now().difference(since);
  }

  /// Custom segments in the exact order of the non-empty phase windows.
  static List<CustomBpmSegment> activeCustomSegmentsFor(
    SpinningPlan plan,
    CustomBpmProfile? profile,
  ) {
    if (profile == null) return const [];
    final times = SpinningPlaylistService()
        .scaledCustomSegmentDurations(profile, plan.duration);
    return [
      for (var i = 0; i < times.length && i < profile.segments.length; i++)
        if (times[i] > Duration.zero) profile.segments[i],
    ];
  }

  /// Shared HF range resolution for planning, live charts and statistics.
  static ({int min, int max}) heartRateRangeForWindow({
    required SpinningTrainingProfile profile,
    required SpinningPhase phase,
    CustomBpmSegment? segment,
  }) {
    final standard = SpinningPlaylistService.heartRateRange(profile, phase);
    final min = segment?.minHeartRatePercent ?? standard.min;
    final max = segment?.maxHeartRatePercent ?? standard.max;
    return min <= max ? (min: min, max: max) : (min: max, max: min);
  }

  static List<SpinningPhaseWindow> phaseWindowsFor(
    SpinningPlan plan,
    CustomBpmProfile? customProfile,
  ) {
    final segments = <({SpinningPhase phase, Duration start, Duration end, String label})>[];
    final custom = customProfile;
    if (custom != null && custom.segments.isNotEmpty) {
      final times = SpinningPlaylistService()
          .scaledCustomSegmentDurations(custom, plan.duration);
      var cursor = Duration.zero;
      for (var i = 0; i < times.length && i < custom.segments.length; i++) {
        final segment = custom.segments[i];
        final end = cursor + times[i];
        if (end > cursor) {
          segments.add((
            phase: segment.phase,
            label: segment.label,
            start: cursor,
            end: end,
          ));
        }
        cursor = end;
      }
    } else if (plan.curve.isNotEmpty) {
      var start = Duration.zero;
      var phase = plan.curve.first.phase;
      for (final point in plan.curve) {
        if (point.phase == phase) continue;
        if (point.position > start) {
          segments.add((
            phase: phase,
            label: _phaseLabel(phase),
            start: start,
            end: point.position,
          ));
        }
        start = point.position;
        phase = point.phase;
      }
      if (start < plan.duration) {
        segments.add((
          phase: phase,
          label: _phaseLabel(phase),
          start: start,
          end: plan.duration,
        ));
      }
    } else {
      var cursor = Duration.zero;
      for (final phase in const <SpinningPhase>[
        SpinningPhase.warmup,
        SpinningPhase.build,
        SpinningPhase.recovery,
        SpinningPhase.load,
        SpinningPhase.peak,
        SpinningPhase.cooldown,
      ]) {
        final end = cursor + (plan.phaseDurations[phase] ?? Duration.zero);
        if (end > cursor) {
          segments.add((
            phase: phase,
            label: _phaseLabel(phase),
            start: cursor,
            end: end,
          ));
        }
        cursor = end;
      }
    }

    return [
      for (var i = 0; i < segments.length; i++)
        (
          phase: segments[i].phase,
          label: segments[i].label,
          start: segments[i].start,
          end: segments[i].end,
          nextPhase: i + 1 < segments.length
              ? segments[i + 1].phase
              : null,
        ),
    ];
  }

  static String _phaseLabel(SpinningPhase phase) => switch (phase) {
        SpinningPhase.warmup => 'Warm-up',
        SpinningPhase.build => 'Aufbau',
        SpinningPhase.recovery => 'Erholung',
        SpinningPhase.load => 'Belastung',
        SpinningPhase.peak => 'Peak',
        SpinningPhase.cooldown => 'Cool-down',
      };

  void _syncWindowToCurrentTrack() {
    if (_phaseWindows.isEmpty) return;
    var windowIndex = 0;
    SpinningPhase? lastPhase;
    final through = player.currentIndex;
    for (var i = 0; i <= through && i < player.queue.length; i++) {
      final phase = phaseForTrack(player.queue[i]);
      if (phase == null || phase == lastPhase) continue;
      lastPhase = phase;
      var found = -1;
      for (var j = windowIndex; j < _phaseWindows.length; j++) {
        if (_phaseWindows[j].phase == phase) {
          found = j;
          break;
        }
      }
      if (found >= 0) windowIndex = found;
    }
    final previousPhase = _phaseWindows[_activeWindowIndex].phase;
    final current = player.currentTrack;
    final currentPhase =
        current == null ? null : phaseForTrack(current);
    if (windowIndex != _activeWindowIndex ||
        (currentPhase != null && currentPhase != previousPhase)) {
      _phaseStartedAtElapsed = elapsed;
    }
    _activeWindowIndex = windowIndex;
  }

  bool get usesTimedIntervals => timedSchedule.steps.isNotEmpty;

  TimedIntervalStep? get currentTimedStep =>
      usesTimedIntervals ? timedSchedule.stepAt(elapsed) : null;

  TimedIntervalStep? get nextTimedStep =>
      usesTimedIntervals ? timedSchedule.nextAfter(elapsed) : null;

  /// Phase-specific HF target, including custom segment bounds.
  /// When music extends beyond a planned boundary, the active song phase
  /// (not the wall-clock phase) still governs the target.
  ({int min, int max}) get currentHeartRateRange {
    final phase = currentPhaseWindow.phase;
    final standard = SpinningPlaylistService.heartRateRange(
      trainingProfile,
      phase,
    );
    if (usesTimedIntervals || customProfile == null) return standard;
    final segments = activeCustomSegmentsFor(plan, customProfile);
    if (_activeWindowIndex >= segments.length) return standard;
    final segment = segments[_activeWindowIndex];
    if (segment.phase != phase) return standard;
    return heartRateRangeForWindow(
      profile: trainingProfile, phase: phase, segment: segment,
    );
  }

  /// The single effective target shared by the UI and session statistics.
  ({int min, int max}) get currentEffectiveHeartRateRange =>
      SpinningPlaylistService.effectiveHeartRateRange(
        phaseRange: currentHeartRateRange,
        trackMaxPercent: maxPercentForTrack(player.currentTrack),
        manualMaxPercent: _manualHeartRateTargetPercent,
      );

  SpinningPhaseWindow get currentPhaseWindow {
    if (usesTimedIntervals) {
      final step = currentTimedStep!;
      return (
        phase: step.phase,
        label: step.label,
        start: step.start,
        end: step.end,
        nextPhase: nextTimedStep?.phase,
      );
    }
    if (_phaseWindows.isEmpty) {
      return (
        phase: SpinningPhase.warmup,
        label: 'Warm-up',
        start: Duration.zero,
        end: plan.duration,
        nextPhase: null,
      );
    }
    final window = _phaseWindows[_activeWindowIndex];
    final currentIndex = player.currentIndex;
    SpinningPhase? next;
    final currentTrack = player.currentTrack;
    final activePhase =
        currentTrack == null ? null : phaseForTrack(currentTrack);
    for (var i = currentIndex + 1; i < player.queue.length; i++) {
      final phase = phaseForTrack(player.queue[i]);
      if (phase != null && phase != activePhase) {
        next = phase;
        break;
      }
    }
    return (
      phase: activePhase ?? window.phase,
      label: activePhase == null
          ? window.label
          : trainingProfile == SpinningTrainingProfile.interval &&
                  customProfile == null
              ? switch (activePhase) {
                  SpinningPhase.build => 'Aufbau',
                  SpinningPhase.recovery => 'Erholung',
                  SpinningPhase.peak => 'Schnelles Intervall',
                  SpinningPhase.load => 'Bergfahrt',
                  _ => _phaseLabel(activePhase),
                }
              : _phaseLabel(activePhase),
      start: window.start,
      end: window.end,
      nextPhase: next,
    );
  }

  // Preview only: don't call _onTrackCompleted here, because reaching the
  // end of a session can complete a workout and record its statistics.
  // Leave the final song to finish naturally instead of ending early.
  int? _nextCrossfadeTarget(int currentIndex) {
    if (completed || ended) return null;
    final nextIndex = currentIndex + 1;
    return nextIndex < player.queue.length ? nextIndex : null;
  }

  // A natural ending (and a manual Next command) always advances to the
  // immediate successor. No phase searching, skipping, shuffle or repeat.
  int? _onTrackCompleted(int previousIndex) {
    if (completed || ended) return -1;
    if (previousIndex >= player.queue.length - 1) {
      // A clock-driven workout must not end early when its playlist runs
      // short. Replay only the final song until the planned time is met;
      // never restart the full playlist or change interval timing.
      if (usesTimedIntervals && elapsed < plan.duration) {
        return previousIndex;
      }
      unawaited(complete());
      return -1;
    }
    // Keep the real-time training clock running across an overlap.
    return previousIndex + 1;
  }

  bool get isRunning => _runningSince != null;

  Duration get phaseRemaining {
    if (usesTimedIntervals) return timedSchedule.remainingAt(elapsed);
    final window = currentPhaseWindow;
    final duration = window.end - window.start;
    final spent = elapsed - _phaseStartedAtElapsed;
    return duration > spent ? duration - spent : Duration.zero;
  }

  bool get waitingForSongEnd =>
      !usesTimedIntervals &&
      !completed &&
      !ended &&
      isRunning &&
      currentPhaseWindow.nextPhase != null &&
      phaseRemaining == Duration.zero;

  void _commitRunningTime({bool recordTransition = true}) {
    final runningSince = _runningSince;
    if (runningSince == null) return;
    final now = DateTime.now();
    final segment = now.difference(runningSince);
    if (recordTransition) {
      _timerTransitions.add(now.difference(startedAt).inSeconds);
    }
    if (!segment.isNegative) {
      _offset += segment;
      _actualPlayback += segment;
    }
    _runningSince = null;
  }

  SpinningPhase? phaseForTrack(Track track) => phaseByTrackId[track.id];

  int? maxPercentForTrack(Track? track) =>
      track == null ? null : maxHeartRatePercentByTrackId[track.id];

  void setTrackMaxPercent(Track track, int? percent) {
    if (percent == null) {
      maxHeartRatePercentByTrackId.remove(track.id);
    } else {
      maxHeartRatePercentByTrackId[track.id] = percent;
    }
  }

  void setTrackPhase(Track track, SpinningPhase phase) {
    phaseByTrackId[track.id] = phase;
  }

  void removeTrackPhase(Track track) {
    phaseByTrackId.remove(track.id);
  }

  int? _zoneForHeartRate(int bpm) {
    final max = maxHeartRate;
    if (max == null || max <= 0) return null;
    final percent = bpm / max * 100;
    if (percent < 60) return 1;
    if (percent < 70) return 2;
    if (percent < 80) return 3;
    if (percent < 90) return 4;
    return 5;
  }

  Future<void> _saveHistory({required bool wasCompleted}) async {
    if (_historySaved) return;
    final pending = _historySaveInFlight;
    if (pending != null) {
      await pending;
      return;
    }
    final save = _writeHistory(wasCompleted: wasCompleted);
    _historySaveInFlight = save;
    try {
      await save;
      _historySaved = true;
    } finally {
      _historySaveInFlight = null;
    }
  }

  Future<void> _writeHistory({required bool wasCompleted}) async {
    final seconds = _actualPlayback.inSeconds;
    if (seconds < 30) return;

    final average = _heartRateSamples == 0
        ? null
        : (_heartRateTotal / _heartRateSamples).round();

    final tracks = <SpinningHistoryTrack>[
      for (final id in _heardTrackIds)
        if (_heardTracks[id] case final track?)
          SpinningHistoryTrack(
            title: track.title,
            artist: track.artist,
          ),
    ];

    await SpinningSessionHistoryService().add(
      SpinningSessionHistoryEntry(
        id: startedAt.microsecondsSinceEpoch.toString(),
        startedAt: startedAt,
        durationSeconds: seconds,
        plannedDurationSeconds: plan.duration.inSeconds,
        estimatedPlaybackSeconds: _initialEstimatedPlaybackSeconds,
        timedSession: usesTimedIntervals,
        timerTransitions: List.unmodifiable(_timerTransitions),
        elapsedSeconds: (_finishedAt ?? DateTime.now()).difference(startedAt).inSeconds,
        averageHeartRate: average,
        maxHeartRate: _heartRateMax,
        configuredMaxHeartRate: maxHeartRate,
        aboveTargetSeconds: _aboveTargetSeconds,
        targetMeasuredSeconds: _targetMeasuredSeconds,
        zoneSeconds: {
          for (var zone = 1; zone <= 5; zone++)
            zone: _zoneSeconds[zone] ?? 0,
        },
        tracks: tracks,
        heartRateSamples: List.unmodifiable(_pulseTimeline),
        completed: wasCompleted,
      ),
    );
  }

  void jumpTo(Duration position) {
    final wasRunning = isRunning;
    // Preserve all music playback time already accumulated. Clearing the
    // running timestamp first silently discarded the current running segment.
    _commitRunningTime(recordTransition: !wasRunning);
    // A manual phase skip can only move time forward.
    if (position > _offset) _offset = position;
    _syncWindowToCurrentTrack();
    if (wasRunning && !ended && !completed) {
      _startRunning(recordTransition: false);
    }
  }

  void _releasePlayerControl() {
    if (player.onTrackCompleted == _onTrackCompleted) {
      player.onTrackCompleted = null;
      player.onSessionCrossfadeTarget = null;
      player.shuffle = _previousShuffle;
      player.loopMode = _previousLoopMode;
    }
  }

  Future<void> complete() async {
    if (completed || ended) {
      await _saveHistory(wasCompleted: completed);
      return;
    }
    _commitRunningTime();
    completed = true;
    _finishedAt = DateTime.now();
    _releasePlayerControl();
    await player.pause();
    await _saveHistory(wasCompleted: true);
  }

  Future<void> end() async {
    if (ended) {
      await _saveHistory(wasCompleted: completed);
      return;
    }
    ended = true;
    _releasePlayerControl();
    _commitRunningTime();
    _finishedAt ??= DateTime.now();
    await player.pause();
    await _saveHistory(wasCompleted: completed);
  }

  Future<void> dispose() async {
    TrainingPrivacyService.consent.removeListener(_privacyChanged);
    _releasePlayerControl();
    _commitRunningTime();
    _statsTimer?.cancel();
    await _playerStateSub?.cancel();
    await _trackSub?.cancel();
  }
}
