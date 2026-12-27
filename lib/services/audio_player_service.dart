import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/track.dart';
import 'equalizer_service.dart';
import 'settings_service.dart';
import 'windows_network_audio_source.dart';

class AudioPlayerService {
  // Two persistent decks: crossfade swaps the active deck instead of
  // reloading and seeking the incoming song at the end of the blend.
  final AndroidEqualizer _equalizerA = AndroidEqualizer();
  final AndroidEqualizer _equalizerB = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessA = AndroidLoudnessEnhancer();
  final AndroidLoudnessEnhancer _loudnessB = AndroidLoudnessEnhancer();
  late final AudioPlayer _deckA;
  late final AudioPlayer _deckB;
  late AudioPlayer _activeDeck;
  AudioPlayer get audio => _activeDeck;
  AndroidEqualizer get equalizer =>
      identical(audio, _deckA) ? _equalizerA : _equalizerB;
  AndroidLoudnessEnhancer get loudnessEnhancer =>
      identical(audio, _deckA) ? _loudnessA : _loudnessB;
  AndroidEqualizer _equalizerFor(AudioPlayer deck) =>
      identical(deck, _deckA) ? _equalizerA : _equalizerB;
  AndroidLoudnessEnhancer _loudnessFor(AudioPlayer deck) =>
      identical(deck, _deckA) ? _loudnessA : _loudnessB;
  AudioPlayer get _inactiveDeck =>
      identical(audio, _deckA) ? _deckB : _deckA;
  final List<Track> queue = [];
  final Set<String> _explorerPaths = <String>{};
  final List<int> _history = [];
  final StreamController<Track?> _trackController = StreamController.broadcast();
  final StreamController<List<Track>> _queueController = StreamController.broadcast();
  final StreamController<String> _errorController = StreamController.broadcast();
  late StreamSubscription<PlayerState> _stateSub;
  late StreamSubscription<Duration> _positionSub;
  late StreamSubscription<Duration?> _durationSub;
  final StreamController<PlayerState> _playerStateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durationController =
      StreamController<Duration?>.broadcast();
  bool _automaticCrossfadeInProgress = false;
  int? _automaticCrossfadeTriggeredIndex;

  int currentIndex = -1;
  bool shuffle = false;
  LoopMode loopMode = LoopMode.off;
  bool _completionInProgress = false;
  int _navigationRevision = 0;
  // Optional session-specific selection at a natural song ending.
  // Return -1 to stop after the current song, null for normal navigation.
  int? Function(int currentIndex)? onTrackCompleted;
  // A read-only preview lets Spinning approve an early fade without moving
  // its queue, completing the workout or changing any phase timers.
  int? Function(int currentIndex)? onSessionCrossfadeTarget;
  double _playerVolume = .8;
  double _fadeSeconds = 0;
  bool _crossfadeEnabled = true;

  double get crossfadeSeconds => _fadeSeconds;
  bool get crossfadeEnabled => _crossfadeEnabled && _fadeSeconds > 0;

  Future<void> toggleCrossfade() async {
    // First tap turns the effect on with a useful default duration.
    if (_fadeSeconds <= 0) {
      _fadeSeconds = 5;
      _crossfadeEnabled = true;
      await _settings.setCrossfade(_fadeSeconds);
    } else {
      _crossfadeEnabled = !_crossfadeEnabled;
    }
    await _settings.setCrossfadeEnabled(_crossfadeEnabled);
    if (!_crossfadeEnabled) await _resetFade();
  }
  double _fadeGain = 1;
  double _outgoingGain = 0;
  AudioPlayer? _outgoingFadePlayer;
  bool _incomingSourceReady = false;
  int _fadeRevision = 0;
  double _preamp = 0;
  double _bass = 0;
  double _treble = 0;
  List<double> _manualEqBands = const [];
  List<double> _savedEqBands = const [];
  bool _audioSettingsLoaded = false;
  final Map<AudioPlayer, int> _equalizerConfiguredSessions =
      <AudioPlayer, int>{};
  final SettingsService _settings = SettingsService();

  AudioPlayerService() {
    _deckA = _newDeck(_equalizerA, _loudnessA);
    _deckB = _newDeck(_equalizerB, _loudnessB);
    _activeDeck = _deckA;
    _listenToActiveDeck();
  }

  AudioPlayer _newDeck(
    AndroidEqualizer eq,
    AndroidLoudnessEnhancer loudness,
  ) => Platform.isAndroid
      ? AudioPlayer(
          audioPipeline: AudioPipeline(
            androidAudioEffects: [eq, loudness],
          ),
        )
      : AudioPlayer();

  void _listenToActiveDeck() {
    final deck = audio;
    _stateSub = deck.playerStateStream.listen((state) {
      if (!identical(audio, deck)) return;
      if (!_playerStateController.isClosed) _playerStateController.add(state);
      if (state.processingState == ProcessingState.completed) {
        _handleCompletion();
      }
    });
    _positionSub = deck.positionStream.listen((position) {
      if (!identical(audio, deck)) return;
      if (!_positionController.isClosed) _positionController.add(position);
      _checkAutomaticCrossfade(position);
    });
    _durationSub = deck.durationStream.listen((duration) {
      if (identical(audio, deck) && !_durationController.isClosed) {
        _durationController.add(duration);
      }
    });
    _playerStateController.add(deck.playerState);
    _positionController.add(deck.position);
    _durationController.add(deck.duration);
  }

