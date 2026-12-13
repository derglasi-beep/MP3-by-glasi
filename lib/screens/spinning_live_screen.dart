import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:universal_ble/universal_ble.dart';

import '../models/track.dart';
import '../services/audio_player_service.dart';
import '../services/heart_rate_sensor_service.dart';
import '../services/spinning_playlist_service.dart';
import '../services/spinning_session_controller.dart';
import '../widgets/spinning_crossfade_control.dart';

class SpinningLiveScreen extends StatefulWidget {
  final SpinningSessionController session;
  final VoidCallback onSessionEnded;

  const SpinningLiveScreen({
    super.key,
    required this.session,
    required this.onSessionEnded,
  });

  AudioPlayerService get player => session.player;
  SpinningPlan get plan => session.plan;
  CustomBpmProfile? get customProfile => session.customProfile;
  bool get sprintMode => session.sprintMode;

  @override
  State<SpinningLiveScreen> createState() => _SpinningLiveScreenState();
}

class _SpinningLiveScreenState extends State<SpinningLiveScreen> {
  final SpinningPlaylistService planner = SpinningPlaylistService();
  Timer? _ticker;
  int? _liveManualHeartRatePercent;
  bool _phaseSwitching = false;
  DateTime? _aboveTargetSince;
  String? _pulseTargetKey;
  StreamSubscription<dynamic>? _trackSub;

  @override
  void initState() {
    super.initState();
    _liveManualHeartRatePercent = widget.session.manualHeartRateTargetPercent;

    _trackSub = widget.player.currentTrackStream.listen((_) {
      _aboveTargetSince = null;
      _pulseTargetKey = null;
      if (mounted) setState(() {});
    });

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      _updatePulseWarning();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _trackSub?.cancel();
    super.dispose();
  }

  Duration get _sessionElapsed => widget.session.elapsed;

  SpinningPhaseWindow _phaseWindowAt(Duration elapsed) =>
      widget.session.currentPhaseWindow;

  Future<void> _startNextPhase() async {
    if (widget.session.usesTimedIntervals ||
        _phaseSwitching || widget.session.completed || widget.session.ended) {
      return;
    }
    final current = _phaseWindowAt(_sessionElapsed);
    final targetPhase = current.nextPhase;
    if (targetPhase == null) return;

    // Manual skipping moves forward through the current session queue.
    // Never fall back to an earlier track, which could restart old phases.
    final currentIndex = widget.player.currentIndex;
    var targetQueueIndex = -1;
    for (var i = currentIndex + 1; i < widget.player.queue.length; i++) {
      if (widget.session.phaseForTrack(widget.player.queue[i]) == targetPhase) {
        targetQueueIndex = i;
        break;
      }
    }
    if (targetQueueIndex < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kein weiterer Titel für diese Phase vorhanden.'),
        ),
      );
      return;
    }

    _phaseSwitching = true;
    try {
      // The track tag selects the new phase; real elapsed workout time
      // must not jump forward just because the user skipped a phase.
      await widget.player.playAt(targetQueueIndex);
      if (!mounted) return;
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Phasenwechsel fehlgeschlagen: $error')),
      );
    } finally {
      _phaseSwitching = false;
    }
  }

  Future<void> _endSession() async {
    unawaited(widget.session.end());
    widget.onSessionEnded();
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _addTrackToSession() async {
    // Keep dialog text as local state. Disposing an external controller
    // immediately after Navigator.pop can race the dialog's exit animation.
    var searchText = '';
    var selectedPhase = _phaseWindowAt(_sessionElapsed).phase;

    final result = await showDialog<({Track track, SpinningPhase phase})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final query = searchText.trim().toLowerCase();
          final queuedIds = widget.player.queue.map((track) => track.id).toSet();
          final matches = widget.session.library.where((track) {
            if (queuedIds.contains(track.id)) return false;
            if (query.isEmpty) return true;
            return track.title.toLowerCase().contains(query) ||
                track.artist.toLowerCase().contains(query) ||
                track.album.toLowerCase().contains(query);
          }).take(250).toList(growable: false);

          return AlertDialog(
            title: const Text('Titel zur Session hinzufügen'),
            content: SizedBox(
              width: 660,
              // Account for the keyboard and the AlertDialog title/actions.
              // A fixed 560px dialog overflows on portrait devices.
              height: (MediaQuery.sizeOf(dialogContext).height -
                      MediaQuery.viewInsetsOf(dialogContext).bottom -
                      MediaQuery.paddingOf(dialogContext).vertical -
                      200)
                  .clamp(100.0, 520.0)
                  .toDouble(),
              child: Column(
                children: [
                  DropdownButtonFormField<SpinningPhase>(
                    initialValue: selectedPhase,
                    decoration: const InputDecoration(
                      labelText: 'Für Phase einfügen',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final phase in SpinningPhase.values)
                        DropdownMenuItem(
                          value: phase,
                          child: Text(_phaseLabel(phase)),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedPhase = value);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    // Show the available songs first; open the keyboard only
                    // when the user explicitly taps the search field.
                    autofocus: false,
                    onChanged: (value) =>
                        setDialogState(() => searchText = value),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Titel, Interpret oder Album',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: matches.isEmpty
                        ? const Center(
                            child: Text('Keine passenden Titel gefunden.'),
                          )
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, index) {
                              final track = matches[index];
                              return ListTile(
                                leading: const Icon(Icons.add_circle_outline),
                                title: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: track.bpm == null
                                    ? null
                                    : Text(
                                        '${track.bpm!.round()} BPM',
                                      ),
                                onTap: () => Navigator.pop(
                                  dialogContext,
                                  (track: track, phase: selectedPhase),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Abbrechen'),
              ),
            ],
          );
        },
      ),
    );

    if (result == null || !mounted) return;

    final track = result.track;
    final phase = result.phase;
    widget.session.setTrackPhase(track, phase);

    await widget.player.addTracksToQueue([track]);

    var insertAfter = widget.player.currentIndex;
    for (var i = 0; i < widget.player.queue.length - 1; i++) {
      final queued = widget.player.queue[i];
      if (widget.session.phaseForTrack(queued) == phase) {
        insertAfter = i;
      }
    }

    final addedIndex =
        widget.player.queue.indexWhere((item) => item.id == track.id);
    final targetIndex = (insertAfter + 1)
        .clamp(
          widget.player.currentIndex + 1,
          widget.player.queue.length - 1,
        )
        .toInt();

    if (addedIndex >= 0 && addedIndex != targetIndex) {
      await widget.player.move(addedIndex, targetIndex);
    }

    if (mounted) setState(() {});
  }

  Future<void> _editTrackPulseLimit(Track track) async {
    final controller = TextEditingController(
      text: widget.session.maxPercentForTrack(track)?.toString() ?? '',
    );
    String? errorText;
    final result = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('Maximalpuls für Titel'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Maximal % HFmax (optional)',
                    hintText: 'z. B. 75',
                    helperText: 'Nur diese Session; die Phase bleibt Obergrenze.',
                    errorText: errorText,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () {
                final raw = controller.text.trim();
                final parsed = raw.isEmpty ? null : int.tryParse(raw);
                if (raw.isNotEmpty &&
                    (parsed == null || parsed < 40 || parsed > 100)) {
                  refresh(() => errorText = 'Bitte 40–100 % eingeben.');
                  return;
                }
                Navigator.pop(dialogContext, parsed ?? 0);
              },
              child: const Text('Übernehmen'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    widget.session.setTrackMaxPercent(track, result == 0 ? null : result);
    setState(() {});
  }

  Future<void> _removeTrackFromSession(int index) async {
    if (index < 0 || index >= widget.player.queue.length) return;
    final track = widget.player.queue[index];
    widget.session.removeTrackPhase(track);
    await widget.player.removeAt(index);
    if (mounted) setState(() {});
  }

  Future<void> _moveTrack(int index, int delta) async {
    final target = index + delta;
    if (index < 0 ||
        index >= widget.player.queue.length ||
        target < 0 ||
        target >= widget.player.queue.length) {
      return;
    }

    // AudioPlayerService.move uses ReorderableList-style destination indices:
    // moving down needs one extra slot because the source is removed first.
    final destination = delta > 0 ? target + 1 : target;
    await widget.player.move(index, destination);
    if (mounted) setState(() {});
  }

  Future<void> _openHeartRateSensorDialog() async {
    final sensor = widget.session.heartRateSensor;
    await sensor.startScan();
    if (!mounted) return;

    final selected = await showDialog<BleDevice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Herzfrequenz-Sensor'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: StreamBuilder<List<BleDevice>>(
            stream: sensor.devicesStream,
            initialData: sensor.devices,
            builder: (context, snapshot) {
              final devices = snapshot.data ?? const <BleDevice>[];
              if (devices.isEmpty) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 14),
                      Text(
                        'Suche nach BLE-Herzfrequenz-Sensoren …',
                        textAlign: TextAlign.center,
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Brustgurt ggf. anlegen oder Sensor aktivieren.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                );
              }

              return ListView.builder(
                itemCount: devices.length,
                itemBuilder: (_, index) {
                  final device = devices[index];
                  final name = device.name?.trim();
                  return ListTile(
                    leading: const Icon(Icons.bluetooth),
                    title: Text(
                      name == null || name.isEmpty ? 'HF-Sensor' : name,
                    ),
                    subtitle: Text(device.deviceId),
                    trailing: device.rssi == null
                        ? null
                        : Text('${device.rssi} dBm'),
                    onTap: () => Navigator.pop(dialogContext, device),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Abbrechen'),
          ),
        ],
      ),
    );

    await sensor.stopScan();
    if (selected == null) return;

    await sensor.connect(selected);
    if (mounted) setState(() {});
  }

  ({int min, int max}) _heartRateRange(
    SpinningPhase phase,
    CustomBpmSegment? custom,
  ) {
    if (custom != null &&
        custom.minHeartRatePercent != null &&
        custom.maxHeartRatePercent != null) {
      return (
        min: custom.minHeartRatePercent!,
        max: custom.maxHeartRatePercent!,
      );
    }

    return SpinningPlaylistService.heartRateRange(
      widget.session.trainingProfile,
      phase,
    );
  }

  Future<void> _editSessionHeartRateTarget() async {
    var selectedPercent =
        widget.session.manualHeartRateTargetPercent ?? 75;
    final newPercent = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('HF-Ziel für diese Session'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$selectedPercent % HFmax'),
              Slider(
                value: selectedPercent.toDouble(),
                min: 40,
                max: 100,
                divisions: 60,
                label: '$selectedPercent %',
                onChanged: (value) =>
                    update(() => selectedPercent = value.round()),
              ),
              const Text(
                'Die Obergrenze der Trainingsphase bleibt bestehen.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 0),
              child: const Text('Automatisch'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, selectedPercent),
              child: const Text('Übernehmen'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || newPercent == null) return;
    final manual = newPercent == 0 ? null : newPercent;
    widget.session.setManualHeartRateTargetPercent(manual);
    setState(() => _liveManualHeartRatePercent = manual);
    _updatePulseWarning();
  }

  void _updatePulseWarning() {
    final state = widget.session.heartRateSensor.state;
    final now = DateTime.now();
    final measuredAt = state.measuredAt;
    final fresh = state.status == HeartRateSensorStatus.connected &&
        measuredAt != null &&
        !measuredAt.isAfter(now) &&
        now.difference(measuredAt) <= const Duration(seconds: 4);
    final maxHeartRate = widget.session.maxHeartRate;
    final bpm = state.bpm;
    if (!fresh ||
        bpm == null ||
        bpm <= 0 ||
        maxHeartRate == null ||
        maxHeartRate <= 0 ||
        widget.session.completed ||
        widget.session.ended ||
        !widget.session.isRunning) {
      _aboveTargetSince = null;
      _pulseTargetKey = null;
      return;
    }

    final elapsed = _sessionElapsed;
    final phase = _phaseWindowAt(elapsed);
    final custom = _customSegmentAt(phase.start);
    final range = _heartRateRange(phase.phase, custom?.segment);
    final track = widget.player.currentTrack;
    final override = widget.session.maxPercentForTrack(track);
    // A song-specific override may lower, but never raise, the active
    // phase's heart-rate limit (especially in Aufbau and Erholung).
    final trackCeiling = override == null || override > range.max
        ? range.max
        : override;
    final manual = widget.session.manualHeartRateTargetPercent;
    final ceiling = manual == null || manual > trackCeiling
        ? trackCeiling
        : manual;
    final key = '${track?.id ?? ''}|${phase.start.inMilliseconds}|${ceiling}';
    if (_pulseTargetKey != key) {
      _pulseTargetKey = key;
      _aboveTargetSince = null;
    }

    if (bpm / maxHeartRate * 100 > ceiling) {
      _aboveTargetSince ??= now;
    } else {
      _aboveTargetSince = null;
    }
  }

  bool get _pulseWarningActive =>
      _aboveTargetSince != null &&
      DateTime.now().difference(_aboveTargetSince!) >=
          const Duration(seconds: 5);

  int? _heartRateZoneForBpm(int bpm) {
    final maxHeartRate = widget.session.maxHeartRate;
    if (maxHeartRate == null || maxHeartRate <= 0) return null;
    final percent = bpm / maxHeartRate * 100;
    if (percent < 60) return 1;
    if (percent < 70) return 2;
    if (percent < 80) return 3;
    if (percent < 90) return 4;
    return 5;
  }

  ({
    String label,
    String detail,
    IconData icon,
    Color color,
  }) _heartRateFeedback(
    BuildContext context,
    int bpm,
    ({int min, int max}) targetPercent, {
    required bool persistentOverTarget,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final maxHeartRate = widget.session.maxHeartRate;
    if (maxHeartRate == null || maxHeartRate <= 0) {
      return (
        label: 'Live-Puls',
        detail:
            'Ziel ${targetPercent.min}–${targetPercent.max} % HFmax · HFmax nicht gesetzt',
        icon: Icons.favorite,
        color: scheme.primary,
      );
    }

    final minBpm = (maxHeartRate * targetPercent.min / 100).round();
    final maxBpm = (maxHeartRate * targetPercent.max / 100).round();
    if (bpm < minBpm) {
      return (
        label: 'Unter Ziel',
        detail: 'Ziel $minBpm–$maxBpm bpm',
        icon: Icons.south,
        color: scheme.tertiary,
      );
    }
    if (bpm > maxBpm) {
      return persistentOverTarget
          ? (
              label: 'Puls zu hoch – Tempo reduzieren',
              detail: 'Obergrenze $maxBpm bpm · seit mindestens 5 Sekunden überschritten',
              icon: Icons.warning_amber_rounded,
              color: scheme.error,
            )
          : (
              label: 'Kurz über Ziel',
              detail: 'Obergrenze $maxBpm bpm · Warnung nach 5 Sekunden',
              icon: Icons.trending_up,
              color: Colors.orange,
            );
    }
    return (
      label: 'Im Zielbereich',
      detail: '$minBpm–$maxBpm bpm',
      icon: Icons.check_circle,
      color: scheme.primary,
    );
  }

  ({CustomBpmSegment segment, Duration remaining})? _customSegmentAt(
    Duration elapsed,
  ) {
    final profile = widget.customProfile;
    if (profile == null) return null;

    final durations =
        planner.scaledCustomSegmentDurations(profile, widget.plan.duration);
    if (durations.length != profile.segments.length) return null;

    var cursor = Duration.zero;
    for (var i = 0; i < profile.segments.length; i++) {
      final end = cursor + durations[i];
      if (elapsed < end || i == profile.segments.length - 1) {
        final remaining = end - elapsed;
        return (
          segment: profile.segments[i],
          remaining: remaining > Duration.zero ? remaining : Duration.zero,
        );
      }
      cursor = end;
    }
    return null;
  }

  String _phaseLabel(SpinningPhase phase) {
    if (widget.session.trainingProfile == SpinningTrainingProfile.interval &&
        widget.customProfile == null) {
      return switch (phase) {
        SpinningPhase.warmup => 'Warm-up',
        SpinningPhase.build => 'Aufbau',
        SpinningPhase.recovery => 'Erholung',
        SpinningPhase.load => 'Bergfahrt',
        SpinningPhase.peak => 'Schnelles Intervall',
        SpinningPhase.cooldown => 'Cool-down',
      };
    }
    return switch (phase) {
      SpinningPhase.warmup => 'Warm-up',
      SpinningPhase.build => 'Aufbau',
      SpinningPhase.recovery => 'Erholung',
      SpinningPhase.load => 'Belastung',
      SpinningPhase.peak => 'Peak',
      SpinningPhase.cooldown => 'Cool-down',
    };
  }

  String _standardHeartRate(SpinningPhase phase) {
    final range = _heartRateRange(phase, null);
    if (phase == SpinningPhase.cooldown) {
      return '${range.max}→${range.min} % HFmax';
    }
    return '${range.min}–${range.max} % HFmax';
  }


  String _customHeartRate(CustomBpmSegment segment) {
    final min = segment.minHeartRatePercent;
    final max = segment.maxHeartRatePercent;
    if (min == null || max == null) return 'keine HF-Vorgabe';

    if (segment.phase == SpinningPhase.cooldown) {
      return '$max→$min % HFmax';
    }
    return '$min–$max % HFmax';
  }

  String _clock(Duration value) {
    final totalSeconds = value.inSeconds < 0 ? 0 : value.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Spinning Live'),
      ),
      body: SafeArea(
        child: Builder(
          builder: (context) {
            final elapsed = _sessionElapsed;
            final phaseWindow = _phaseWindowAt(elapsed);
            final currentPhase = phaseWindow.phase;
            final custom = widget.session.usesTimedIntervals
                ? null
                : _customSegmentAt(phaseWindow.start);
            final timedStep = widget.session.currentTimedStep;
            final phaseRemaining = widget.session.phaseRemaining;
            final nextPhase = phaseWindow.nextPhase;
            final progress = widget.plan.duration.inMilliseconds <= 0
                ? 0.0
                : (elapsed.inMilliseconds /
                        widget.plan.duration.inMilliseconds)
                    .clamp(0.0, 1.0);
            final currentTrack = widget.player.currentTrack;
            final audio = widget.player.audio;
            final songDuration = audio.duration ?? currentTrack?.duration;
            final songPosition = audio.position;
            final songRemaining = currentTrack == null ||
                    songDuration == null ||
                    songDuration <= Duration.zero ||
                    audio.processingState == ProcessingState.loading ||
                    audio.processingState == ProcessingState.idle
                ? null
                : songDuration > songPosition
                    ? songDuration - songPosition
                    : Duration.zero;
            final songProgress = songRemaining == null
                ? null
                : (songPosition.inMilliseconds /
                        songDuration!.inMilliseconds)
                    .clamp(0.0, 1.0);
            final songMax = widget.session.maxPercentForTrack(currentTrack);
            final hfText = _liveManualHeartRatePercent != null
                ? 'Manuell: $_liveManualHeartRatePercent % HFmax'
                : songMax == null
                    ? (custom == null
                        ? _standardHeartRate(currentPhase)
                        : _customHeartRate(custom.segment))
                    : 'Max $songMax % HFmax (Titel)';
            final phaseTitle = phaseWindow.label;
            // The song's beat can be pedalled at half time when its
            // analyzed music BPM is high. This is a rhythm suggestion,
            // not a measured pedalling cadence.
            final trackMusicBpm = currentTrack?.bpm;
            final songRhythmRpm = trackMusicBpm == null
                ? null
                : (widget.sprintMode || trackMusicBpm < 120
                    ? trackMusicBpm
                    : trackMusicBpm / 2).round();

            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SpinningCrossfadeControl(player: widget.player),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Text(
                          widget.session.completed ? 'Session beendet' : phaseTitle,
                          style: Theme.of(context).textTheme.headlineMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.session.completed
                              ? 'Training abgeschlossen'
                              : widget.session.waitingForSongEnd
                                  ? 'Song läuft aus – danach nächste Phase'
                                  : 'noch ${_clock(phaseRemaining)}',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        if (timedStep != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            timedStep.instruction,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            widget.session.isRunning
                                ? 'Zeitgesteuert · Musik läuft unabhängig weiter'
                                : 'Pausiert · Timer steht',
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 18),
                        LinearProgressIndicator(value: progress),
                        const SizedBox(height: 8),
                        Text(
                          '${_clock(elapsed)} / ${_clock(widget.plan.duration)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.music_note_outlined, size: 18),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Aktueller Song: noch ${songRemaining == null ? '—' : _clock(songRemaining)}',
                                style: Theme.of(context).textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                        if (songProgress != null) ...[
                          const SizedBox(height: 8),
                          Semantics(
                            label: 'Fortschritt des aktuellen Songs',
                            value: '${(songProgress * 100).round()} Prozent',
                            child: LinearProgressIndicator(
                              value: songProgress,
                              minHeight: 3,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_clock(songPosition)} / ${_clock(songDuration!)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final compact = constraints.maxWidth < 400;
                        final values = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.speed, size: 18),
                                const SizedBox(width: 6),
                                Text(
                                  'Trittfrequenz',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                            Text(
                              songRhythmRpm == null
                                  ? '—'
                                  : '$songRhythmRpm U/min',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.favorite_outline, size: 18),
                                const SizedBox(width: 6),
                                Text(
                                  'HF-Ziel',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                            Text(
                              hfText,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            TextButton.icon(
                              onPressed: _editSessionHeartRateTarget,
                              icon: const Icon(Icons.tune, size: 16),
                              label: const Text('Anpassen'),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        );
                        final chart = _SessionHeartRateMiniChart(
                          session: widget.session,
                          elapsed: elapsed,
                        );
                        if (compact) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              values,
                              const SizedBox(height: 6),
                              chart,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: constraints.maxWidth * .38,
                              child: values,
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: chart),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                StreamBuilder<HeartRateSensorState>(
                  stream: widget.session.heartRateSensor.stateStream,
                  initialData: widget.session.heartRateSensor.state,
                  builder: (context, sensorSnapshot) {
                    final sensorState = sensorSnapshot.data ??
                        const HeartRateSensorState.disconnected();
                    final measuredAt = sensorState.measuredAt;
                    final now = DateTime.now();
                    final freshPulse = measuredAt != null &&
                        !measuredAt.isAfter(now) &&
                        now.difference(measuredAt) <=
                            const Duration(seconds: 4);
                    final liveBpm = freshPulse ? sensorState.bpm : null;
                    final phaseTarget =
                        _heartRateRange(currentPhase, custom?.segment);
                    final trackLimit =
                        widget.session.maxPercentForTrack(currentTrack);
                    final trackCeiling = trackLimit == null ||
                            trackLimit > phaseTarget.max
                        ? phaseTarget.max
                        : trackLimit;
                    final manual = widget.session.manualHeartRateTargetPercent;
                    final effectiveLimit = manual == null ||
                            manual > trackCeiling
                        ? trackCeiling
                        : manual;
                    final targetPercent = (
                      min: phaseTarget.min > effectiveLimit
                          ? effectiveLimit
                          : phaseTarget.min,
                      max: effectiveLimit,
                    );
                    final connected =
                        sensorState.status == HeartRateSensorStatus.connected;
                    final connecting =
                        sensorState.status == HeartRateSensorStatus.connecting;
                    final scanning =
                        sensorState.status == HeartRateSensorStatus.scanning;

                    final zone =
                        liveBpm == null ? null : _heartRateZoneForBpm(liveBpm);
                    final feedback = liveBpm == null
                        ? null
                        : _heartRateFeedback(
                            context,
                            liveBpm,
                            targetPercent,
                            persistentOverTarget: _pulseWarningActive,
                          );

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: connected && liveBpm != null
                            ? Column(
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.favorite,
                                        size: 34,
                                        color: feedback!.color,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              sensorState.deviceName ??
                                                  'HF-Sensor',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall,
                                            ),
                                            Builder(
                                              builder: (context) {
                                                final maxHeartRate =
                                                    widget.session.maxHeartRate;
                                                final percent =
                                                    maxHeartRate == null ||
                                                            maxHeartRate <= 0
                                                        ? null
                                                        : (liveBpm /
                                                                maxHeartRate *
                                                                100)
                                                            .round();
                                                return Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.end,
                                                  children: [
                                                    Text(
                                                      percent == null
                                                          ? '$liveBpm'
                                                          : '$percent %',
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .displaySmall
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                    ),
                                                    Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                        left: 6,
                                                        bottom: 6,
                                                      ),
                                                      child: Text(
                                                        percent == null
                                                            ? 'bpm'
                                                            : '· $liveBpm bpm',
                                                      ),
                                                    ),
                                                  ],
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (zone != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: feedback.color.withValues(
                                              alpha: .12,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            'Zone $zone',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: feedback.color,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: feedback.color.withValues(
                                        alpha: .10,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          feedback.icon,
                                          color: feedback.color,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                feedback.label,
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: feedback.color,
                                                ),
                                              ),
                                              Text(
                                                feedback.detail,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () async {
                                            await widget
                                                .session.heartRateSensor
                                                .disconnect();
                                            if (mounted) setState(() {});
                                          },
                                          child: const Text('Trennen'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  connected
                                      ? Icons.favorite
                                      : Icons.favorite_outline,
                                ),
                                title: Text(
                                  connected
                                      ? 'HF-Sensor verbunden'
                                      : connecting
                                          ? 'HF-Sensor wird verbunden …'
                                          : scanning
                                              ? 'Suche nach HF-Sensor …'
                                              : 'Kein HF-Sensor verbunden',
                                ),
                                subtitle: Text(
                                  sensorState.error ??
                                      sensorState.deviceName ??
                                      'Bluetooth-LE Brustgurt oder HF-Sensor',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: connected
                                    ? TextButton(
                                        onPressed: () async {
                                          await widget
                                              .session.heartRateSensor
                                              .disconnect();
                                          if (mounted) setState(() {});
                                        },
                                        child: const Text('Trennen'),
                                      )
                                    : FilledButton.tonalIcon(
                                        onPressed: connecting || scanning
                                            ? null
                                            : _openHeartRateSensorDialog,
                                        icon: const Icon(
                                          Icons.bluetooth_searching,
                                        ),
                                        label: const Text('Verbinden'),
                                      ),
                              ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Builder(
                  builder: (context) {
                    final queue = widget.player.queue;
                    final currentIndex = widget.player.currentIndex;
                    final nextTrack = currentIndex >= 0 &&
                            currentIndex + 1 < queue.length
                        ? queue[currentIndex + 1]
                        : null;
                    Widget trackPreview(String label, Track? track) => Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                              const SizedBox(height: 5),
                              Text(
                                track?.title ?? 'Kein weiterer Titel',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              Text(
                                track?.artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                track?.bpm == null
                                    ? 'BPM —'
                                    : '${track!.bpm!.round()} BPM',
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ],
                          ),
                        );
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            trackPreview('Aktueller Titel', currentTrack),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward, size: 17),
                            const SizedBox(width: 8),
                            trackPreview('Nächster Titel', nextTrack),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                StreamBuilder<List<Track>>(
                  stream: widget.player.queueStream,
                  initialData: List<Track>.from(widget.player.queue),
                  builder: (context, queueSnapshot) {
                    final queue = queueSnapshot.data ??
                        List<Track>.from(widget.player.queue);
                    final currentIndex = widget.player.currentIndex;

                    return Card(
                      child: ExpansionTile(
                        leading: const Icon(Icons.queue_music),
                        title: Text('Session-Musik (${queue.length})'),
                        subtitle: Text(
                           widget.session.usesTimedIntervals
                               ? 'Musik läuft unabhängig vom Intervall-Timer'
                               : 'Titel während der laufenden Session anpassen',
                         ),
                        childrenPadding:
                            const EdgeInsets.fromLTRB(8, 0, 8, 10),
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              onPressed: widget.session.completed
                                  ? null
                                  : _addTrackToSession,
                              icon: const Icon(Icons.add),
                              label: const Text('Titel hinzufügen'),
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (queue.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('Keine Titel in der Session.'),
                            )
                          else
                            for (var i = 0; i < queue.length; i++)
                              ListTile(
                                dense: true,
                                leading: Icon(
                                  i == currentIndex
                                      ? Icons.play_arrow
                                      : Icons.music_note,
                                ),
                                title: Text(
                                  queue[i].title,
                                  maxLines: MediaQuery.orientationOf(context) ==
                                          Orientation.portrait
                                      ? 2
                                      : 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Phase: ${_phaseLabel(widget.session.phaseForTrack(queue[i]) ?? _phaseWindowAt(_sessionElapsed).phase)}'
                                      '${widget.session.maxPercentForTrack(queue[i]) == null ? '' : ' · max ${widget.session.maxPercentForTrack(queue[i])} % HFmax'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Theme.of(context).colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      queue[i].artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                                onTap: () => widget.player.playAt(i),
                                trailing: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final narrow =
                                        MediaQuery.sizeOf(context).width < 520;
                                    if (narrow) {
                                      return PopupMenuButton<String>(
                                        tooltip: 'Titelaktionen',
                                        onSelected: (value) {
                                          switch (value) {
                                            case 'up':
                                              _moveTrack(i, -1);
                                              break;
                                            case 'down':
                                              _moveTrack(i, 1);
                                              break;
                                            case 'remove':
                                              _removeTrackFromSession(i);
                                              break;
                                            case 'limit':
                                              _editTrackPulseLimit(queue[i]);
                                              break;
                                          }
                                        },
                                        itemBuilder: (context) => [
                                          PopupMenuItem(
                                            value: 'limit',
                                            enabled: !widget.session.completed,
                                            child: ListTile(
                                              dense: true,
                                              leading: const Icon(Icons.monitor_heart_outlined),
                                              title: Text(
                                                widget.session.maxPercentForTrack(queue[i]) == null
                                                    ? 'Maximalpuls festlegen'
                                                    : 'Maximalpuls ändern',
                                              ),
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'up',
                                            enabled: !widget.session.completed &&
                                                i > 0,
                                            child: const ListTile(
                                              dense: true,
                                              leading:
                                                  Icon(Icons.arrow_upward),
                                              title: Text('Nach oben'),
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'down',
                                            enabled: !widget.session.completed &&
                                                i < queue.length - 1,
                                            child: const ListTile(
                                              dense: true,
                                              leading:
                                                  Icon(Icons.arrow_downward),
                                              title: Text('Nach unten'),
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'remove',
                                            enabled:
                                                !widget.session.completed,
                                            child: const ListTile(
                                              dense: true,
                                              leading: Icon(
                                                Icons.remove_circle_outline,
                                              ),
                                              title: Text(
                                                'Aus Session entfernen',
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                    }

                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: 'Maximalpuls für Titel',
                                          onPressed: widget.session.completed
                                              ? null
                                              : () => _editTrackPulseLimit(queue[i]),
                                          icon: const Icon(Icons.monitor_heart_outlined),
                                        ),
                                        IconButton(
                                          visualDensity:
                                              VisualDensity.compact,
                                          tooltip: 'Nach oben',
                                          onPressed:
                                              widget.session.completed || i == 0
                                                  ? null
                                                  : () => _moveTrack(i, -1),
                                          icon:
                                              const Icon(Icons.arrow_upward),
                                        ),
                                        IconButton(
                                          visualDensity:
                                              VisualDensity.compact,
                                          tooltip: 'Nach unten',
                                          onPressed: widget.session.completed ||
                                                  i == queue.length - 1
                                              ? null
                                              : () => _moveTrack(i, 1),
                                          icon:
                                              const Icon(Icons.arrow_downward),
                                        ),
                                        IconButton(
                                          visualDensity:
                                              VisualDensity.compact,
                                          tooltip:
                                              'Aus Session entfernen',
                                          onPressed: widget.session.completed
                                              ? null
                                              : () =>
                                                  _removeTrackFromSession(i),
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final narrow = constraints.maxWidth < 520;
                        final nextTimed = widget.session.nextTimedStep;
                        final label = widget.session.usesTimedIntervals
                            ? nextTimed == null
                                ? 'Nach Ablauf: Cool-down ausspielen'
                                : 'Als Nächstes: ${nextTimed.label}'
                            : nextPhase == null
                                ? 'Sessionende'
                                : 'Als Nächstes: ${_phaseLabel(nextPhase)}';

                        if (narrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.flag_outlined),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      label,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                onPressed: widget.session.usesTimedIntervals ||
                                    widget.session.completed ||
                                    nextPhase == null
                                    ? null
                                    : _startNextPhase,
                                icon: const Icon(Icons.skip_next),
                                label: const Text('Phase starten'),
                              ),
                            ],
                          );
                        }

                        return Row(
                          children: [
                            const Icon(Icons.flag_outlined),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                label,
                                style:
                                    Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilledButton.icon(
                              onPressed: widget.session.usesTimedIntervals ||
                                  widget.session.completed ||
                                  nextPhase == null
                                  ? null
                                  : _startNextPhase,
                              icon: const Icon(Icons.skip_next),
                              label: const Text('Phase starten'),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                StreamBuilder<PlayerState>(
                  stream: widget.player.playerStateStream,
                  initialData: widget.player.audio.playerState,
                  builder: (context, stateSnapshot) {
                    final playing = stateSnapshot.data?.playing ??
                        widget.player.audio.playing;
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton.filledTonal(
                          onPressed: widget.player.previous,
                          icon: const Icon(Icons.skip_previous),
                          tooltip: 'Vorheriger Titel',
                        ),
                        const SizedBox(width: 16),
                        IconButton.filled(
                          onPressed:
                              playing ? widget.player.pause : widget.player.play,
                          icon: Icon(
                            playing ? Icons.pause : Icons.play_arrow,
                          ),
                          iconSize: 34,
                          tooltip: playing ? 'Pause' : 'Weiter',
                        ),
                        const SizedBox(width: 16),
                        IconButton.filledTonal(
                          onPressed: widget.player.next,
                          icon: const Icon(Icons.skip_next),
                          tooltip: 'Nächster Titel',
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _endSession,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(
                    widget.session.completed ? 'Zur Planung zurück' : 'Session beenden',
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LiveValue extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _LiveValue({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Icon(icon),
          const SizedBox(height: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
        ],
      );
}

class _SessionHeartRateMiniChart extends StatelessWidget {
  final SpinningSessionController session;
  final Duration elapsed;

  const _SessionHeartRateMiniChart({
    required this.session,
    required this.elapsed,
  });

  @override
  Widget build(BuildContext context) {
    final ranges = <({Duration start, Duration end, int min, int max})>[];
    if (session.usesTimedIntervals) {
      for (final step in session.timedSchedule.steps) {
        final range = SpinningPlaylistService.heartRateRange(
          session.trainingProfile,
          step.phase,
        );
        ranges.add((
          start: step.start,
          end: step.end,
          min: range.min,
          max: range.max,
        ));
      }
    } else {
      final windows = SpinningSessionController.phaseWindowsFor(
        session.plan,
        session.customProfile,
      );
      for (var i = 0; i < windows.length; i++) {
        final window = windows[i];
        final custom = session.customProfile;
        final customSegment = custom != null && i < custom.segments.length
            ? custom.segments[i]
            : null;
        final standard = SpinningPlaylistService.heartRateRange(
          session.trainingProfile,
          window.phase,
        );
        ranges.add((
          start: window.start,
          end: window.end,
          min: customSegment?.minHeartRatePercent ?? standard.min,
          max: customSegment?.maxHeartRatePercent ?? standard.max,
        ));
      }
    }
    if (ranges.isEmpty) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    return StreamBuilder<HeartRateSensorState>(
      stream: session.heartRateSensor.stateStream,
      initialData: session.heartRateSensor.state,
      builder: (context, snapshot) {
        final state = snapshot.data ??
            const HeartRateSensorState.disconnected();
        final measuredAt = state.measuredAt;
        final now = DateTime.now();
        final maxHeartRate = session.maxHeartRate;
        final validPulse =
            state.status == HeartRateSensorStatus.connected &&
            measuredAt != null &&
            !measuredAt.isAfter(now) &&
            now.difference(measuredAt) <= const Duration(seconds: 4) &&
            state.bpm != null &&
            state.bpm! > 0 &&
            maxHeartRate != null &&
            maxHeartRate > 0;
        final livePercent = validPulse
            ? state.bpm! / maxHeartRate * 100
            : null;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 58,
              width: double.infinity,
              child: CustomPaint(
                painter: _SessionHeartRateMiniPainter(
                  ranges: ranges,
                  duration: session.plan.duration,
                  elapsed: elapsed,
                  livePercent: livePercent,
                  plannedColor: colors.primary,
                  bandColor: colors.primary.withValues(alpha: .14),
                  progressColor: colors.onSurface,
                  actualColor: colors.error,
                  gridColor: colors.outlineVariant,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(Icons.circle, size: 8, color: colors.onSurface),
                const SizedBox(width: 4),
                Text('Jetzt', style: Theme.of(context).textTheme.labelSmall),
                if (livePercent != null) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.circle, size: 8, color: colors.error),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${livePercent.round()} % HFmax',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SessionHeartRateMiniPainter extends CustomPainter {
  final List<({Duration start, Duration end, int min, int max})> ranges;
  final Duration duration;
  final Duration elapsed;
  final double? livePercent;
  final Color plannedColor;
  final Color bandColor;
  final Color progressColor;
  final Color actualColor;
  final Color gridColor;

  const _SessionHeartRateMiniPainter({
    required this.ranges,
    required this.duration,
    required this.elapsed,
    required this.livePercent,
    required this.plannedColor,
    required this.bandColor,
    required this.progressColor,
    required this.actualColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (ranges.isEmpty || duration.inMilliseconds <= 0 ||
        size.width <= 0 || size.height <= 0) {
      return;
    }
    const inset = 7.0;
    final width = (size.width - 2 * inset).clamp(1.0, double.infinity).toDouble();
    final height = (size.height - 2 * inset).clamp(1.0, double.infinity).toDouble();
    final total = duration.inMilliseconds;
    double x(Duration t) => inset +
        (t.inMilliseconds / total).clamp(0.0, 1.0).toDouble() * width;
    double y(num percent) => inset + height *
        (1 - ((percent - 40) / 60).clamp(0.0, 1.0).toDouble());

    final grid = Paint()..color = gridColor..strokeWidth = 1;
    for (final percent in [60, 80]) {
      canvas.drawLine(
        Offset(inset, y(percent)),
        Offset(size.width - inset, y(percent)),
        grid,
      );
    }
    final fill = Paint()..color = bandColor;
    final stroke = Paint()
      ..color = plannedColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    double? previousY;
    for (final range in ranges) {
      final a = x(range.start);
      final b = x(range.end);
      if (b <= a) continue;
      final upper = y(range.max);
      final lower = y(range.min);
      canvas.drawRect(
        Rect.fromLTRB(a, upper < lower ? upper : lower,
            b, upper > lower ? upper : lower),
        fill,
      );
      final middle = y((range.min + range.max) / 2);
      if (previousY != null) {
        canvas.drawLine(Offset(a, previousY), Offset(a, middle), stroke);
      }
      canvas.drawLine(Offset(a, middle), Offset(b, middle), stroke);
      previousY = middle;
    }

    final currentX = x(elapsed);
    final currentRange = ranges.lastWhere(
      (range) => elapsed < range.end,
      orElse: () => ranges.last,
    );
    final targetY = y((currentRange.min + currentRange.max) / 2);
    canvas.drawLine(
      Offset(currentX, inset),
      Offset(currentX, size.height - inset),
      Paint()..color = progressColor.withValues(alpha: .35)..strokeWidth = 1,
    );
    canvas.drawCircle(Offset(currentX, targetY), 5,
        Paint()..color = progressColor);
    canvas.drawCircle(Offset(currentX, targetY), 2,
        Paint()..color = plannedColor);

    if (livePercent != null) {
      final actual = Offset(currentX, y(livePercent!));
      canvas.drawCircle(actual, 6, Paint()..color = actualColor);
      canvas.drawCircle(actual, 3,
          Paint()..color = progressColor);
    }
  }

  @override
  bool shouldRepaint(covariant _SessionHeartRateMiniPainter old) => true;
}