  void _activateDeck(AudioPlayer deck) {
    if (identical(deck, audio)) return;
    // A deck handover must be atomic. Awaiting subscription cancellation
    // before changing _activeDeck lets a rapid Skip/Pause enter and replace
    // the track while the previous handover is still pending.
    final oldStateSub = _stateSub;
    final oldPositionSub = _positionSub;
    final oldDurationSub = _durationSub;
    _activeDeck = deck;
    _listenToActiveDeck();
    // Old callbacks already guard against an inactive deck.
    unawaited(oldStateSub.cancel());
    unawaited(oldPositionSub.cancel());
    unawaited(oldDurationSub.cancel());
    // The new deck owns the UI, Bluetooth media session and completion now.
    _trackController.add(currentTrack);
    _publishQueue();
  }

  void _checkAutomaticCrossfade(Duration position) {
    // During Spinning, preview the immediate successor without invoking
    // the session's completion callback before the crossfade actually starts.
    final sessionTarget = onTrackCompleted == null
        ? null
        : onSessionCrossfadeTarget?.call(currentIndex);
    if (!crossfadeEnabled ||
        (onTrackCompleted != null &&
            (sessionTarget == null ||
                sessionTarget < 0 ||
                sessionTarget >= queue.length)) ||
        _automaticCrossfadeInProgress ||
        _outgoingFadePlayer != null ||
        !audio.playing ||
        audio.processingState != ProcessingState.ready ||
        currentTrack == null ||
        !canGoNext ||
        loopMode == LoopMode.one) {
      return;
    }

    final duration = audio.duration;
    if (duration == null || duration <= Duration.zero) return;

    final fade = Duration(milliseconds: (_fadeSeconds * 1000).round());
    // Avoid crossfading tiny tracks and inaccurate end-of-file metadata.
    if (duration <= fade + const Duration(seconds: 2)) return;

    final remaining = duration - position;
    if (remaining > fade || remaining <= Duration.zero) return;

    // Position streams can emit repeatedly near the end of one song.
    if (_automaticCrossfadeTriggeredIndex == currentIndex) return;
    _automaticCrossfadeTriggeredIndex = currentIndex;
    _automaticCrossfadeInProgress = true;
    unawaited(next().catchError((Object error, StackTrace stack) {
      _publishError(error, fallback: 'Automatische Überblendung fehlgeschlagen.');
    }).whenComplete(() {
      _automaticCrossfadeInProgress = false;
    }));
  }

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;
  Stream<Track?> get currentTrackStream => _trackController.stream;
  Stream<List<Track>> get queueStream => _queueController.stream;
  Stream<String> get errorStream => _errorController.stream;

  Track? get currentTrack =>
      currentIndex >= 0 && currentIndex < queue.length ? queue[currentIndex] : null;

  bool get canGoNext {
    if (queue.isEmpty || currentIndex < 0) return false;
    if (queue.length > 1 && shuffle) return true;
    if (currentIndex < queue.length - 1) return true;
    return loopMode == LoopMode.all;
  }

  bool get canGoPrevious =>
      audio.position > const Duration(seconds: 3) ||
      (shuffle && _history.isNotEmpty) ||
      currentIndex > 0 ||
      loopMode == LoopMode.all;

  void _publishQueue() => _queueController.add(List.unmodifiable(queue));

  void _publishError(Object error, {String? fallback}) {
    final message = error is PlayerException && (error.message ?? '').isNotEmpty
        ? error.message ?? ''
        : fallback ?? 'Wiedergabe konnte nicht gestartet werden.';
    if (!_errorController.isClosed) _errorController.add(message);
  }

  void _startPlayback() {
    unawaited(play().catchError((Object error, StackTrace stack) {
      _publishError(error);
    }));
  }

  Future<void> _handleCompletion() async {
    if (_completionInProgress || _outgoingFadePlayer != null) return;
    final revision = _navigationRevision;
    _completionInProgress = true;
    try {
      // A manual jump may replace the completed audio source before the
      // completion callback gets to navigate to another track.
      if (audio.processingState != ProcessingState.completed ||
          revision != _navigationRevision) {
        return;
      }
      await next(fromCompletion: true);
    } catch (e) {
      _publishError(e);
    } finally {
      _completionInProgress = false;
    }
  }

  Future<void> setQueue(
    List<Track> tracks, {
    int startIndex = 0,
    bool load = true,
    bool preserveCurrent = true,
    bool fromExplorer = false,
  }) async {
    // Keep external library refreshes from replacing a running Spinning queue.
    if (onTrackCompleted != null) return;
    await _resetFade();
    _navigationRevision++;
    final oldTrack = currentTrack;
    final oldPosition = audio.position;
    final wasPlaying = audio.playing;

    _explorerPaths.clear();
    if (fromExplorer && Platform.isWindows) {
      _explorerPaths.addAll(tracks.map((track) => track.path));
    }
    queue
      ..clear()
      ..addAll(tracks);
    _history.clear();

    if (queue.isEmpty) {
      currentIndex = -1;
      _trackController.add(null);
      _publishQueue();
      await audio.stop();
      return;
    }

    final preservedIndex = !preserveCurrent || oldTrack == null
        ? -1
        : queue.indexWhere((item) => item.id == oldTrack.id);
    currentIndex = preservedIndex >= 0
        ? preservedIndex
        : startIndex.clamp(0, queue.length - 1);

    if (fromExplorer) {
      // Show the selected file even while the native decoder is opening it.
      _trackController.add(currentTrack);
      _publishQueue();
    }

    if (load) {
      await _load();
      if (preserveCurrent && oldTrack != null && preservedIndex >= 0) {
        await seek(oldPosition);
        if (wasPlaying) _startPlayback();
      }
    } else {
      _trackController.add(currentTrack);
    }
    _publishQueue();
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= queue.length) return;
    _navigationRevision++;
    if (index == currentIndex &&
        audio.processingState != ProcessingState.idle &&
        audio.processingState != ProcessingState.completed) {
      _startPlayback();
      return;
    }

    final outgoingTrack = currentTrack;
    currentIndex = index;
    await _loadAndStart(
      fading: audio.playing,
      outgoingTrack: outgoingTrack,
    );
    _publishQueue();
  }

  void updateTrack(Track track) {
    final index = queue.indexWhere((item) => item.id == track.id);
    if (index < 0) return;

    queue[index] = track;
    _publishQueue();

    if (index == currentIndex) {
      _trackController.add(track);
    }
  }

  Future<void> addToQueue(Track track) async {
    queue.add(track);
    if (currentIndex == -1) {
      currentIndex = 0;
      await _load();
    }
    _publishQueue();
  }

  Future<void> addTracksToQueue(List<Track> tracks, {bool fromExplorer = false}) async {
    if (tracks.isEmpty) return;
    if (fromExplorer && Platform.isWindows) {
      _explorerPaths.addAll(tracks.map((track) => track.path));
    }
    final wasEmpty = queue.isEmpty;
    queue.addAll(tracks);
    if (wasEmpty) {
      currentIndex = 0;
      await _load();
    }
    _publishQueue();
  }

  Future<void> playNext(Track track) async {
    if (queue.isEmpty || currentIndex < 0) {
      await addToQueue(track);
      return;
    }
    final insertAt = (currentIndex + 1).clamp(0, queue.length);
    queue.insert(insertAt, track);
    _shiftHistoryAfterInsert(insertAt);
    _publishQueue();
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= queue.length) return;
    final wasCurrent = index == currentIndex;
    final wasPlaying = audio.playing;

    queue.removeAt(index);
    _shiftHistoryAfterRemove(index);

    if (queue.isEmpty) {
      currentIndex = -1;
      _trackController.add(null);
      _publishQueue();
      await audio.stop();
      return;
    }

    if (index < currentIndex) {
      currentIndex--;
    } else if (wasCurrent) {
      if (currentIndex >= queue.length) currentIndex = queue.length - 1;
      await _load();
      if (wasPlaying) _startPlayback();
    }

    _publishQueue();
  }

  Future<void> move(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= queue.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= queue.length || newIndex == oldIndex) return;

    final history = List<int>.from(_history);
    final item = queue.removeAt(oldIndex);
    queue.insert(newIndex, item);

    currentIndex = _movedIndex(currentIndex, oldIndex, newIndex);
    _history
      ..clear()
      ..addAll(history.map((i) => _movedIndex(i, oldIndex, newIndex)));
    _publishQueue();
    _trackController.add(currentTrack);
  }

  Future<void> clearQueue() async {
    if (onTrackCompleted != null) return;
    await _resetFade();
    queue.clear();
    _history.clear();
    currentIndex = -1;
    _trackController.add(null);
    _publishQueue();
    await audio.stop();
  }

  int _movedIndex(int index, int oldIndex, int newIndex) {
    if (index == oldIndex) return newIndex;
    if (oldIndex < newIndex && index > oldIndex && index <= newIndex) return index - 1;
    if (newIndex < oldIndex && index >= newIndex && index < oldIndex) return index + 1;
    return index;
  }

  void _shiftHistoryAfterInsert(int index) {
    for (var i = 0; i < _history.length; i++) {
      if (_history[i] >= index) _history[i]++;
    }
  }

  void _shiftHistoryAfterRemove(int index) {
    _history.removeWhere((i) => i == index);
    for (var i = 0; i < _history.length; i++) {
      if (_history[i] > index) _history[i]--;
    }
  }

  Future<void> _setTrackSource(AudioPlayer deck, Track track) async {
    if (Platform.isWindows && _explorerPaths.contains(track.path) &&
        WindowsNetworkAudioSource.isUncPath(track.path)) {
      // The decoder may misinterpret a UNC path after file-URI conversion.
      // Let Dart read the share and feed its bytes via the local proxy.
      await deck.setAudioSource(WindowsNetworkAudioSource(File(track.path)));
    } else {
      await deck.setFilePath(track.path);
    }
  }

  Future<void> _load() async {
    final t = currentTrack;
    if (t == null) return;

    try {
      // Persist the selected track before touching the native audio source.
      // This survives fast app closes and source-load failures much better.
      await _settings.setLastTrackId(t.id);
      await _setTrackSource(audio, t);
      _automaticCrossfadeTriggeredIndex = null;
      // EQ settings belong to Android's audio session, not to each song.
      // Reapplying all bands on every track load adds unnecessary native
      // calls and can disturb an otherwise smooth transition.
      final sessionId = audio.androidAudioSessionId;
      if (_audioSettingsLoaded &&
          Platform.isAndroid &&
          sessionId != null &&
          sessionId != _equalizerConfiguredSessions[audio]) {
        await _restoreEqualizerIfAvailable();
      }
      _trackController.add(t);
    } on PlayerException catch (e) {
      await audio.stop();
      _trackController.add(_explorerPaths.contains(t.path) ? t : null);
      _publishError(e, fallback: 'Titel konnte nicht geladen werden.');
      rethrow;
    }
  }

  Future<void> play() async {
    if (currentTrack == null) return;

    // A restored queue can have a valid currentIndex while the native
    // player is still idle. In that state play() alone cannot produce audio.
    if (audio.audioSource == null ||
        audio.processingState == ProcessingState.idle ||
        audio.processingState == ProcessingState.completed) {
      await _load();
    }

    try {
      await audio.play();
    } on PlayerException catch (e) {
      await audio.stop();
      _publishError(e, fallback: 'Wiedergabe konnte nicht gestartet werden.');
      rethrow;
    }
  }

  Future<void> pause() async {
    ++_navigationRevision;
    final incoming = _outgoingFadePlayer;
    if (incoming != null && !_incomingSourceReady) {
      // Cancel a pending source load before adopting the other deck.
      // Reload the selected title on the current deck, but stay paused.
      final revision = ++_fadeRevision;
      await audio.pause();
      if (revision != _fadeRevision) return;
      await _stopOutgoingFade();
      if (revision != _fadeRevision) return;
      _fadeGain = 1;
      await _applyEffectiveVolume();
      if (revision != _fadeRevision) return;
      await _load();
      return;
    }
    if (incoming != null) {
      // The selected track already plays on the incoming deck. Preserve its
      // exact position when Pause interrupts the blend; otherwise resuming
      // would play the old deck under the new track's title.
      ++_fadeRevision;
      final outgoing = audio;
      final revision = _fadeRevision;
      _outgoingFadePlayer = null;
      _incomingSourceReady = false;
      _outgoingGain = 0;
      _fadeGain = 1;
      _activateDeck(incoming);
      await Future.wait([incoming.pause(), outgoing.pause()]);
      if (revision != _fadeRevision) return;
      await outgoing.stop();
      if (revision != _fadeRevision) return;
      await _applyEffectiveVolume();
      await _persistCrossfadeSelection();
      return;
    }
    await _resetFade();
    await audio.pause();
  }

  // AudioService and Bluetooth stop must cancel both decks. Stopping only
  // the active deck could leave the incoming track audible mid-crossfade.
  Future<void> stop() async {
    ++_navigationRevision;
    await _resetFade();
    await audio.stop();
  }

  Future<void> seek(Duration p) {
    final duration = audio.duration;
    if (duration == null) return audio.seek(p);
    final clamped = Duration(
      milliseconds: p.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    return audio.seek(clamped);
  }

  Future<void> seekRelative(Duration delta) {
    return seek(audio.position + delta);
  }
  Future<void> setVolume(double v) async {
    _playerVolume = v.clamp(0, 1).toDouble();
    await _applyEffectiveVolume();
  }

  Future<void> setFadeDuration(double seconds) async {
    _fadeSeconds = seconds.clamp(0, 12).toDouble();
    if (_fadeSeconds > 0 && !_crossfadeEnabled) {
      _crossfadeEnabled = true;
      await _settings.setCrossfadeEnabled(true);
    }
    if (_fadeSeconds == 0) await _resetFade();
  }

  Future<void> _stopOutgoingFade() async {
    final outgoing = _outgoingFadePlayer;
    _outgoingFadePlayer = null;
    _incomingSourceReady = false;
    _outgoingGain = 0;
    if (outgoing == null || identical(outgoing, audio)) return;
    // Decks are reused. Never dispose a deck that may become active later.
    try {
      await outgoing.stop();
    } catch (_) {
      // Cancellation must not interrupt the current playback.
    }
  }

  Future<void> _resetFade() async {
    final revision = ++_fadeRevision;
    await _stopOutgoingFade();
    if (revision != _fadeRevision) return;
    _fadeGain = 1;
    await _applyEffectiveVolume();
  }

  double get _baseVolume {
    final attenuation = _preamp < 0
        ? math.pow(10, _preamp / 20).toDouble()
        : 1.0;
    return (_playerVolume * attenuation).clamp(0, 1).toDouble();
  }

  // Keep the primary player responsible for playback state, Android
  // notification and queue. A temporary second player carries the incoming
  // song during the overlap; the current song is never restarted mid-play.
  Future<void> _loadAndStart({
    bool fading = false,
    Track? outgoingTrack,
  }) async {
    // During a rapid second skip the previous transition may still own the
    // shadow player. Cancel it and use a direct switch instead of replaying
    // the wrong outgoing track on another temporary channel.
    final hadActiveTransition = _outgoingFadePlayer != null;
    final revision = ++_fadeRevision;
    await _stopOutgoingFade();
    if (revision != _fadeRevision) return;

    final overlap = !hadActiveTransition && fading && crossfadeEnabled &&
        audio.playing && outgoingTrack != null;
    if (!overlap) {
      _fadeGain = 1;
      await _applyEffectiveVolume();
      if (revision != _fadeRevision) return;
      await _load();
      if (revision != _fadeRevision) return;
      _startPlayback();
      return;
    }

    final incoming = _inactiveDeck;
    final outgoing = audio;
    var committed = false;
    try {
      _outgoingFadePlayer = incoming;
      _incomingSourceReady = false;
      _outgoingGain = 0;
      await incoming.stop();
      await incoming.setVolume(0);
      await incoming.setSpeed(audio.speed);
      final incomingTrack = currentTrack;
      if (incomingTrack == null) return;
      await _setTrackSource(incoming, incomingTrack);
      if (revision != _fadeRevision) return;
      _incomingSourceReady = true;

      // Each Android deck has its own session and equalizer. Configure it
      // before making the incoming song audible.
      if (Platform.isAndroid && _audioSettingsLoaded) {
        try {
          await _restoreEqualizerIfAvailable(target: incoming);
        } catch (error) {
          // An unavailable effect must not interrupt playback.
          debugPrint('[Crossfade] Secondary EQ unavailable: $error');
        }
        try {
          final loudness = _loudnessFor(incoming);
          await loudness.setTargetGain(_preamp > 0 ? _preamp : 0);
          await loudness.setEnabled(_preamp > 0);
        } catch (_) {}
      }
      if (revision != _fadeRevision) return;

      unawaited(incoming.play().catchError((Object error) {
        debugPrint('[Crossfade] Incoming deck failed: $error');
      }));
      await Future<void>.delayed(const Duration(milliseconds: 70));
      if (revision != _fadeRevision) return;

      final clock = Stopwatch()..start();
      final durationMs = (_fadeSeconds * 1000).round();
      while (revision == _fadeRevision) {
        final t = (clock.elapsedMilliseconds / durationMs).clamp(0.0, 1.0);
        // Keep the blend progressing evenly through the full duration.
        // Smoothstep accelerated both volume changes around the midpoint,
        // making the old track disappear and the new track grow too quickly.
        // Equal-power trigonometric gains already soften both endpoints.
        final shaped = t;
        final equalPowerOut = math.cos(shaped * math.pi / 2);
        final equalPowerIn = math.sin(shaped * math.pi / 2);
        // Pure equal-power can sound a little louder in the middle with
        // heavily mastered music. Blend toward linear gain to soften it
        // without producing the large middle dip of pure linear fading.
        const equalPowerMix = 0.75;
        _fadeGain = equalPowerMix * equalPowerOut +
            (1 - equalPowerMix) * (1 - shaped);
        _outgoingGain = equalPowerMix * equalPowerIn +
            (1 - equalPowerMix) * shaped;
        await _applyEffectiveVolume();
        if (t >= 1) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      if (revision != _fadeRevision) return;

      // CRITICAL: the incoming song must NEVER be reloaded or sought after
      // being faded in. Simply make its already-running deck the active one.
      _outgoingFadePlayer = null;
      _incomingSourceReady = false;
      _outgoingGain = 0;
      _fadeGain = 1;
      _activateDeck(incoming);
      committed = true;
      _automaticCrossfadeTriggeredIndex = null;
      await _applyEffectiveVolume();
      if (kDebugMode) {
        debugPrint('[Crossfade] deck swapped at ${audio.position.inMilliseconds}ms '
            '(no reload / no seek)');
      }
      // The retired deck can now be reused for the following transition.
      if (revision != _fadeRevision) return;
      await outgoing.stop();
      if (revision != _fadeRevision) return;
      await _persistCrossfadeSelection();
    } catch (error) {
      if (revision == _fadeRevision) {
        _publishError(error, fallback: 'Überblendung fehlgeschlagen.');
        rethrow;
      }
    } finally {
      if (revision == _fadeRevision) {
        _fadeGain = 1;
        if (!committed) await _stopOutgoingFade();
        await _applyEffectiveVolume();
      }
    }
  }

  Future<void> _persistCrossfadeSelection() async {
    final track = currentTrack;
    if (track == null) return;
    try {
      await _settings.setLastTrackId(track.id);
    } catch (error) {
      // A settings failure must not invalidate an already audible track.
      debugPrint('[Crossfade] Could not persist selected track: $error');
    }
  }

  Future<void> _applyEffectiveVolume() async {
    final base = _baseVolume;
    await audio.setVolume((base * _fadeGain).clamp(0, 1).toDouble());
    final outgoing = _outgoingFadePlayer;
    if (outgoing != null) {
      try {
        await outgoing.setVolume((base * _outgoingGain).clamp(0, 1).toDouble());
      } catch (_) {
        // A concurrent skip may have disposed this outgoing channel.
        // Never interrupt primary playback because of that race.
      }
    }
  }

  Future<void> setPreamp(double decibels) async {
    _preamp = decibels.clamp(-12, 12).toDouble();
    await _applyEffectiveVolume();

    if (!Platform.isAndroid) return;

    if (_preamp > 0) {
      await loudnessEnhancer.setTargetGain(_preamp);
      await loudnessEnhancer.setEnabled(true);
    } else {
      await loudnessEnhancer.setTargetGain(0);
      await loudnessEnhancer.setEnabled(false);
    }
  }

  Future<void> setBass(double decibels) async {
    _bass = decibels.clamp(-12, 12).toDouble();
    await _applyToneEq();
  }

  Future<void> setTreble(double decibels) async {
    _treble = decibels.clamp(-12, 12).toDouble();
    await _applyToneEq();
  }

  Future<void> setEqBand(int index, double gain) async {
    try {
      final info = await EqualizerService(effect: equalizer).info;
      if (info == null || index < 0 || index >= info.bands.length) return;

      if (_manualEqBands.length != info.bands.length) {
        final old = _manualEqBands;
        _manualEqBands = List.generate(
          info.bands.length,
          (i) => i < old.length ? old[i] : 0,
        );
      }

      _manualEqBands[index] = gain.clamp(
        info.minDecibels,
        info.maxDecibels,
      ).toDouble();
      _savedEqBands = List<double>.from(_manualEqBands);
      await _applyToneEq(info: info);
    } catch (_) {
      // Android can temporarily invalidate the audio effect/session.
      // Keep the requested value in memory and reapply it after the next load.
      if (index >= 0) {
        final needed = index + 1;
        if (_savedEqBands.length < needed) {
          final old = _savedEqBands;
          _savedEqBands = List.generate(
            needed,
            (i) => i < old.length ? old[i] : 0,
          );
        }
        _savedEqBands[index] = gain;
      }
    }
  }

  double _bassWeight(double hz) {
    if (hz <= 125) return 1;
    if (hz <= 250) return .7;
    if (hz <= 500) return .35;
    return 0;
  }

  double _trebleWeight(double hz) {
    if (hz >= 8000) return 1;
    if (hz >= 4000) return .7;
    if (hz >= 2000) return .35;
    return 0;
  }

  Future<void> _applyToneEq({
    EqualizerInfo? info,
    AudioPlayer? target,
  }) async {
    if (!Platform.isAndroid) return;
    final deck = target ?? audio;
    final effect = _equalizerFor(deck);
    try {
      final params = info ?? await EqualizerService(effect: effect).info;
      if (params == null || params.bands.isEmpty) return;

      if (_manualEqBands.length != params.bands.length) {
        final source = _savedEqBands.isNotEmpty ? _savedEqBands : _manualEqBands;
        _manualEqBands = List.generate(
          params.bands.length,
          (i) => i < source.length ? source[i] : 0,
        );
      }

      var anyEffect = false;
      for (var i = 0; i < params.bands.length; i++) {
        final hz = params.bands[i].centerFrequency;
        final gain = (
          _manualEqBands[i] +
          (_bass * _bassWeight(hz)) +
          (_treble * _trebleWeight(hz))
        ).clamp(params.minDecibels, params.maxDecibels).toDouble();
        await params.bands[i].setGain(gain);
        if (gain.abs() > .001) anyEffect = true;
      }
      await effect.setEnabled(anyEffect);
    } catch (_) {
      // The native effect can disappear briefly when Android recreates
      // the audio session. It will be reapplied after the next track load.
    }
  }

  Future<EqualizerInfo?> equalizerInfo() async {
    if (!Platform.isAndroid) return null;
    try {
      final info = await EqualizerService(effect: equalizer)
          .info
          .timeout(const Duration(milliseconds: 800));
      debugPrint(
        '[EQ] parameters: '
        '${info == null ? 'nicht verfügbar' : '${info.bands.length} Bänder'} '
        'session=${audio.androidAudioSessionId} '
        'state=${audio.processingState.name} playing=${audio.playing}',
      );
      return info;
    } on TimeoutException {
      debugPrint(
        '[EQ] parameters Timeout '
        'session=${audio.androidAudioSessionId} '
        'state=${audio.processingState.name} playing=${audio.playing}',
      );
      return null;
    }
  }

  Future<EqualizerInfo?> ensureEqualizerReady() async {
    if (!Platform.isAndroid) return null;

    debugPrint(
      '[EQ] ensure start: track=${currentTrack?.title ?? 'null'} '
      'session=${audio.androidAudioSessionId} '
      'state=${audio.processingState.name} playing=${audio.playing}',
    );

    EqualizerInfo? info;
    if (audio.androidAudioSessionId != null) {
      info = await equalizerInfo();
      if (info != null && info.bands.isNotEmpty) {
        debugPrint('[EQ] bereits verfügbar.');
        return info;
      }
    } else {
      debugPrint('[EQ] noch keine Session, Parameterabfrage wird übersprungen.');
    }

    final track = currentTrack;
    if (track == null) {
      debugPrint('[EQ] Abbruch: kein aktueller Track.');
      return null;
    }

    try {
      if (audio.processingState == ProcessingState.idle ||
          audio.processingState == ProcessingState.completed) {
        debugPrint('[EQ] lade Quelle: ${track.path}');
        await _setTrackSource(audio, track);
        debugPrint(
          '[EQ] Quelle geladen: session=${audio.androidAudioSessionId} '
          'state=${audio.processingState.name}',
        );
        _trackController.add(track);
      }

      if (audio.androidAudioSessionId == null) {
        final oldPosition = audio.position;
        final wasPlaying = audio.playing;

        if (!wasPlaying) {
          debugPrint('[EQ] prime playback stumm starten.');
          await audio.setVolume(0);
          unawaited(
            audio.play().catchError((Object error, StackTrace stackTrace) {
              debugPrint('[EQ] prime play Fehler: $error');
            }),
          );
        }

        try {
          final sessionId = await audio.androidAudioSessionIdStream
              .firstWhere((id) => id != null)
              .timeout(const Duration(seconds: 3));
          debugPrint('[EQ] audioSessionId erhalten: $sessionId');
        } on TimeoutException {
          debugPrint(
            '[EQ] Timeout: keine audioSessionId nach 3 Sekunden. '
            'state=${audio.processingState.name} playing=${audio.playing}',
          );
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }

        if (!wasPlaying) {
          debugPrint('[EQ] prime playback pausieren/zurücksetzen.');
          await audio.pause();
          await audio.seek(oldPosition);
          await _applyEffectiveVolume();
        }
      }

      if (audio.androidAudioSessionId == null) {
        debugPrint('[EQ] Abbruch: audioSessionId weiterhin null.');
        return null;
      }

      for (var attempt = 0; attempt < 6; attempt++) {
        info = await equalizerInfo();
        if (info != null && info.bands.isNotEmpty) {
          debugPrint(
            '[EQ] bereit nach Versuch ${attempt + 1}: '
            '${info.bands.length} Bänder.',
          );
          if (_audioSettingsLoaded) {
            await _restoreEqualizerIfAvailable(info: info);
          }
          return info;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      debugPrint('[EQ] Session vorhanden, aber Parameter bleiben leer.');
    } catch (error, stackTrace) {
      debugPrint('[EQ] Initialisierung fehlgeschlagen: $error');
      debugPrintStack(stackTrace: stackTrace);
      try {
        await _applyEffectiveVolume();
      } catch (_) {}
      return null;
    }

    return null;
  }

  Future<void> _restoreEqualizerIfAvailable({
    EqualizerInfo? info,
    AudioPlayer? target,
  }) async {
    if (!Platform.isAndroid) return;
    final deck = target ?? audio;
    EqualizerInfo? params = info;
    if (params == null) {
      try {
        params = await EqualizerService(effect: _equalizerFor(deck)).info
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {
        return;
      }
    }
    final resolved = params;
    if (resolved == null || resolved.bands.isEmpty) return;

    _manualEqBands = List.generate(
      resolved.bands.length,
      (i) => i < _savedEqBands.length
          ? _savedEqBands[i].clamp(
              resolved.minDecibels,
              resolved.maxDecibels,
            ).toDouble()
          : 0,
    );
    await _applyToneEq(info: resolved, target: deck);
    final sessionId = deck.androidAudioSessionId;
    if (sessionId != null) _equalizerConfiguredSessions[deck] = sessionId;
  }

  Future<void> setSpeed(double v) async {
    final speed = v.clamp(.5, 2).toDouble();
    await audio.setSpeed(speed);
    await _inactiveDeck.setSpeed(speed);
  }

  Future<void> restoreAudioSettings() async {
    final settings = SettingsService();
    final values = await Future.wait([
      settings.volume,
      settings.speed,
      settings.eqBands,
      settings.preamp,
      settings.bass,
      settings.treble,
      settings.shuffle,
      settings.repeatMode,
      settings.crossfade,
      settings.crossfadeEnabled,
    ]);

    _playerVolume = (values[0] as double).clamp(0, 1).toDouble();
    _savedEqBands = List<double>.from(values[2] as List<double>);
    _preamp = (values[3] as double).clamp(-12, 12).toDouble();
    _bass = (values[4] as double).clamp(-12, 12).toDouble();
    _treble = (values[5] as double).clamp(-12, 12).toDouble();
    _fadeSeconds = (values[8] as double).clamp(0, 12).toDouble();
    _crossfadeEnabled = values[9] as bool;
    shuffle = values[6] as bool;
    loopMode = switch ((values[7] as int).clamp(0, 2)) {
      1 => LoopMode.all,
      2 => LoopMode.one,
      _ => LoopMode.off,
    };
    _audioSettingsLoaded = true;

    // Navigation is handled by this service, so keep just_audio's own
    // shuffle/repeat disabled and restore only our persisted mode state.
    await audio.setShuffleModeEnabled(false);
    await audio.setLoopMode(LoopMode.off);
    _publishQueue();

    await setSpeed(values[1] as double);
    await _applyEffectiveVolume();

    try {
      await setPreamp(_preamp);
    } catch (_) {
      // Loudness enhancer may also be unavailable before the first source.
    }

    await _restoreEqualizerIfAvailable();
  }

  int _nextShuffleIndex() {
    if (queue.length <= 1) return currentIndex;
    final remaining = <int>[];
    for (var i = 0; i < queue.length; i++) {
      if (i != currentIndex && !_history.contains(i)) remaining.add(i);
    }
    final candidates = remaining.isNotEmpty
        ? remaining
        : [for (var i = 0; i < queue.length; i++) if (i != currentIndex) i];
    candidates.shuffle();
    return candidates.first;
  }

  /// Never retry a failed queue position indefinitely, even if a timed
  /// session requests a repeat of its final song.
  static bool canAttemptSessionTarget(
    int? target, int queueLength, Set<int> attempted,
  ) => target != null &&
      target >= 0 &&
      target < queueLength &&
      !attempted.contains(target);

  Future<void> next({bool fromCompletion = false}) async {
    if (queue.isEmpty) return;
    _navigationRevision++;

    // During Spinning the session owns navigation. No shuffle, repeat or
    // implicit jumps to a later phase, including from headset/lock-screen.
    final sessionNext = onTrackCompleted;
    if (sessionNext != null) {
      final outgoingTrack = currentTrack;
      var target = sessionNext(currentIndex);
      // Preserve the session's exact next-track order and only crossfade
      // when playback is ongoing. A completed deck cannot overlap.
      final attempted = <int>{};
      final navigation = _navigationRevision;
      while (target != null &&
          canAttemptSessionTarget(target, queue.length, attempted)) {
        attempted.add(target);
        currentIndex = target;
        try {
          await _loadAndStart(
            // After a failed transition, use a direct load rather than
            // starting another overlap from a potentially invalid deck.
            fading: attempted.length == 1 && !fromCompletion && audio.playing,
            outgoingTrack: outgoingTrack,
          );
          _publishQueue();
          return;
        } catch (_) {
          if (navigation != _navigationRevision) return;
          // Try the immediate successor, but never retry a failed position.
          target = sessionNext(currentIndex);
        }
      }
      if (attempted.isNotEmpty && navigation == _navigationRevision) {
        await pause();
        _publishQueue();
        _publishError(
          StateError('Kein weiterer abspielbarer Session-Titel verfügbar.'),
          fallback: 'Session-Titel konnte nicht geladen werden.',
        );
      }
      return;
    }

    if (loopMode == LoopMode.one && fromCompletion) {
      await audio.seek(Duration.zero);
      _startPlayback();
      return;
    }
    final outgoingTrack = currentTrack;
    if (shuffle && currentIndex >= 0) _history.add(currentIndex);
    if (shuffle && queue.length > 1) {
      currentIndex = _nextShuffleIndex();
    } else if (currentIndex < queue.length - 1) {
      currentIndex++;
    } else if (loopMode == LoopMode.all) {
      currentIndex = 0;
    } else {
      _history.clear();
      await audio.pause();
      await audio.seek(Duration.zero);
      return;
    }
    await _loadAndStart(
      fading: !fromCompletion && audio.playing,
      outgoingTrack: outgoingTrack,
    );
    _publishQueue();
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    _navigationRevision++;
    if (audio.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }

    final outgoingTrack = currentTrack;
    if (onTrackCompleted != null) {
      if (currentIndex <= 0) {
        await seek(Duration.zero);
        return;
      }
      currentIndex--;
    } else if (shuffle && _history.isNotEmpty) {
      currentIndex = _history.removeLast();
    } else if (currentIndex > 0) {
      currentIndex--;
    } else if (loopMode == LoopMode.all) {
      currentIndex = queue.length - 1;
    } else {
      await seek(Duration.zero);
      return;
    }

    await _loadAndStart(
      fading: audio.playing,
      outgoingTrack: outgoingTrack,
    );
    _publishQueue();
  }

  Future<void> toggleShuffle() async {
    if (onTrackCompleted != null) return;
    shuffle = !shuffle;
    if (!shuffle) _history.clear();
    await audio.setShuffleModeEnabled(false);
    await _settings.setShuffle(shuffle);
    _publishQueue();
  }

  Future<void> toggleRepeat() async {
    if (onTrackCompleted != null) return;
    loopMode = switch (loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await audio.setLoopMode(LoopMode.off);
    final persistedMode = switch (loopMode) {
      LoopMode.all => 1,
      LoopMode.one => 2,
      _ => 0,
    };
    await _settings.setRepeatMode(persistedMode);
    _publishQueue();
  }

  Future<void> dispose() async {
    await _resetFade();
    _completionInProgress = true;
    await _stateSub.cancel();
    await _positionSub.cancel();
    await _durationSub.cancel();
    await _playerStateController.close();
    await _positionController.close();
    await _durationController.close();
    await _trackController.close();
    await _queueController.close();
    await _errorController.close();
    await _deckA.dispose();
    await _deckB.dispose();
  }
}
