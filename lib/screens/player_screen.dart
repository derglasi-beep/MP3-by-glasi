import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../models/track.dart';
import '../services/export_file_service.dart';
import '../services/audio_player_service.dart';
import '../services/android_music_library_service.dart';
import '../services/bpm_service.dart';
import '../services/bpm_cache.dart';
import '../services/online_bpm_service.dart';
import '../services/online_artwork_service.dart';
import '../services/bpm_fusion_service.dart';
import '../services/heart_rate_sensor_service.dart';
import '../services/library_duplicate_filter.dart';
import '../services/library_service.dart';
import '../services/music_scanner.dart';
import '../services/windows_audio_files.dart';
import '../services/settings_service.dart';
import '../services/spinning_playlist_service.dart';
import '../services/spinning_session_controller.dart';
import '../services/spinning_transfer_service.dart';
import '../widgets/bpm_badge.dart';
import '../widgets/glasi_visualizer.dart';
import 'playlists_screen.dart';
import 'queue_screen.dart';
import 'now_playing_screen.dart';
import 'lyrics_screen.dart';
import 'spinning_screen.dart';
import 'spinning_live_screen.dart';
import 'album_screen.dart';
import 'artist_screen.dart';

enum _SortMode { title, artist, album, bpm, year }

class PlayerScreen extends StatefulWidget {
  final AudioPlayerService player;
  final ValueChanged<bool>? onLibraryVisibilityChanged;
  final List<String> startupFiles;
  final Stream<List<String>>? incomingFiles;

  const PlayerScreen({
    super.key,
    required this.player,
    this.onLibraryVisibilityChanged,
    this.startupFiles = const [],
    this.incomingFiles,
  });
  @override State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  final scanner = MusicScanner();
  final androidMusicLibrary = AndroidMusicLibraryService();
  final bpm = BpmService();
  final bpmCache = BpmCache();
  final onlineBpm = OnlineBpmService();
  final onlineArtwork = OnlineArtworkService();
  final bpmFusion = BpmFusionService();
  final library = LibraryService();
  final settings = SettingsService();
  List<Track> tracks = [];
  final Map<String, int> _trackIndexById = <String, int>{};
  List<Track>? _visibleCache;
  String? _visibleCacheKey;
  // Avoid regrouping the library on unrelated player/UI updates.
  List<Track>? _albumGroupsSource;
  List<List<Track>>? _albumGroupsCache;
  List<Track>? _artistGroupsSource;
  List<List<Track>>? _artistGroupsCache;

  String search = '';
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _libraryScrollController = ScrollController();
  Timer? _searchDebounce;
  bool _showLibrary = false;
  int? bpmMin;
  int? bpmMax;
  bool analyzing = false;
  bool scanningMusic = false;
  int scanDone = 0;
  int scanTotal = 0;
  int analyzedCount = 0;
  int analysisTotal = 0;
  double volume = .8;
  _SortMode sortMode = _SortMode.title;
  bool sortAscending = true;
  String? onlineBpmTrackId;
  OnlineBpmResult? onlineBpmResult;
  BpmFusionResult? bpmFusionResult;
  late final StreamSubscription<String> _playerErrorSub;
  late final StreamSubscription<Track?> _playerTrackSub;
  late final StreamSubscription<PlayerState> _playerStateSub;
  Track? _pendingBpmAnalysis;
  Timer? _librarySaveTimer;
  late final Future<void> _libraryRestoreFuture;
  StreamSubscription<List<String>>? _incomingFilesSub;
  Future<void> _explorerAppendFuture = Future<void>.value();
  Timer? _backgroundUiRefreshTimer;
  Timer? _artworkMissSaveTimer;
  bool _backgroundUiDirty = false;
  bool _libraryScrolling = false;
  bool _libraryFastJump = false;
  Timer? _libraryFastJumpTimer;
  bool _artworkWorkerRunning = false;
  final Set<String> _artworkLoads = <String>{};
  final Set<String> _artworkMisses = <String>{};
  final Set<String> _spinningTrackIds = <String>{};
  final Map<String, Set<SpinningPhase>> _spinningPhases = {};
  SpinningPlan? _spinningPlan;
  final Map<String, int> _spinningPlanningLimits = <String, int>{};
  SpinningSessionController? _spinningSession;
  final HeartRateSensorService _heartRateSensor = HeartRateSensorService();
  static const int _maxArtworkInMemory = 80;
  final List<String> _artworkLru = <String>[];
  bool _backgroundBpmWorkerRunning = false;
  bool _backgroundOnlineBpmWorkerRunning = false;
  int _backgroundBpmDone = 0;
  int _backgroundBpmTotal = 0;
  int _backgroundBpmExisting = 0;
  int _backgroundBpmCached = 0;
  int _backgroundBpmNew = 0;
  int _backgroundArtworkDone = 0;
  int _backgroundArtworkTotal = 0;
  int _backgroundArtworkCached = 0;
  int _backgroundArtworkNew = 0;
  int _backgroundArtworkMissSkipped = 0;
  bool _suppressAutomaticBpm = false;

  void _setSpinningSession(SpinningSessionController? session) {
    final previous = _spinningSession;
    _spinningSession = session;
    if (previous != null && !identical(previous, session)) {
      unawaited(previous.dispose());
    }
    if (mounted) setState(() {});
  }

  Future<void> _openSpinning() async {
    final active = _spinningSession;
    if (active != null && !active.ended) {
      final returnToPlanning = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => SpinningLiveScreen(
            session: active,
            onSessionEnded: () => _setSpinningSession(null),
          ),
        ),
      );
      if (!mounted) return;
      if (returnToPlanning == true) {
        final persistedSpinningIds = await library.loadSpinningTrackIds();
        _spinningTrackIds
          ..clear()
          ..addAll(persistedSpinningIds);
        if (!mounted) return;

        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => SpinningScreen(
              player: widget.player,
              tracks: tracks,
              spinningTrackIds: _spinningTrackIds,
              initialPlan: _spinningPlan,
              planningHeartRateLimits: _spinningPlanningLimits,
              onPlanChanged: (plan) => _spinningPlan = plan,
              onSessionChanged: _setSpinningSession,
              heartRateSensor: _heartRateSensor,
            ),
          ),
        );
      }
      if (mounted) setState(() {});
      return;
    }

    final persistedSpinningIds = await library.loadSpinningTrackIds();
    _spinningTrackIds
      ..clear()
      ..addAll(persistedSpinningIds);
    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SpinningScreen(
          player: widget.player,
          tracks: tracks,
          spinningTrackIds: _spinningTrackIds,
          initialPlan: _spinningPlan,
          planningHeartRateLimits: _spinningPlanningLimits,
          onPlanChanged: (plan) => _spinningPlan = plan,
          onSessionChanged: _setSpinningSession,
          heartRateSensor: _heartRateSensor,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      // Apply the current text even after replacing an earlier search.
      final currentQuery = _searchController.text;
      if (search == currentQuery) return;
      setState(() {
        search = currentQuery;
        _invalidateVisibleCache();
      });
      _resetLibraryScrollAfterSearch();
    });
  }

  void _resetLibraryScrollAfterSearch() {
    // An old scroll offset can hide all results of the next search.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_libraryScrollController.hasClients) return;
      _libraryScrollController.jumpTo(0);
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    if (search.isNotEmpty) {
      setState(() {
        search = '';
        _invalidateVisibleCache();
      });
    }
    _resetLibraryScrollAfterSearch();
  }

  void _finishLibraryFastJump() {
    _libraryFastJumpTimer?.cancel();
    _libraryFastJumpTimer = Timer(const Duration(milliseconds: 180), () {
      _libraryFastJumpTimer = null;
      if (!mounted) return;
      _libraryFastJump = false;
      setState(() {});
    });
  }

  void _jumpOrAnimateLibraryTo(double target) {
    if (!_libraryScrollController.hasClients) return;

    final position = _libraryScrollController.position;
    final clamped = target.clamp(0.0, position.maxScrollExtent);
    final distance = (position.pixels - clamped).abs();

    if (distance > 1200) {
      _libraryFastJumpTimer?.cancel();
      _libraryFastJump = true;
      _libraryScrolling = true;
      _backgroundUiRefreshTimer?.cancel();
      _backgroundUiRefreshTimer = null;

      _libraryScrollController.jumpTo(clamped);

      _libraryScrolling = false;
      _finishLibraryFastJump();
      return;
    }

    _libraryScrollController.animateTo(
      clamped,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _scrollLibraryToTop() {
    _jumpOrAnimateLibraryTo(0);
  }

  void _scrollToCurrentTrack(
    List<Track> visibleTracks, {
    List<List<Track>>? groups,
  }) {
    final current = widget.player.currentTrack;
    if (current == null || !_libraryScrollController.hasClients) return;

    final index = groups == null
        ? visibleTracks.indexWhere((track) => track.id == current.id)
        : groups.indexWhere((group) =>
            group.any((track) => track.id == current.id));
    if (index < 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Der aktuelle Titel ist durch Suche oder Filter ausgeblendet.',
            ),
          ),
        );
      return;
    }

    final tileExtent = groups == null ? 72.0 : 80.0;
    final position = _libraryScrollController.position;
    final centeredTarget =
        (index * tileExtent) - ((position.viewportDimension - tileExtent) / 2);
    _jumpOrAnimateLibraryTo(centeredTarget);
  }

  void _rebuildTrackIndex() {
    _trackIndexById
      ..clear()
      ..addEntries(
        tracks.asMap().entries.map(
          (entry) => MapEntry(entry.value.id, entry.key),
        ),
      );
  }

  void _invalidateGroupCaches() {
    _albumGroupsSource = null;
    _albumGroupsCache = null;
    _artistGroupsSource = null;
    _artistGroupsCache = null;
  }

  void _invalidateVisibleCache() {
    _visibleCache = null;
    _visibleCacheKey = null;
    _invalidateGroupCaches();
  }

  int _trackIndex(String id) => _trackIndexById[id] ?? -1;

  String _albumArtworkKey(Track track) {
    final album = track.album.trim().toLowerCase();
    if (album.isEmpty || album == 'unbekannt' || album == 'unknown') {
      return 'track:${track.id}';
    }

    // Album title + year alone collides for common names such as
    // "Greatest Hits". The containing folder separates unrelated albums
    // while still allowing compilations with multiple artists to share art.
    final normalizedPath = track.path.replaceAll('\\', '/');
    final slash = normalizedPath.lastIndexOf('/');
    final folder = slash > 0
        ? normalizedPath.substring(0, slash).toLowerCase()
        : '';
    return 'album:$album|${track.year ?? 0}|$folder';
  }

  String _legacyAlbumArtworkKey(Track track) {
    final album = track.album.trim().toLowerCase();
    if (album.isEmpty || album == 'unbekannt' || album == 'unknown') {
      return 'track:${track.id}';
    }
    return 'album:$album|${track.year ?? 0}';
  }

  Future<Uint8List?> _loadAlbumArtworkWithMigration(Track track) async {
    final albumKey = _albumArtworkKey(track);
    var artwork = await library.loadAlbumArtwork(albumKey);
    if (artwork != null && artwork.isNotEmpty) return artwork;

    final legacyKey = _legacyAlbumArtworkKey(track);
    if (legacyKey == albumKey) return null;

    artwork = await library.loadAlbumArtwork(legacyKey);
    if (artwork != null && artwork.isNotEmpty) {
      await library.saveAlbumArtwork(albumKey, artwork);
      return artwork;
    }
    return null;
  }

  void _touchArtworkInMemory(String id) {
    _artworkLru.remove(id);
    _artworkLru.add(id);

    while (_artworkLru.length > _maxArtworkInMemory) {
      final evictId = _artworkLru.removeAt(0);
      if (widget.player.currentTrack?.id == evictId) {
        _artworkLru.add(evictId);
        if (_artworkLru.length <= _maxArtworkInMemory + 1) break;
        continue;
      }

      final index = _trackIndex(evictId);
      if (index < 0) continue;
      final track = tracks[index];
      if (track.artwork == null || track.artwork!.isEmpty) continue;

      final cleared = track.copyWith(clearArtwork: true);
      tracks[index] = cleared;
      _invalidateGroupCaches();

      if (_visibleCache != null) {
        final visibleIndex =
            _visibleCache!.indexWhere((item) => item.id == evictId);
        if (visibleIndex >= 0) {
          _visibleCache![visibleIndex] = cleared;
        }
      }
    }
  }

  void _loadVisibleArtwork(Track track) {
    if (track.artwork != null && track.artwork!.isNotEmpty) {
      _touchArtworkInMemory(track.id);
      return;
    }

    // Fast scrolling through a large library can otherwise enqueue dozens of
    // disk/cache reads for rows that are visible only for a few milliseconds.
    if ((_libraryScrolling || _libraryFastJump) &&
        widget.player.currentTrack?.id != track.id) {
      return;
    }

    unawaited(_loadArtworkForVisibleTrack(track));
  }

  Future<void> _loadArtworkForVisibleTrack(Track track) async {
    if (_artworkLoads.contains(track.id)) return;

    final index = _trackIndex(track.id);
    if (index < 0) return;
    final current = tracks[index];
    if (current.artwork != null && current.artwork!.isNotEmpty) return;

    _artworkLoads.add(track.id);
    try {
      Uint8List? artwork = await _loadAlbumArtworkWithMigration(current);
      artwork ??= await library.loadArtwork(current.id);

      if (!mounted || artwork == null || artwork.isEmpty) return;

      final freshIndex = _trackIndex(current.id);
      if (freshIndex < 0) return;

      final updated = tracks[freshIndex].copyWith(artwork: artwork);
      tracks[freshIndex] = updated;
      _invalidateGroupCaches();
      _touchArtworkInMemory(current.id);

      if (_visibleCache != null) {
        final visibleIndex =
            _visibleCache!.indexWhere((item) => item.id == current.id);
        if (visibleIndex >= 0) {
          _visibleCache![visibleIndex] = updated;
        }
      }

      if (widget.player.currentTrack?.id == current.id) {
        widget.player.updateTrack(updated);
      }

      // Visible artwork should appear immediately instead of waiting for the
      // throttled five-second background refresh.
      if (mounted) setState(() {});
    } finally {
      _artworkLoads.remove(track.id);
    }
  }

  void _scheduleArtworkMissSave() {
    _artworkMissSaveTimer?.cancel();
    _artworkMissSaveTimer = Timer(const Duration(seconds: 3), () {
      _artworkMissSaveTimer = null;
      unawaited(library.saveArtworkMisses(Set<String>.from(_artworkMisses)));
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    var searchWasEmpty = true;
    _searchController.addListener(() {
      if (!mounted) return;
      final isEmpty = _searchController.text.isEmpty;
      if (isEmpty != searchWasEmpty) {
        searchWasEmpty = isEmpty;
        setState(() {});
      }
      // Applies to keyboard input, replacement, and subsequent searches.
      _onSearchChanged();
    });
    _playerErrorSub = widget.player.errorStream.listen(_showPlayerError);
    _playerTrackSub = widget.player.currentTrackStream.listen(_onCurrentTrackChanged);
    _playerStateSub = widget.player.playerStateStream.listen((state) {
      if (state.playing) {
        unawaited(bpm.cancelActive());
      } else if (tracks.isNotEmpty) {
        if (!_suppressAutomaticBpm) {
          unawaited(_analyzeBpmInBackground());
        }
        unawaited(_loadArtworkInBackground());
      }
    });
    _libraryRestoreFuture = _initializePlaybackAndLibrary();
    _incomingFilesSub = widget.incomingFiles?.listen((files) {
      // Serialize concurrent Explorer launches; preserve their order.
      _explorerAppendFuture = _explorerAppendFuture.then((_) => _appendExplorerFiles(files));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(bpm.cancelActive());
      return;
    }

    if (tracks.isEmpty) return;

    // Background work is allowed while the app stays alive. Playback still
    // always wins: the BPM worker stops as soon as audio starts.
    unawaited(_loadArtworkInBackground());
    if (!widget.player.audio.playing && !_suppressAutomaticBpm) {
      unawaited(_analyzeBpmInBackground());
    }
  }

  void _onCurrentTrackChanged(Track? track) {
    if (track == null) return;

    // The currently playing track always gets artwork priority, regardless
    // of whether playback was started from the library, queue, notification,
    // lock screen or automatic next-track handling.
    unawaited(() async {
      await _loadArtworkForVisibleTrack(track);
      final currentIndex = _trackIndex(track.id);
      if (currentIndex < 0) return;
      final current = tracks[currentIndex];
      if (current.artwork == null || current.artwork!.isEmpty) {
        await _ensureArtwork(
          current,
          allowMetadataRead: true,
          allowOnlineLookup: true,
        );
      }
    }());
    // BPM analysis is intentionally not started from a playback change.
    // FFmpeg competes with the Android audio pipeline and can flood the
    // platform channel on large libraries. Missing BPM is handled by the
    // background worker while playback is idle, or manually via the BPM button.
  }

  void _showPlayerError(String message) {
    if (!mounted) return;
    final text = message.trim().isEmpty
        ? 'Wiedergabe konnte nicht gestartet werden.'
        : message.trim();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Row(
            children: [
              const Icon(Icons.info_outline, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          action: SnackBarAction(
            label: 'OK',
            onPressed: () => ScaffoldMessenger.of(context).hideCurrentSnackBar(),
          ),
        ),
      );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _librarySaveTimer?.cancel();
    _backgroundUiRefreshTimer?.cancel();
    _artworkMissSaveTimer?.cancel();
    _libraryFastJumpTimer?.cancel();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _libraryScrollController.dispose();
    if (_librarySaveTimer != null) {
      unawaited(library.saveTrackMetadata(List<Track>.from(tracks)));
    }
    if (_artworkMissSaveTimer != null) {
      unawaited(library.saveArtworkMisses(Set<String>.from(_artworkMisses)));
    }
    _incomingFilesSub?.cancel();
    _playerErrorSub.cancel();
    _playerTrackSub.cancel();
    _playerStateSub.cancel();
    onlineBpm.dispose();
    onlineArtwork.dispose();
    final spinningSession = _spinningSession;
    if (spinningSession != null) {
      unawaited(spinningSession.dispose());
    }
    unawaited(_heartRateSensor.dispose());
    super.dispose();
  }

  Future<void> _initializePlaybackAndLibrary() async {
    if (!Platform.isWindows || widget.startupFiles.isEmpty) {
      await _restoreLibrary();
      return;
    }
    // Explorer playback must not wait for a potentially huge NAS library.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final opened = await _openStartupFiles();
    if (!mounted) return;
    await _restoreLibrary(restorePlaybackQueue: !opened);
  }

  Future<void> _restoreLibrary({bool restorePlaybackQueue = true}) async {
    await _reloadSpinningPhases();
    final results = await Future.wait([
      library.loadTracks(),
      library.loadArtworkMisses(),
      library.loadSpinningTrackIds(),
    ]);
    final saved = results[0] as List<Track>;
    final artworkMisses = results[1] as Set<String>;
    final spinningTrackIds = results[2] as Set<String>;
    if (!mounted || saved.isEmpty) return;
    _artworkMisses
      ..clear()
      ..addAll(artworkMisses);
    _spinningTrackIds
      ..clear()
      ..addAll(spinningTrackIds);

    // Android tracks are restored from our persisted MediaStore snapshot.
    // File.exists() is not a reliable validity check for scoped-storage
    // media paths and previously caused a valid library to be emptied
    // after restarting the app.
    if (Platform.isAndroid) {
      setState(() {
        tracks = saved;
        _artworkLru.clear();
        _rebuildTrackIndex();
        _invalidateVisibleCache();
      });
      final lastTrackId = await settings.lastTrackId;
      final lastIndex = lastTrackId == null ? -1 : _trackIndex(lastTrackId);
      debugPrint(
        '[Restore] letzter Track: id=${lastTrackId ?? 'null'} '
        'index=$lastIndex '
        'title=${lastIndex >= 0 ? tracks[lastIndex].title : 'nicht gefunden'}',
      );
      await widget.player.setQueue(
        tracks,
        startIndex: lastIndex >= 0 ? lastIndex : 0,
        load: false,
        preserveCurrent: false,
      );
      unawaited(_loadArtworkInBackground());
      unawaited(_analyzeBpmInBackground());
      return;
    }

    final valid = <Track>[];
    if (Platform.isWindows) {
      // Do not stat every file on startup. With 10k+ tracks this causes a
      // burst of filesystem/network requests and can make the app appear
      // frozen. Stale entries are handled when a user actually accesses them.
      valid.addAll(saved);
    } else {
      final checks = await Future.wait(
        saved.map((t) async {
          try {
            return MapEntry(t, await File(t.path).exists());
          } catch (_) {
            return MapEntry(t, false);
          }
        }),
      );
      valid.addAll([
        for (final check in checks)
          if (check.value) check.key,
      ]);
    }
    if (!mounted) return;

    setState(() {
      tracks = valid;
      _suppressAutomaticBpm = Platform.isWindows &&
          valid.any(
            (track) =>
                track.path.startsWith(r'\\') ||
                track.path.startsWith('//'),
          );
      _rebuildTrackIndex();
      _invalidateVisibleCache();
    });
    if (!Platform.isWindows && valid.length != saved.length) {
      await library.saveTracks(valid);
    }
    // A shell-opened track stays selected even if absent from the library.
    if (!restorePlaybackQueue) return;
    final lastTrackId = await settings.lastTrackId;
    final lastIndex = lastTrackId == null ? -1 : _trackIndex(lastTrackId);
    debugPrint(
      '[Restore] letzter Track: id=${lastTrackId ?? 'null'} '
      'index=$lastIndex '
      'title=${lastIndex >= 0 ? tracks[lastIndex].title : 'nicht gefunden'}',
    );
    await widget.player.setQueue(
      tracks,
      startIndex: lastIndex >= 0 ? lastIndex : 0,
      load: false,
      preserveCurrent: false,
    );
    if (!_suppressAutomaticBpm) {
      unawaited(_analyzeBpmInBackground());
    }
  }

  void _scheduleBackgroundUiRefresh() {
    if (!mounted) return;
    _backgroundUiDirty = true;
    if (_libraryScrolling) return;
    if (_backgroundUiRefreshTimer?.isActive ?? false) return;

    _backgroundUiRefreshTimer = Timer(const Duration(seconds: 5), () {
      _backgroundUiRefreshTimer = null;
      if (!mounted || _libraryScrolling || !_backgroundUiDirty) return;
      _backgroundUiDirty = false;
      setState(() {});
    });
  }

  bool _onLibraryScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _libraryScrolling = true;
      _backgroundUiRefreshTimer?.cancel();
      _backgroundUiRefreshTimer = null;
    } else if (notification is ScrollEndNotification) {
      _libraryScrolling = false;

      // Rebuild once after scrolling stops so only the rows that are actually
      // visible request their artwork.
      if (mounted) {
        setState(() {});
      }

      if (_backgroundUiDirty) {
        _backgroundUiRefreshTimer?.cancel();
        _backgroundUiRefreshTimer = Timer(
          const Duration(milliseconds: 500),
          () {
            _backgroundUiRefreshTimer = null;
            if (!mounted || _libraryScrolling || !_backgroundUiDirty) return;
            _backgroundUiDirty = false;
            setState(() {});
          },
        );
      }
    }
    return false;
  }

  Future<void> _analyzeBpmInBackground() async {
    if (_suppressAutomaticBpm ||
        _backgroundBpmWorkerRunning ||
        tracks.isEmpty ||
        widget.player.audio.playing) {
      return;
    }
    _backgroundBpmWorkerRunning = true;
    _backgroundBpmDone = 0;
    _backgroundBpmExisting = 0;
    _backgroundBpmCached = 0;
    _backgroundBpmNew = 0;
    var pendingLibraryChanges = 0;

    try {
      await Future<void>.delayed(const Duration(seconds: 2));

      final cache = await bpmCache.snapshot();
      final failures = await bpmCache.loadFailures();
      final pending = <Track>[];

      // Fast preparation pass: existing library BPM and cache hits never enter
      // the expensive FFmpeg queue.
      for (final snapshot in List<Track>.from(tracks)) {
        final index = _trackIndex(snapshot.id);
        if (index < 0) continue;
        final current = tracks[index];

        if (current.bpm != null && current.bpm! > 0) {
          _backgroundBpmExisting++;
          continue;
        }

        final cached = cache[current.path];
        if (cached != null && cached.bpm > 0) {
          tracks[index] = current.copyWith(
            bpm: cached.bpm,
            bpmConfidence: cached.confidence,
          );
          _backgroundBpmCached++;
          pendingLibraryChanges++;
          continue;
        }

        if (failures.contains(current.path)) {
          continue;
        }

        pending.add(current);
      }

      _backgroundBpmTotal = pending.length;
      if (pendingLibraryChanges > 0) {
        await library.saveTrackMetadata(List<Track>.from(tracks));
        pendingLibraryChanges = 0;
        _invalidateVisibleCache();
        _scheduleBackgroundUiRefresh();
      }

      for (final snapshot in pending) {
        if (!mounted) return;

        try {
          while (mounted &&
              (analyzing || widget.player.audio.playing)) {
            if (widget.player.audio.playing) {
              await bpm.cancelActive();
            }
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          if (!mounted) return;

          final index = _trackIndex(snapshot.id);
          if (index < 0) continue;
          final current = tracks[index];

          if (current.bpm != null && current.bpm! > 0) continue;

          if (widget.player.currentTrack?.id == current.id) {
            await Future<void>.delayed(const Duration(seconds: 1));
            continue;
          }

          if (widget.player.audio.playing) continue;

          final result = await bpm.analyzeFileResult(current.path);
          if (!mounted) return;
          if (!_canApplyAutomaticBpm(current, onlyMissing: true)) continue;

          if (result != null && result.bpm > 0) {
            failures.remove(current.path);
            _backgroundBpmNew++;
            await bpmCache.putDeferred(
              current.path,
              result.bpm,
              confidence: result.confidence,
            );

            final freshIndex = _trackIndex(current.id);
            if (freshIndex >= 0 && _canApplyAutomaticBpm(current, onlyMissing: true)) {
              final updated = tracks[freshIndex].copyWith(
                bpm: result.bpm,
                bpmConfidence: result.confidence,
              );
              tracks[freshIndex] = updated;
              if (widget.player.currentTrack?.id == current.id) {
                widget.player.updateTrack(updated);
              }
              _invalidateVisibleCache();
              _scheduleBackgroundUiRefresh();
            }

            pendingLibraryChanges++;
            if (pendingLibraryChanges >= 20) {
              await library.saveTrackMetadata(List<Track>.from(tracks));
              pendingLibraryChanges = 0;
            }
          } else if (!widget.player.audio.playing) {
            failures.add(current.path);
          } else {
            debugPrint(
              '[BPM] Analyse abgebrochen, kein Fehlercache: '
              '${current.artist} - ${current.title}',
            );
          }

          await Future<void>.delayed(const Duration(milliseconds: 350));
        } catch (error) {
          if (!widget.player.audio.playing) {
            failures.add(snapshot.path);
          }
          debugPrint(
            '[BPM] Hintergrundanalyse überspringt '
            '"${snapshot.artist} - ${snapshot.title}": $error',
          );
        } finally {
          _backgroundBpmDone++;
          _scheduleBackgroundUiRefresh();
        }
      }

      await bpmCache.saveFailures(failures);
    } finally {
      _backgroundBpmWorkerRunning = false;
      try {
        await bpmCache.flush();
        if (pendingLibraryChanges > 0) {
          await library.saveTrackMetadata(List<Track>.from(tracks));
        }
      } catch (_) {
        // Persistence can be retried later; never leave the worker locked.
      }
      _scheduleBackgroundUiRefresh();
    }

    if (mounted) {
      unawaited(_verifyBpmOnlineInBackground());
    }
  }

  Future<void> _verifyBpmOnlineInBackground() async {
    if (_backgroundOnlineBpmWorkerRunning ||
        tracks.isEmpty ||
        widget.player.audio.playing ||
        !await settings.onlineMetadataEnabled) {
      return;
    }
    if (!mounted || _backgroundOnlineBpmWorkerRunning) return;

    final pending = <Track>[];
    for (final track in tracks) {
      final artist = track.artist.trim().toLowerCase();
      if (track.bpm != null && track.bpm! > 0) continue;
      if (artist.isEmpty || artist == 'unbekannt' || artist == 'unknown') {
        continue;
      }
      pending.add(track);
    }

    if (pending.isEmpty) return;

    _backgroundOnlineBpmWorkerRunning = true;
    var pendingOnlineLibraryChanges = 0;

    try {
      await Future<void>.delayed(const Duration(seconds: 3));

      for (final snapshot in pending) {
        if (!mounted || widget.player.audio.playing) return;

        try {
          while (mounted && (analyzing || _backgroundBpmWorkerRunning)) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          if (!mounted) return;

          final index = _trackIndex(snapshot.id);
          if (index < 0) continue;
          final current = tracks[index];

          // A BPM may have been filled while this pass was waiting.
          if (current.bpm != null && current.bpm! > 0) continue;

          final online = await onlineBpm.lookup(
            title: current.title,
            artist: current.artist,
            duration: current.duration,
          );
          if (!mounted) return;
          if (!_canApplyAutomaticBpm(current, onlyMissing: true)) continue;

          if (online != null && online.bpm > 0) {
            final freshIndex = _trackIndex(current.id);
            if (freshIndex >= 0 && _canApplyAutomaticBpm(current, onlyMissing: true)) {
              final updated = tracks[freshIndex].copyWith(
                bpm: online.bpm,
                bpmConfidence: online.matchScore,
              );
              tracks[freshIndex] = updated;
              if (widget.player.currentTrack?.id == current.id) {
                widget.player.updateTrack(updated);
              }
              _invalidateVisibleCache();
              _scheduleBackgroundUiRefresh();
            }

            pendingOnlineLibraryChanges++;
            if (pendingOnlineLibraryChanges >= 20) {
              await library.saveTrackMetadata(List<Track>.from(tracks));
              pendingOnlineLibraryChanges = 0;
            }
          }

          await Future<void>.delayed(const Duration(milliseconds: 500));
        } catch (error) {
          debugPrint(
            '[BPM] Online-Prüfung überspringt '
            '"${snapshot.artist} - ${snapshot.title}": $error',
          );
        }
      }
    } finally {
      _backgroundOnlineBpmWorkerRunning = false;
      try {
        if (pendingOnlineLibraryChanges > 0) {
          await library.saveTrackMetadata(List<Track>.from(tracks));
        }
      } catch (_) {
        // A transient storage error must not permanently block verification.
      }
      _scheduleBackgroundUiRefresh();
    }
  }

  Future<void> _loadArtworkInBackground() async {
    if (!Platform.isAndroid ||
        _artworkWorkerRunning ||
        tracks.isEmpty) {
      return;
    }
    _artworkWorkerRunning = true;
    _backgroundArtworkDone = 0;
    _backgroundArtworkCached = 0;
    _backgroundArtworkNew = 0;
    _backgroundArtworkMissSkipped = 0;

    try {
      await Future<void>.delayed(const Duration(seconds: 2));

      // One representative track per album is enough. Existing album covers
      // and known misses are removed before the real worker starts.
      final representatives = <String, Track>{};
      for (final track in tracks) {
        representatives.putIfAbsent(_albumArtworkKey(track), () => track);
      }

      final pending = <Track>[];
      for (final entry in representatives.entries) {
        if (!mounted) return;
        final albumKey = entry.key;
        final track = entry.value;

        final migratedArtwork =
            await _loadAlbumArtworkWithMigration(track);
        if (migratedArtwork != null && migratedArtwork.isNotEmpty) {
          _backgroundArtworkCached++;
          continue;
        }

        if (_artworkMisses.contains(albumKey)) {
          _backgroundArtworkMissSkipped++;
          continue;
        }

        // Migrate one old per-track cache entry into the album cache.
        if (await library.hasArtwork(track.id)) {
          final legacyArtwork = await library.loadArtwork(track.id);
          if (legacyArtwork != null && legacyArtwork.isNotEmpty) {
            await library.saveAlbumArtwork(albumKey, legacyArtwork);
            _backgroundArtworkCached++;
            continue;
          }
        }

        pending.add(track);
      }

      _backgroundArtworkTotal = pending.length;
      _scheduleBackgroundUiRefresh();

      for (final track in pending) {
        if (!mounted) return;

        try {
          await _ensureArtwork(
            track,
            allowMetadataRead: true,
            allowOnlineLookup: true,
          );

          if (await library.hasAlbumArtwork(_albumArtworkKey(track))) {
            _backgroundArtworkNew++;
          }
        } catch (error) {
          debugPrint(
            '[Artwork] Hintergrundlauf überspringt '
            '"${track.artist} - ${track.title}": $error',
          );
        } finally {
          _backgroundArtworkDone++;
          _scheduleBackgroundUiRefresh();
        }

        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    } finally {
      _artworkWorkerRunning = false;
      _scheduleBackgroundUiRefresh();
    }
  }

  Future<void> _ensureArtwork(
    Track track, {
    required bool allowMetadataRead,
    bool allowOnlineLookup = false,
  }) async {
    if (_artworkLoads.contains(track.id)) return;

    final index = _trackIndex(track.id);
    if (index < 0) return;
    final current = tracks[index];
    if (current.artwork != null && current.artwork!.isNotEmpty) return;

    _artworkLoads.add(track.id);
    final albumKey = _albumArtworkKey(track);
    try {
      var artwork = await _loadAlbumArtworkWithMigration(track);

      if (artwork == null || artwork.isEmpty) {
        artwork = await library.loadArtwork(track.id);
        if (artwork != null && artwork.isNotEmpty) {
          await library.saveAlbumArtwork(albumKey, artwork);
        }
      }

      if ((artwork == null || artwork.isEmpty) && allowMetadataRead) {
        artwork = await scanner.loadArtwork(track.path);
      }

      String? onlineSource;
      final onlineAllowed = allowOnlineLookup && await settings.onlineMetadataEnabled;
      if ((artwork == null || artwork.isEmpty) && onlineAllowed) {
        final online = await onlineArtwork.lookup(
          title: track.title,
          artist: track.artist,
          duration: track.duration,
        );
        if (online != null) {
          artwork = online.bytes;
          onlineSource = online.source;
        }
      }

      if (artwork != null && artwork.isNotEmpty) {
        await library.saveAlbumArtwork(albumKey, artwork);
        await library.saveArtwork(track.id, artwork);
        if (_artworkMisses.remove(albumKey)) {
          _scheduleArtworkMissSave();
        }
        if (widget.player.currentTrack?.id == track.id) {
          debugPrint(
            '[Artwork] Cover geladen für "${track.artist} - ${track.title}"'
            '${onlineSource == null ? ' (lokal/cache)' : ' von $onlineSource'}',
          );
        }
      } else {
        if (onlineAllowed && await settings.onlineMetadataEnabled && _artworkMisses.add(albumKey)) {
          _scheduleArtworkMissSave();
        }
        if (widget.player.currentTrack?.id == track.id) {
          debugPrint(
            '[Artwork] Kein Cover gefunden für '
            '"${track.artist} - ${track.title}"',
          );
        }
      }

      if (!mounted || artwork == null || artwork.isEmpty) return;

      final freshIndex = _trackIndex(track.id);
      if (freshIndex < 0) return;

      final updated = tracks[freshIndex].copyWith(artwork: artwork);
      tracks[freshIndex] = updated;
      _invalidateGroupCaches();
      _touchArtworkInMemory(track.id);
      if (_visibleCache != null) {
        final cachedIndex =
            _visibleCache!.indexWhere((item) => item.id == track.id);
        if (cachedIndex >= 0) {
          _visibleCache![cachedIndex] = updated;
        }
      }
      if (widget.player.currentTrack?.id == track.id) {
        widget.player.updateTrack(updated);
      }
      _scheduleBackgroundUiRefresh();
    } finally {
      _artworkLoads.remove(track.id);
    }
  }

  List<Track> get visible {
    final q = search.toLowerCase().trim();
    final cacheKey =
        '$q|$bpmMin|$bpmMax|${sortMode.name}|$sortAscending|${tracks.length}';
    if (_visibleCache != null && _visibleCacheKey == cacheKey) {
      return _visibleCache!;
    }

    final filtered = tracks.where((t) =>
      q.isEmpty ||
      t.title.toLowerCase().contains(q) ||
      t.artist.toLowerCase().contains(q) ||
      t.album.toLowerCase().contains(q),
    ).where((t) {
      final tempo = t.bpm;
      if (tempo == null) return bpmMin == null && bpmMax == null;
      return (bpmMin == null || tempo >= bpmMin!) &&
          (bpmMax == null || tempo <= bpmMax!);
    }).toList();

    // Hide only confident same-file duplicates in the library view.
    // The full library and playlists are not modified.
    final result = LibraryDuplicateFilter.visibleTracks(filtered);

    int compare(Track a, Track b) {
      switch (sortMode) {
        case _SortMode.artist: return _text(a.artist).compareTo(_text(b.artist));
        case _SortMode.album: return _text(a.album).compareTo(_text(b.album));
        case _SortMode.bpm: return (a.bpm ?? 0).compareTo(b.bpm ?? 0);
        case _SortMode.year: return (a.year ?? 0).compareTo(b.year ?? 0);
        case _SortMode.title: return _text(a.title).compareTo(_text(b.title));
      }
    }

    result.sort((a, b) {
      final primary = compare(a, b);
      if (primary != 0) return sortAscending ? primary : -primary;
      final fallback = _text(a.title).compareTo(_text(b.title));
      return sortAscending ? fallback : -fallback;
    });
    _visibleCache = result;
    _visibleCacheKey = cacheKey;
    return result;
  }

  // Group the filtered library by album, keeping unrelated folders apart.
  List<List<Track>> _albumGroups(List<Track> filtered) {
    if (identical(filtered, _albumGroupsSource) && _albumGroupsCache != null) {
      return _albumGroupsCache!;
    }
    final groups = <String, List<Track>>{};
    for (final track in filtered) {
      final album = track.album.trim().toLowerCase();
      final normalized = track.path.replaceAll('\\', '/');
      final slash = normalized.lastIndexOf('/');
      final folder = slash > 0 ? normalized.substring(0, slash).toLowerCase() : '';
      final key = album.isEmpty || album == 'unbekannt' || album == 'unknown'
          ? 'unknown:$folder'
          : _albumArtworkKey(track);
      groups.putIfAbsent(key, () => <Track>[]).add(track);
    }
    final result = groups.values.toList();
    result.sort((a, b) {
      final cmp = _text(a.first.album).compareTo(_text(b.first.album));
      if (cmp != 0) return sortAscending ? cmp : -cmp;
      final other = _text(a.first.artist).compareTo(_text(b.first.artist));
      return sortAscending ? other : -other;
    });
    _albumGroupsSource = filtered;
    _albumGroupsCache = result;
    return result;
  }

  // Sorting by artist shows artist folders rather than individual songs.
  // Keep grouping on the filtered list so library search and BPM filters
  // apply consistently to the artist -> album -> track hierarchy.
  List<List<Track>> _artistGroups(List<Track> filtered) {
    if (identical(filtered, _artistGroupsSource) && _artistGroupsCache != null) {
      return _artistGroupsCache!;
    }
    final groups = <String, List<Track>>{};
    for (final track in filtered) {
      final name = track.artist.trim().isEmpty
          ? 'Unbekannter Interpret'
          : track.artist.trim();
      groups.putIfAbsent(name.toLowerCase(), () => <Track>[]).add(track);
    }
    final result = groups.values.toList();
    result.sort((a, b) {
      final aName = a.first.artist.trim().isEmpty
          ? 'Unbekannter Interpret'
          : a.first.artist.trim();
      final bName = b.first.artist.trim().isEmpty
          ? 'Unbekannter Interpret'
          : b.first.artist.trim();
      final order = _text(aName).compareTo(_text(bName));
      return sortAscending ? order : -order;
    });
    _artistGroupsSource = filtered;
    _artistGroupsCache = result;
    return result;
  }

  List<List<Track>> get matchingArtists {
    final q = search.trim().toLowerCase();
    if (q.isEmpty) return const [];

    final groups = <String, List<Track>>{};
    for (final track in tracks) {
      final artist = track.artist.trim();
      if (artist.isEmpty || artist.toLowerCase() == 'unbekannt') continue;
      if (!artist.toLowerCase().contains(q)) continue;
      groups.putIfAbsent(artist.toLowerCase(), () => <Track>[]).add(track);
    }

    final result = groups.values.toList()
      ..sort((a, b) {
        final aa = a.first.artist.toLowerCase();
        final bb = b.first.artist.toLowerCase();
        final aExact = aa == q;
        final bExact = bb == q;
        if (aExact != bExact) return aExact ? -1 : 1;
        return aa.compareTo(bb);
      });
    return result;
  }

  List<List<Track>> get matchingAlbums {
    final q = search.trim().toLowerCase();
    if (q.isEmpty) return const [];

    final groups = <String, List<Track>>{};
    for (final track in tracks) {
      final album = track.album.trim();
      if (album.isEmpty || album.toLowerCase() == 'unbekannt') continue;
      if (!album.toLowerCase().contains(q)) continue;

      final key = '${track.artist.trim().toLowerCase()}|${album.toLowerCase()}';
      groups.putIfAbsent(key, () => <Track>[]).add(track);
    }

    final result = groups.values.toList()
      ..sort((a, b) {
        final aa = a.first.album.toLowerCase();
        final bb = b.first.album.toLowerCase();
        final aExact = aa == q;
        final bExact = bb == q;
        if (aExact != bExact) return aExact ? -1 : 1;
        final albumCompare = aa.compareTo(bb);
        if (albumCompare != 0) return albumCompare;
        return a.first.artist.toLowerCase().compareTo(
              b.first.artist.toLowerCase(),
            );
      });
    return result;
  }

  List<Track> _orderedAlbumTracks(List<Track> albumTracks) {
    final ordered = List<Track>.from(albumTracks);
    if (ordered.any((track) => track.trackNumber != null)) {
      ordered.sort((a, b) {
        final an = a.trackNumber;
        final bn = b.trackNumber;
        if (an == null && bn == null) return 0;
        if (an == null) return 1;
        if (bn == null) return -1;
        return an.compareTo(bn);
      });
    }
    return ordered;
  }

  Future<void> _playAlbum(List<Track> albumTracks) async {
    if (albumTracks.isEmpty) return;
    await widget.player.setQueue(
      _orderedAlbumTracks(albumTracks),
      startIndex: 0,
      preserveCurrent: false,
    );
    await widget.player.play();
    if (mounted) setState(() {});
  }

  Future<void> _queueAlbum(List<Track> albumTracks) async {
    if (albumTracks.isEmpty) return;
    await widget.player.addTracksToQueue(_orderedAlbumTracks(albumTracks));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '${albumTracks.length} Titel aus "${albumTracks.first.album}" zur Queue hinzugefügt.',
          ),
        ),
      );
  }

  String _text(String value) => value.trim().toLowerCase();

  String _bpmLabel(double? value) => value == null ? '—' : '${value.round()} BPM';

  String _tempoDelta(Track? current, Track next) {
    if (current?.bpm == null || next.bpm == null || current!.bpm! <= 0) return 'BPM n/a';
    final delta = ((next.bpm! - current.bpm!) / current.bpm!) * 100;
    final sign = delta > 0 ? '+' : '';
    return '$sign${delta.toStringAsFixed(1)}% Tempo';
  }

  String _sortLabel() => switch (sortMode) {
    _SortMode.title => 'Titel',
    _SortMode.artist => 'Interpret',
    _SortMode.album => 'Album',
    _SortMode.bpm => 'BPM',
    _SortMode.year => 'Jahr',
  };

  Future<bool> _openStartupFiles() async {
    try {
      final files = await WindowsAudioFiles.existingFromArguments(widget.startupFiles);
      if (!mounted) return false;
      if (files.isEmpty) {
        _showPlayerError('Die übergebene Audiodatei ist nicht erreichbar.');
        return false;
      }
      final selected = files.map(WindowsAudioFiles.provisionalTrack).toList();
      // Explicitly load the native audio source before requesting play.
      // Metadata and folder artwork remain independent of this operation.
      try {
        await widget.player.setQueue(
          selected, load: true, preserveCurrent: false, fromExplorer: true,
        );
        if (!mounted) return false;
        setState(() {});
        unawaited(widget.player.play().catchError((Object error, StackTrace stack) {
          debugPrint('[Explorer] Audio start failed: $error');
          if (mounted) _showPlayerError('Übergebener Titel konnte nicht abgespielt werden: $error');
        }));
      } catch (error) {
        debugPrint('[Explorer] Audio load failed: $error');
        if (mounted) _showPlayerError('Übergebener Titel konnte nicht geladen werden: $error');
      }
      if (!mounted) return false;
      unawaited(_hydrateStartupFiles(files));
      // Keep the Explorer selection even if opening the decoder failed.
      return widget.player.currentTrack?.id == selected.first.id;
    } catch (error) {
      debugPrint('[Explorer] Open failed: $error');
      if (mounted) _showPlayerError('Audiodatei konnte nicht geöffnet werden: $error');
      return false;
    }
  }

  Future<void> _appendExplorerFiles(List<String> arguments) async {
    try {
      // The first launch (or library restore) owns initial queue selection.
      try { await _libraryRestoreFuture; } catch (_) {}
      if (!mounted) return;
      final files = await WindowsAudioFiles.existingFromArguments(arguments);
      if (!mounted) return;
      if (files.isEmpty) {
        _showPlayerError('Die übergebene Audiodatei ist nicht erreichbar.');
        return;
      }
      // Never change the planned Spinning queue during a running session.
      if (widget.player.onTrackCompleted != null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Titel werden nach der Spinning-Session zur Queue hinzugefügt.'),
        ));
        while (mounted && widget.player.onTrackCompleted != null) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (!mounted) return;
      final selected = files.map(WindowsAudioFiles.provisionalTrack).toList();
      final wasEmpty = widget.player.queue.isEmpty;
      await widget.player.addTracksToQueue(selected, fromExplorer: true);
      if (!mounted) return;
      if (wasEmpty) unawaited(widget.player.play().catchError((Object error, StackTrace stack) {
        if (mounted) _showPlayerError('Titel konnte nicht abgespielt werden: $error');
      }));
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(selected.length == 1
            ? 'Zur Queue hinzugefügt: ${selected.first.title}'
            : '${selected.length} Titel zur Queue hinzugefügt'),
      ));
      unawaited(_hydrateStartupFiles(files));
    } catch (error) {
      if (mounted) _showPlayerError('Titel konnte nicht zur Queue hinzugefügt werden: $error');
    }
  }

  Future<void> _hydrateStartupFiles(List<File> files) async {
    try {
      final scanned = await scanner.scanFiles(files, loadArtwork: false,
          networkOptimized: true);
      if (!mounted) return;
      for (final track in scanned) {
        widget.player.updateTrack(track);
      }
      final current = widget.player.currentTrack;
      if (current == null || !scanned.any((track) => track.id == current.id)) return;
      final artwork = await scanner.loadArtwork(current.path);
      if (!mounted || artwork == null || artwork.isEmpty) return;
      final live = widget.player.currentTrack;
      if (live != null && live.id == current.id) {
        widget.player.updateTrack(live.copyWith(artwork: artwork));
      }
    } catch (error) {
      debugPrint('[Explorer] Metadata unavailable: $error');
    }
  }

  Future<void> addFiles() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowMultiple: true,
      allowedExtensions: ['mp3','flac','wav','m4a','mp4','ogg','opus','ape','aif','aiff'],
    );
    if (r == null) return;
    await _add(await scanner.scanFiles(
      r.files.where((f) => f.path != null).map((f) => File(f.path!)),
      knownTracks: {for (final track in tracks) track.path: track},
    ));
  }

  Future<void> addFolder() async {
    if (Platform.isAndroid) {
      if (scanningMusic) return;
      // Do not race a fresh MediaStore scan against persisted BPM restoration.
      await _libraryRestoreFuture;
      if (!mounted) return;
      setState(() {
        scanningMusic = true;
        scanDone = 0;
        scanTotal = 0;
      });
      try {
        final found = await androidMusicLibrary.getMusicTracks().timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'Android-Musikbibliothek antwortet nicht.',
          ),
        );
        if (found.isEmpty) {
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                behavior: SnackBarBehavior.floating,
                content: Text('Keine Musikdateien in der Android-Medienbibliothek gefunden.'),
              ),
            );
          return;
        }
        if (mounted) {
          setState(() {
            scanDone = found.length;
            scanTotal = found.length;
          });
        }
        final removed = await _replaceAndroidLibrary(found);
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                behavior: SnackBarBehavior.floating,
                content: Text(
                  removed == 0
                      ? '${found.length} Musikdateien synchronisiert.'
                      : '${found.length} Musikdateien synchronisiert · '
                          '$removed entfernte Einträge bereinigt.',
                ),
              ),
            );
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(
                e.toString().replaceFirst('Exception: ', ''),
              ),
            ),
          );
      } finally {
        if (mounted) {
          setState(() {
            scanningMusic = false;
            scanDone = 0;
            scanTotal = 0;
          });
        }
      }
      return;
    }

    if (scanningMusic) return;
    try {
      final p = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Musikordner auswählen',
      );
      if (p == null) return;

      setState(() {
        scanningMusic = true;
        scanDone = 0;
        scanTotal = 0;
      });

      final isWindowsNetworkPath = Platform.isWindows &&
          (p.startsWith(r'\\') || p.startsWith('//'));
      if (isWindowsNetworkPath) {
        _suppressAutomaticBpm = true;
      }

      // Reuse cached metadata for files already in the library. Remote
      // folders are expensive to probe repeatedly; only new paths need a
      // fresh audio metadata read.
      final knownTracks = <String, Track>{
        for (final track in tracks) track.path: track,
      };
      final progressClock = Stopwatch()..start();
      var lastProgressUpdateMs = -200;
      void reportScanProgress(int done, int total) {
        if (!mounted) return;
        final now = progressClock.elapsedMilliseconds;
        if (total > 0 && done < total &&
            now - lastProgressUpdateMs < 150) {
          return;
        }
        lastProgressUpdateMs = now;
        setState(() {
          scanDone = done;
          scanTotal = total;
        });
      }

      final found = await scanner.scanDirectory(
        p,
        loadArtwork: !Platform.isWindows,
        knownTracks: knownTracks,
        onDiscoveryProgress: (count) => reportScanProgress(count, 0),
        onMetadataProgress: reportScanProgress,
      );

      if (found.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(
                'In diesem Ordner wurden keine unterstützten Musikdateien gefunden.',
              ),
            ),
          );
        return;
      }

      await _add(found, startBackgroundBpm: !isWindowsNetworkPath);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              isWindowsNetworkPath
                  ? '${found.length} Titel aus dem Netzwerkordner eingelesen. '
                      'BPM-Hintergrundanalyse bleibt zum Schutz der Performance pausiert.'
                  : '${found.length} Titel eingelesen.',
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Ordner konnte nicht eingelesen werden: '
              '${e.toString().replaceFirst('FileSystemException: ', '').replaceFirst('Exception: ', '')}',
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          scanningMusic = false;
          scanDone = 0;
          scanTotal = 0;
        });
      }
    }
  }

  Future<void> _cleanLibrary() async {
    if (tracks.isEmpty || scanningMusic || Platform.isAndroid) return;

    setState(() {
      scanningMusic = true;
      scanDone = 0;
      scanTotal = tracks.length;
    });

    final removedIds = <String>{};
    var skippedNetwork = 0;

    try {
      const batchSize = 128;
      final snapshot = List<Track>.from(tracks);

      for (var start = 0; start < snapshot.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, snapshot.length);
        final batch = snapshot.sublist(start, end);

        final results = await Future.wait(
          batch.map((track) async {
            final isWindowsNetworkPath = Platform.isWindows &&
                (track.path.startsWith(r'\\') || track.path.startsWith('//'));

            // Network shares may be temporarily offline. Never treat that as
            // proof that a library entry is stale.
            if (isWindowsNetworkPath) {
              return (track: track, exists: true, skippedNetwork: true);
            }

            try {
              return (
                track: track,
                exists: await File(track.path).exists(),
                skippedNetwork: false,
              );
            } catch (_) {
              return (track: track, exists: false, skippedNetwork: false);
            }
          }),
        );

        for (final result in results) {
          if (result.skippedNetwork) skippedNetwork++;
          if (!result.exists) {
            removedIds.add(result.track.id);
          }
        }

        if (!mounted) return;
        setState(() => scanDone = end);
        await Future<void>.delayed(Duration.zero);
      }

      if (removedIds.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(
                skippedNetwork > 0
                    ? 'Keine verwaisten lokalen Einträge gefunden. '
                        '$skippedNetwork Netzwerk-Titel wurden sicherheitshalber übersprungen.'
                    : 'Keine verwaisten Einträge gefunden.',
              ),
            ),
          );
        return;
      }

      _spinningTrackIds.removeWhere(removedIds.contains);
      _artworkLru.removeWhere(removedIds.contains);

      setState(() {
        // Keep live Track objects: BPM/cover edits may have occurred during the scan.
        tracks = tracks.where((track) => !removedIds.contains(track.id)).toList();
        _rebuildTrackIndex();
        _invalidateVisibleCache();

        final plan = _spinningPlan;
        if (plan != null &&
            plan.tracks.any((track) => removedIds.contains(track.id))) {
          _spinningPlan = null;
          _spinningPlanningLimits.clear();
        }
      });

      await Future.wait([
        library.saveTracks(tracks),
        library.saveSpinningTrackIds(_spinningTrackIds),
        widget.player.setQueue(
          tracks,
          load: false,
          preserveCurrent: true,
        ),
      ]);

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              '${removedIds.length} verwaiste Einträge entfernt'
              '${skippedNetwork > 0 ? ' · $skippedNetwork Netzwerk-Titel übersprungen' : ''}.',
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          scanningMusic = false;
          scanDone = 0;
          scanTotal = 0;
        });
      }
    }
  }

  Future<void> _clearLibrary() async {
    if (tracks.isEmpty && widget.player.queue.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Bibliothek leeren?'),
        content: const Text(
          'Alle eingelesenen Titel werden aus MP3 by Glasi entfernt. '
          'Die Musikdateien auf dem Gerät oder Datenträger bleiben unverändert.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Bibliothek leeren'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await bpm.cancelActive();
    _librarySaveTimer?.cancel();
    _librarySaveTimer = null;
    _backgroundUiRefreshTimer?.cancel();
    _backgroundUiRefreshTimer = null;
    _artworkMissSaveTimer?.cancel();
    _artworkMissSaveTimer = null;

    _artworkMisses.clear();
    _spinningTrackIds.clear();
    _artworkLru.clear();
    _suppressAutomaticBpm = false;
    _spinningPlan = null;
    _spinningPlanningLimits.clear();

    if (mounted) {
      setState(() {
        tracks = [];
        search = '';
        _searchController.clear();
        bpmMin = null;
        bpmMax = null;
        analyzing = false;
        _rebuildTrackIndex();
        _invalidateVisibleCache();
      });
    }

    await Future.wait([
      library.saveTracks(const <Track>[]),
      library.saveArtworkMisses(const <String>{}),
      library.saveSpinningTrackIds(const <String>{}),
      widget.player.clearQueue(),
    ]);

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Bibliothek wurde geleert.'),
        ),
      );
  }

  Future<int> _replaceAndroidLibrary(List<Track> found) async {
    final saved = await library.loadTracks();
    final cache = await bpmCache.snapshot();
    if (!mounted) return 0;
    // MediaStore may change a file URI while retaining the track identity.
    // Prefer the stable ID, then the path, so manually verified BPM survives.
    final previousById = <String, Track>{
      for (final track in saved) track.id: track,
      for (final track in tracks) track.id: track,
    };
    final previousByPath = <String, Track>{
      for (final track in saved) track.path: track,
      for (final track in tracks) track.path: track,
    };
    final liveIds = found.map((track) => track.id).toSet();
    final removedCount =
        tracks.where((track) => !liveIds.contains(track.id)).length;
    final refreshed = <Track>[];
    for (final incoming in found) {
      final existing = previousById[incoming.id] ?? previousByPath[incoming.path];
      final cached = cache[incoming.path];

      refreshed.add(
        incoming.copyWith(
          bpm: existing?.bpm ?? cached?.bpm,
          bpmConfidence:
              existing?.bpmConfidence ?? cached?.confidence,
          bpmManual: existing?.bpmManual ?? false,
          artwork: existing?.artwork,
        ),
      );
    }

    final beforeSpinningCount = _spinningTrackIds.length;
    _spinningTrackIds.removeWhere((id) => !liveIds.contains(id));

    if (!mounted) return removedCount;
    setState(() {
      tracks = refreshed;
      _artworkLru.removeWhere((id) => !liveIds.contains(id));
      _rebuildTrackIndex();
      _invalidateVisibleCache();

      final plan = _spinningPlan;
      if (plan != null &&
          plan.tracks.any((track) => !liveIds.contains(track.id))) {
        _spinningPlan = null;
        _spinningPlanningLimits.clear();
      }
    });

    await library.saveTracks(tracks);
    if (_spinningTrackIds.length != beforeSpinningCount) {
      await library.saveSpinningTrackIds(_spinningTrackIds);
    }

    await widget.player.setQueue(
      tracks,
      load: false,
      preserveCurrent: true,
    );
    unawaited(_loadArtworkInBackground());
    unawaited(_analyzeBpmInBackground());
    return removedCount;
  }

  Future<void> _add(
    List<Track> found, {
    bool startBackgroundBpm = true,
  }) async {
    final cache = await bpmCache.snapshot();
    if (!mounted) return;
    // Capture live tracks only after the last asynchronous cache read.
    final map = {for (final t in tracks) t.id: t};
    for (final t in found) {
      final existing = map[t.id];
      if (existing == null) {
        map[t.id] = t;
        continue;
      }

      map[t.id] = t.copyWith(
        bpm: existing.bpm,
        bpmConfidence: existing.bpmConfidence,
        bpmManual: existing.bpmManual,
        artwork: (t.artwork == null || t.artwork!.isEmpty)
            ? existing.artwork
            : t.artwork,
      );
    }

    final hydrated = <Track>[];
    for (final t in map.values) {
      final cached = cache[t.path];
      hydrated.add(
        cached == null || t.bpmManual || t.bpm != null
            ? t
            : t.copyWith(
                bpm: cached.bpm,
                bpmConfidence: cached.confidence,
              ),
      );
    }
    setState(() {
      tracks = hydrated;
      _rebuildTrackIndex();
      _invalidateVisibleCache();
    });
    await library.saveTracks(tracks);
    await widget.player.setQueue(tracks, load: false, preserveCurrent: true);
    if (Platform.isAndroid) {
      unawaited(_loadArtworkInBackground());
    }
    if (startBackgroundBpm) {
      unawaited(_analyzeBpmInBackground());
    }
  }

  bool _canApplyAutomaticBpm(Track snapshot, {bool onlyMissing = false}) {
    if (!mounted) return false;
    final index = _trackIndex(snapshot.id);
    if (index < 0) return false;
    final live = tracks[index];
    return live.sameAudioSourceAs(snapshot) && !live.bpmManual &&
        (!onlyMissing || (live.bpm ?? 0) <= 0);
  }

  Future<void> _analyzeTrack(Track t) async {
    if (!_canApplyAutomaticBpm(t)) return;
    if (analyzing) {
      _pendingBpmAnalysis = t;
      return;
    }
    if (mounted) {
      setState(() {
        analyzing = true;
        onlineBpmTrackId = t.id;
        onlineBpmResult = null;
        bpmFusionResult = null;
      });
    }

    try {
      final cached = await bpmCache.get(t.path);
      final localResult = cached == null ? await bpm.analyzeFileResult(t.path) : null;
      final localValue = cached?.bpm ?? localResult?.bpm;
      if (!_canApplyAutomaticBpm(t)) return;
      if (localValue != null) {
        if (cached == null) await bpmCache.put(t.path, localValue, confidence: localResult?.confidence);
        _setBpm(t, localValue, localResult?.confidence ?? cached?.confidence);
      }

      if (!_canApplyAutomaticBpm(t)) return;
      final online = await onlineBpm.lookup(
        title: t.title,
        artist: t.artist,
        duration: t.duration,
      );
      if (!_canApplyAutomaticBpm(t)) return;
      final fusion = bpmFusion.fuse(
        localBpm: localValue,
        localConfidence: localResult?.confidence ?? cached?.confidence,
        online: online,
      );
      if (fusion.bpm > 0) {
        _setBpm(t, fusion.bpm, fusion.confidence);
      }
      if (mounted && onlineBpmTrackId == t.id) {
        setState(() {
          onlineBpmResult = online;
          bpmFusionResult = fusion;
        });
      }
    } finally {
      if (mounted) setState(() => analyzing = false);
      final pending = _pendingBpmAnalysis;
      _pendingBpmAnalysis = null;
      if (pending != null && pending.id != t.id) {
        unawaited(_analyzeTrack(pending));
      }
    }
  }

  Future<void> _analyzeLibrary() async {
    if (analyzing || tracks.isEmpty) return;
    setState(() {
      analyzing = true;
      analyzedCount = 0;
      analysisTotal = tracks.length;
    });

    try {
      var changed = false;
      for (final track in List<Track>.from(tracks)) {
        if (!mounted) return;

        // A manual correction is authoritative until the user changes it.
        if (track.bpmManual && track.bpm != null && track.bpm! > 0) {
          setState(() => analyzedCount++);
          continue;
        }

        // High-confidence results are already stable. Lower-confidence or
        // legacy results get a fresh online verification pass.
        if (track.bpm != null && (track.bpmConfidence ?? 0) >= 0.75) {
          setState(() => analyzedCount++);
          continue;
        }

        final cached = await bpmCache.get(track.path);
        final localResult = track.bpm == null && cached == null
            ? await bpm.analyzeFileResult(track.path)
            : null;
        final value = track.bpm ?? cached?.bpm ?? localResult?.bpm;
        final localConfidence = track.bpmConfidence ?? cached?.confidence ?? localResult?.confidence;
        if (!_canApplyAutomaticBpm(track)) {
          if (mounted) setState(() => analyzedCount++);
          continue;
        }
        if (value != null && track.bpm == null && cached == null) {
          await bpmCache.put(
            track.path,
            value,
            confidence: localResult?.confidence,
          );
        }
        if (!_canApplyAutomaticBpm(track)) {
          if (mounted) setState(() => analyzedCount++);
          continue;
        }
        // A missing local result must not prevent an opted-in online fallback.
        final online = await onlineBpm.lookup(
          title: track.title,
          artist: track.artist,
          duration: track.duration,
        );
        final fusion = bpmFusion.fuse(
          localBpm: value,
          localConfidence: localConfidence,
          online: online,
        );
        if (fusion.bpm > 0 && _canApplyAutomaticBpm(track)) {
          final index = _trackIndex(track.id);
          final updated = tracks[index].copyWith(
            bpm: fusion.bpm,
            bpmConfidence: fusion.confidence,
          );
          tracks[index] = updated;
          if (widget.player.currentTrack?.id == track.id) {
            widget.player.updateTrack(updated);
          }
          _invalidateVisibleCache();
          changed = true;
        }
        if (mounted) setState(() => analyzedCount++);
      }

      if (changed && mounted) {
        await library.saveTrackMetadata(List<Track>.from(tracks));
        await widget.player.setQueue(tracks, load: false, preserveCurrent: true);
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) setState(() => analyzing = false);
    }
  }

  void _setBpm(Track snapshot, double value, double? confidence) {
    if (!_canApplyAutomaticBpm(snapshot)) return;
    final id = snapshot.id;
    Track? updated;
    setState(() {
      final i = _trackIndex(id);
      if (i >= 0 && !tracks[i].bpmManual) {
        updated = tracks[i].copyWith(
          bpm: value,
          bpmConfidence: confidence,
          bpmManual: false,
        );
        tracks[i] = updated!;
        _invalidateVisibleCache();
      }
    });

    if (updated != null && widget.player.currentTrack?.id == id) {
      widget.player.updateTrack(updated!);
    }
    _scheduleLibrarySave();
  }

  Future<void> _editBpm(Track track) async {
    final controller = TextEditingController(
      text: track.bpm == null ? '' : track.bpm!.toStringAsFixed(
        track.bpm! % 1 == 0 ? 0 : 1,
      ),
    );

    final value = await showDialog<double>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('BPM manuell ändern'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${track.artist} – ${track.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'BPM',
                  hintText: 'z. B. 128',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) {
                  final parsed = double.tryParse(
                    controller.text.trim().replaceAll(',', '.'),
                  );
                  if (parsed != null && parsed >= 20 && parsed <= 400) {
                    Navigator.pop(dialogContext, parsed);
                  }
                },
              ),
              const SizedBox(height: 10),
              const Text(
                'Manuell gesetzte BPM werden nicht mehr von der '
                'automatischen Analyse überschrieben.',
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
              final parsed = double.tryParse(
                controller.text.trim().replaceAll(',', '.'),
              );
              if (parsed == null || parsed < 20 || parsed > 400) {
                ScaffoldMessenger.of(dialogContext)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(
                      content: Text('Bitte einen BPM-Wert zwischen 20 und 400 eingeben.'),
                    ),
                  );
                return;
              }
              Navigator.pop(dialogContext, parsed);
            },
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (value == null || !mounted) return;

    Track? updated;
    setState(() {
      final index = _trackIndex(track.id);
      if (index < 0) return;
      updated = tracks[index].copyWith(
        bpm: value,
        bpmConfidence: 1.0,
        bpmManual: true,
      );
      tracks[index] = updated!;
      _invalidateVisibleCache();
    });

    if (updated != null && widget.player.currentTrack?.id == track.id) {
      widget.player.updateTrack(updated!);
    }

    await library.saveTrackMetadata(List<Track>.from(tracks));
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'BPM für „${track.title}“ auf ${value.toStringAsFixed(value % 1 == 0 ? 0 : 1)} gesetzt.',
          ),
        ),
      );
  }

  void _scheduleLibrarySave() {
    _librarySaveTimer?.cancel();
    _librarySaveTimer = Timer(const Duration(milliseconds: 500), () {
      _librarySaveTimer = null;
      unawaited(library.saveTrackMetadata(List<Track>.from(tracks)));
    });
  }


  Future<void> _reloadSpinningPhases() async {
    final stored = await library.loadSpinningTrackPhases();
    _spinningPhases
      ..clear()
      ..addEntries(stored.entries.map((entry) => MapEntry(
        entry.key,
        SpinningPhase.values.where((p) => entry.value.contains(p.name)).toSet(),
      )));
  }

  // Other views (including the mini-player) can edit the same saved selection.
  // Refresh both parts before writing, so stale screen state cannot undo them.
  Future<void> _reloadSpinningSelection() async {
    final ids = await library.loadSpinningTrackIds();
    await _reloadSpinningPhases();
    _spinningTrackIds
      ..clear()
      ..addAll(ids);
  }

  Future<void> _editSpinningPhases(Track track) async {
    await _reloadSpinningSelection();
    if (!mounted) return;
    final selected = Set<SpinningPhase>.from(_spinningPhases[track.id] ?? {});
    final result = await showDialog<Set<SpinningPhase>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text('Spinning-Phasen: ${track.title}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Mehrfachauswahl. Ohne Auswahl: alle Phasen.'),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final phase in SpinningPhase.values)
                    FilterChip(
                      label: Text(switch (phase) {
                        SpinningPhase.warmup => 'Warm-up',
                        SpinningPhase.build => 'Aufbau',
                        SpinningPhase.load => 'Belastung',
                        SpinningPhase.peak => 'Peak',
                        SpinningPhase.recovery => 'Erholung',
                        SpinningPhase.cooldown => 'Cool-down',
                      }),
                      selected: selected.contains(phase),
                      onSelected: (value) => refresh(() {
                        if (value) { selected.add(phase); }
                        else { selected.remove(phase); }
                      }),
                    ),
                ]),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => refresh(selected.clear),
                child: const Text('Alle Phasen')),
            TextButton(onPressed: () => Navigator.pop(context),
                child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(context, selected),
                child: const Text('Speichern')),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _reloadSpinningSelection();
    if (!mounted) return;
    setState(() {
      _spinningTrackIds.add(track.id);
      if (result.isEmpty) { _spinningPhases.remove(track.id); }
      else { _spinningPhases[track.id] = result; }
    });
    await library.saveSpinningTrackIds(_spinningTrackIds);
    await library.saveSpinningTrackPhases({
      for (final e in _spinningPhases.entries)
        e.key: e.value.map((p) => p.name).toSet(),
    });
  }

  Future<void> _toggleSpinningTrack(Track track) async {
    await _reloadSpinningSelection();
    if (!mounted) return;
    setState(() {
      if (!_spinningTrackIds.add(track.id)) {
        _spinningTrackIds.remove(track.id);
        _spinningPhases.remove(track.id);
      }
    });
    await library.saveSpinningTrackIds(_spinningTrackIds);
    await library.saveSpinningTrackPhases({
      for (final e in _spinningPhases.entries)
        e.key: e.value.map((p) => p.name).toSet(),
    });
  }


  Future<void> _exportLibraryCsv() async {
    await _reloadSpinningPhases();
    if (!mounted) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Bibliothek für Excel exportieren'),
        content: const Text(
          'CSV-Format: UTF-8, Trennzeichen Semikolon (;).\n\n'
          'Falls Excel nach dem Trennzeichen fragt, bitte '
          '„Semikolon“ auswählen.\n\n'
          'Bearbeite die Spalten „Spinning“ und die Trainingsphasen '
          'mit 1 (Ja) bzw. 0 (Nein). Die Spalten „ID“ und „Pfad“ '
          'am Ende bitte nicht verändern.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CSV speichern'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    try {
      final csv = SpinningTransferService().exportLibraryCsv(
        library: tracks,
        spinningTrackIds: _spinningTrackIds,
        phasesByTrackId: _spinningPhases,
      );
      final bytes = Uint8List.fromList(utf8.encode(csv));
      final path = await ExportFileService.save(
        dialogTitle: 'Gesamte Musikbibliothek als CSV exportieren',
        fileName: 'MP3-by-Glasi-Bibliothek.csv',
        extension: 'csv',
        bytes: bytes,
      );
      if (path == null) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${tracks.length} Bibliothekstitel als CSV exportiert.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV-Export fehlgeschlagen: $error')),
      );
    }
  }

  Future<void> _importLibraryCsv() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        withData: false,
      );
      final path = picked?.files.single.path;
      if (path == null || path.isEmpty) return;
      final csv = await File(path).readAsString();
      final result = SpinningTransferService().importLibraryCsv(csv, tracks);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Spinning-Auswahl aus CSV übernehmen?'),
          content: Text(
            '${result.matchedCount} Titel erkannt, '
            '${result.unmatched.length} nicht zugeordnet.\n\n'
            'Nur Spinning-Markierungen und Phasen werden aktualisiert. '
            'Musikdateien, BPM und sonstige Titeldaten bleiben unverändert. '
            'Nicht zugeordnete Titel behalten ihre bisherigen Einstellungen.\n\n'
            'CSV-Trennzeichen: Semikolon (;), Zeichensatz: UTF-8.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: result.matchedCount == 0
                  ? null : () => Navigator.pop(context, true),
              child: const Text('Übernehmen'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _reloadSpinningPhases();
      setState(() {
        for (final entry in result.selected.entries) {
          if (entry.value) { _spinningTrackIds.add(entry.key); }
          else { _spinningTrackIds.remove(entry.key); }
          final phases = result.phases[entry.key] ?? {};
          if (entry.value && phases.isNotEmpty) {
            _spinningPhases[entry.key] = phases;
          } else {
            _spinningPhases.remove(entry.key);
          }
        }
        _spinningPlan = null;
        _spinningPlanningLimits.clear();
      });
      await library.saveSpinningTrackIds(_spinningTrackIds);
      await library.saveSpinningTrackPhases({
        for (final entry in _spinningPhases.entries)
          entry.key: entry.value.map((phase) => phase.name).toSet(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.matchedCount} Spinning-Einträge aus CSV übernommen.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV-Import fehlgeschlagen: $error')),
      );
    }
  }

  void _setSort(_SortMode mode) {
    setState(() {
      if (sortMode == mode) {
        sortAscending = !sortAscending;
      } else {
        sortMode = mode;
        sortAscending = true;
      }
      _invalidateVisibleCache();
    });
  }

  String _fusionLabel(BpmFusionResult result) {
    final confidence = (result.confidence * 100).round();
    if (result.possibleRemix) return '⚠ Mögliches Remix/Alternate-Take · gemeinsame Sicherheit $confidence%';
    switch (result.relation) {
      case BpmRelation.exact: return '✓ Lokal + Online bestätigt · Sicherheit $confidence%';
      case BpmRelation.halfTempo: return '↕ Halbtempo erkannt · Sicherheit $confidence%';
      case BpmRelation.doubleTempo: return '↕ Doppeltempo erkannt · Sicherheit $confidence%';
      case BpmRelation.close: return '≈ Nahe beieinander · Sicherheit $confidence%';
      case BpmRelation.mismatch: return '⚠ Unterschiedliche BPM · Sicherheit $confidence%';
      case BpmRelation.localOnly: return 'Lokal erkannt · Sicherheit $confidence%';
      case BpmRelation.onlineOnly: return 'Online erkannt · Sicherheit $confidence%';
    }
  }

  String time(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Future<void> _playTrack(Track t) async {
    final n = tracks.indexWhere((x) => x.id == t.id);
    if (n < 0) return;

    final queueMatchesLibrary =
        widget.player.queue.length == tracks.length &&
        widget.player.queue.asMap().entries.every(
              (entry) => entry.value.id == tracks[entry.key].id,
            );

    if (!queueMatchesLibrary) {
      await widget.player.setQueue(tracks, startIndex: n, preserveCurrent: false);
      await widget.player.play();
    } else {
      await widget.player.playAt(n);
    }

    unawaited(_analyzeTrack(t));
    if (mounted) setState(() {});
  }

  Future<void> _openQueue() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QueueScreen(
          player: widget.player,
          onOpenCurrent: () {
            if (!mounted) return;
            setState(() => _showLibrary = false);
            widget.onLibraryVisibilityChanged?.call(false);
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openPlaylists() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PlaylistsScreen(player: widget.player, tracks: tracks)));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Android landscape needs a compact search layout even AFTER the keyboard
    // is dismissed. Otherwise the fixed library controls and suggestions may
    // consume all available height and leave the title list with zero space.
    final compactToolbar = MediaQuery.sizeOf(context).width < 560;
    final compactLandscapeSearch = Platform.isAndroid &&
        MediaQuery.orientationOf(context) == Orientation.landscape &&
        (search.trim().isNotEmpty ||
            MediaQuery.viewInsetsOf(context).bottom > 0);
    final visibleTracks = visible;
    final albumView = sortMode == _SortMode.album;
    final artistView = sortMode == _SortMode.artist;
    final albumGroups = albumView ? _albumGroups(visibleTracks) : const <List<Track>>[];
    final artistGroups = artistView ? _artistGroups(visibleTracks) : const <List<Track>>[];
    final artistMatches = albumView || artistView
        ? const <List<Track>>[] : matchingArtists;
    final albumMatches = albumView || artistView
        ? const <List<Track>>[] : matchingAlbums;

    return Scaffold(
    appBar: AppBar(
      titleSpacing: compactToolbar ? 8 : NavigationToolbar.kMiddleSpacing,
      title: Text(
        _showLibrary ? 'Bibliothek' : 'MP3 by Glasi',
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: compactToolbar
            ? Theme.of(context).textTheme.titleLarge
            : null,
      ),
      actions: [
        IconButton(
          onPressed: () {
            setState(() => _showLibrary = !_showLibrary);
            widget.onLibraryVisibilityChanged?.call(_showLibrary);
          },
          icon: Icon(_showLibrary ? Icons.play_circle_outline : Icons.library_music),
          tooltip: _showLibrary ? 'Aktueller Titel' : 'Bibliothek',
          iconSize: compactToolbar ? 22 : 24,
          padding: compactToolbar ? EdgeInsets.zero : null,
          constraints: compactToolbar
              ? const BoxConstraints(minWidth: 36, minHeight: 40)
              : null,
        ),
        IconButton(
          onPressed: _openQueue,
          icon: const Icon(Icons.queue_music),
          tooltip: 'Queue',
          iconSize: compactToolbar ? 22 : 24,
          padding: compactToolbar ? EdgeInsets.zero : null,
          constraints: compactToolbar
              ? const BoxConstraints(minWidth: 36, minHeight: 40)
              : null,
        ),
        IconButton(
          onPressed: _openPlaylists,
          icon: const Icon(Icons.playlist_play),
          tooltip: 'Playlists',
          iconSize: compactToolbar ? 22 : 24,
          padding: compactToolbar ? EdgeInsets.zero : null,
          constraints: compactToolbar
              ? const BoxConstraints(minWidth: 36, minHeight: 40)
              : null,
        ),
        IconButton(
          onPressed: _openSpinning,
          icon: Icon(
            Icons.directions_bike,
            color: _spinningSession == null
                ? null
                : Theme.of(context).colorScheme.primary,
          ),
          tooltip: _spinningSession == null
              ? 'Spinning DJ'
              : 'Laufende Session fortsetzen',
          iconSize: compactToolbar ? 22 : 24,
          padding: compactToolbar ? EdgeInsets.zero : null,
          constraints: compactToolbar
              ? const BoxConstraints(minWidth: 36, minHeight: 40)
              : null,
        ),
        // The library already exposes an add-files button below the search
        // field. Keep it in the tablet toolbar without crowding small phones.
        if (!compactToolbar)
          IconButton(
            onPressed: addFiles,
            icon: const Icon(Icons.library_music),
            tooltip: 'Dateien hinzufügen',
          ),
        IconButton(
          onPressed: addFolder,
          icon: const Icon(Icons.folder_open),
          tooltip: Platform.isAndroid
              ? 'Smartphone-Musik scannen'
              : 'Ordner scannen',
          iconSize: compactToolbar ? 22 : 24,
          padding: compactToolbar ? EdgeInsets.zero : null,
          constraints: compactToolbar
              ? const BoxConstraints(minWidth: 36, minHeight: 40)
              : null,
        ),
      ],
    ),
    body: _showLibrary ? Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          controller: _searchController,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Titel, Interpret oder Album',
            border: const OutlineInputBorder(),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    onPressed: _clearSearch,
                    tooltip: 'Suche leeren',
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
      ),
      if (!compactLandscapeSearch) Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: scanningMusic ? null : addFolder,
                icon: scanningMusic
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.folder_open),
                label: Text(
                  Platform.isAndroid
                      ? (scanningMusic
                          ? (scanTotal > 0
                              ? 'Musik wird eingelesen: $scanDone / $scanTotal'
                              : 'Musik wird gesucht…')
                          : 'Smartphone-Musik scannen')
                      : (scanningMusic
                          ? (scanTotal > 0
                              ? 'Metadaten werden gelesen: $scanDone / $scanTotal'
                              : (scanDone > 0
                                  ? 'Musik wird gesucht… $scanDone gefunden'
                                  : 'Musik wird gesucht…'))
                          : 'Musikordner hinzufügen'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: scanningMusic ? null : addFiles,
              tooltip: 'Einzelne Dateien hinzufügen',
              icon: const Icon(Icons.library_music),
            ),
            if (!Platform.isAndroid)
              IconButton(
                onPressed: tracks.isEmpty || scanningMusic ? null : _cleanLibrary,
                tooltip: 'Bibliothek bereinigen',
                icon: const Icon(Icons.cleaning_services_outlined),
              ),
            IconButton(
              onPressed: tracks.isEmpty || scanningMusic ? null : _clearLibrary,
              tooltip: 'Bibliothek leeren',
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
      if (!compactLandscapeSearch) SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final zone in const <({String label, int? min, int? max})>[
              (label: 'Alle', min: null, max: null),
              (label: '120–130', min: 120, max: 130),
              (label: '130–140', min: 130, max: 140),
              (label: '140–150', min: 140, max: 150),
              (label: '150+', min: 150, max: null),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(zone.label),
                  selected: bpmMin == zone.min && bpmMax == zone.max,
                  onSelected: (_) => setState(() {
                    bpmMin = zone.min;
                    bpmMax = zone.max;
                    _invalidateVisibleCache();
                  }),
                ),
              ),
          ],
        ),
      ),
      if (!compactLandscapeSearch) Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Wrap(
          spacing: 2,
          runSpacing: 0,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
          const Icon(Icons.sort, size: 20),
          const SizedBox(width: 8),
          Text('Sortierung: ${_sortLabel()}'),
          if (analyzing) ...[
            const SizedBox(width: 12),
            Text('${analyzedCount}/${analysisTotal}'),
          ],
          IconButton(
            onPressed: _scrollLibraryToTop,
            tooltip: 'Zum Anfang',
            icon: const Icon(Icons.vertical_align_top),
          ),
          IconButton(
            onPressed: widget.player.currentTrack == null
                ? null
                : () => _scrollToCurrentTrack(
                    visibleTracks,
                    groups: artistView
                        ? artistGroups
                        : albumView ? albumGroups : null,
                  ),
            tooltip: 'Zum aktuellen Titel',
            icon: const Icon(Icons.my_location),
          ),
          IconButton(
            onPressed: () => setState(() {
              sortAscending = !sortAscending;
              _invalidateVisibleCache();
            }),
            tooltip: sortAscending ? 'Absteigend' : 'Aufsteigend',
            icon: Icon(sortAscending ? Icons.arrow_upward : Icons.arrow_downward),
          ),
          IconButton(
            tooltip: 'BPM für Bibliothek analysieren',
            onPressed: analyzing || tracks.isEmpty ? null : _analyzeLibrary,
            icon: analyzing
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.speed),
          ),
          PopupMenuButton<String>(
            tooltip: 'Bibliothek als CSV importieren/exportieren',
            icon: const Icon(Icons.table_view_outlined),
            onSelected: (action) {
              if (action == 'export') { _exportLibraryCsv(); }
              if (action == 'import') { _importLibraryCsv(); }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'export',
                  child: Text('Gesamte Bibliothek als CSV exportieren')),
              PopupMenuItem(value: 'import',
                  child: Text('Spinning-Markierungen aus CSV importieren')),
              PopupMenuItem<String>(
                enabled: false,
                child: Text('CSV: Semikolon (;) · UTF-8'),
              ),
            ],
          ),
          PopupMenuButton<_SortMode>(
            tooltip: 'Sortieren nach',
            onSelected: _setSort,
            itemBuilder: (_) => [
              for (final mode in _SortMode.values)
                PopupMenuItem(value: mode, child: Text(switch (mode) {
                  _SortMode.title => 'Titel',
                  _SortMode.artist => 'Interpret',
                  _SortMode.album => 'Album',
                  _SortMode.bpm => 'BPM',
                  _SortMode.year => 'Jahr',
                })),
            ],
            child: const Icon(Icons.filter_list),
          ),
        ]),
      ),
      if (!compactLandscapeSearch && (_backgroundBpmWorkerRunning || _artworkWorkerRunning))
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              [
                if (_backgroundBpmWorkerRunning)
                  'BPM offen $_backgroundBpmDone/$_backgroundBpmTotal'
                  ' · vorhanden $_backgroundBpmExisting'
                  ' · Cache $_backgroundBpmCached'
                  ' · neu $_backgroundBpmNew',
                if (_artworkWorkerRunning)
                  'Cover offen $_backgroundArtworkDone/$_backgroundArtworkTotal'
                  ' · Cache $_backgroundArtworkCached'
                  ' · neu $_backgroundArtworkNew'
                  ' · ohne Treffer $_backgroundArtworkMissSkipped',
              ].join(' · '),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        ),
      Expanded(
        child: Column(
          children: [
            if (!compactLandscapeSearch && artistMatches.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 4, 14, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Interpreten',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  itemCount: artistMatches.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final artistTracks = artistMatches[index];
                    final first = artistTracks.first;
                    Track coverTrack = first;
                    for (final track in artistTracks) {
                      if (track.artwork != null && track.artwork!.isNotEmpty) {
                        coverTrack = track;
                        break;
                      }
                    }

                    return SizedBox(
                      width: 280,
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ArtistScreen(
                                player: widget.player,
                                artist: first.artist,
                                tracks: artistTracks,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 25,
                                  backgroundImage: coverTrack.artwork == null
                                      ? null
                                      : MemoryImage(coverTrack.artwork!),
                                  child: coverTrack.artwork == null
                                      ? const Icon(Icons.person)
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        first.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                      Text(
                                        '${artistTracks.length} Titel',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            Theme.of(context).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            if (!compactLandscapeSearch && albumMatches.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 4, 14, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Alben',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              SizedBox(
                height: 92,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  itemCount: albumMatches.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final albumTracks = albumMatches[index];
                    final first = albumTracks.first;
                    Track coverTrack = first;
                    for (final track in albumTracks) {
                      if (track.artwork != null && track.artwork!.isNotEmpty) {
                        coverTrack = track;
                        break;
                      }
                    }

                    return SizedBox(
                      width: 300,
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AlbumScreen(
                                player: widget.player,
                                tracks: albumTracks,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 58,
                                    height: 58,
                                    child: coverTrack.artwork == null
                                        ? Container(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .surfaceContainerHighest,
                                            child: const Icon(Icons.album),
                                          )
                                        : Image.memory(
                                            coverTrack.artwork!,
                                            cacheWidth: 116,
                                            cacheHeight: 116,
                                            fit: BoxFit.cover,
                                            gaplessPlayback: true,
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        first.album,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                      Text(
                                        '${first.artist} · ${albumTracks.length} Titel',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            Theme.of(context).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'Album-Aktion',
                                  onSelected: (action) async {
                                    if (action == 'play') {
                                      await _playAlbum(albumTracks);
                                    } else if (action == 'queue') {
                                      await _queueAlbum(albumTracks);
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'play',
                                      child: Text('Album abspielen'),
                                    ),
                                    PopupMenuItem(
                                      value: 'queue',
                                      child: Text('Album zur Queue'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            if (!compactLandscapeSearch && !albumView && !artistView && search.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Titel (${visibleTracks.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            Expanded(
              child: artistView
                  ? artistGroups.isEmpty
                      ? const Center(child: Text('Keine Interpreten gefunden'))
                      : NotificationListener<ScrollNotification>(
                          onNotification: _onLibraryScroll,
                          child: ListView.builder(
                            controller: _libraryScrollController,
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemExtent: 80,
                            cacheExtent: 80,
                            itemCount: artistGroups.length,
                            itemBuilder: (context, index) {
                              final artistTracks = artistGroups[index];
                              final first = artistTracks.first;
                              Track cover = first;
                              for (final track in artistTracks) {
                                if (track.artwork != null &&
                                    track.artwork!.isNotEmpty) {
                                  cover = track;
                                  break;
                                }
                              }
                              _loadVisibleArtwork(cover);
                              final name = first.artist.trim().isEmpty
                                  ? 'Unbekannter Interpret' : first.artist.trim();
                              final albums = artistTracks
                                  .map((track) => track.album.trim().toLowerCase())
                                  .toSet().length;
                              return ListTile(
                                leading: cover.artwork == null
                                    ? const CircleAvatar(child: Icon(Icons.person))
                                    : ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: Image.memory(
                                          cover.artwork!,
                                          width: 48,
                                          height: 48,
                                          cacheWidth: 96,
                                          cacheHeight: 96,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        ),
                                      ),
                                title: Text(name,
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '$albums Alben · ${artistTracks.length} Titel',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => ArtistScreen(
                                      player: widget.player,
                                      artist: name,
                                      tracks: artistTracks,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        )
                  : albumView
                  ? albumGroups.isEmpty
                      ? const Center(child: Text('Keine Alben gefunden'))
                      : NotificationListener<ScrollNotification>(
                          onNotification: _onLibraryScroll,
                          child: ListView.builder(
                            controller: _libraryScrollController,
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemExtent: 80,
                            cacheExtent: 80,
                            itemCount: albumGroups.length,
                            itemBuilder: (context, index) {
                              final albumTracks = albumGroups[index];
                              final first = albumTracks.first;
                              Track cover = first;
                              for (final track in albumTracks) {
                                if (track.artwork != null &&
                                    track.artwork!.isNotEmpty) {
                                  cover = track;
                                  break;
                                }
                              }
                              _loadVisibleArtwork(cover);
                              final name = first.album.trim().isEmpty
                                  ? 'Unbekanntes Album' : first.album;
                              final artists = albumTracks
                                  .map((t) => t.artist.trim())
                                  .where((artist) => artist.isNotEmpty).toSet();
                              final artistName = artists.length == 1
                                  ? artists.first : 'Verschiedene Interpreten';
                              return ListTile(
                                leading: cover.artwork == null
                                    ? const CircleAvatar(child: Icon(Icons.album))
                                    : ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: Image.memory(
                                          cover.artwork!,
                                          width: 48,
                                          height: 48,
                                          cacheWidth: 96,
                                          cacheHeight: 96,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        ),
                                      ),
                                title: Text(name,
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '$artistName · ${albumTracks.length} Titel',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                ),
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Album-Aktion',
                                  onSelected: (action) async {
                                    if (action == 'play') {
                                      await _playAlbum(albumTracks);
                                    } else if (action == 'queue') {
                                      await _queueAlbum(albumTracks);
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'play',
                                      child: Text('Album abspielen'),
                                    ),
                                    PopupMenuItem(
                                      value: 'queue',
                                      child: Text('Album zur Queue'),
                                    ),
                                  ],
                                ),
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => AlbumScreen(
                                      player: widget.player,
                                      tracks: albumTracks,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        )
                  : visibleTracks.isEmpty
                  ? const Center(
                      child: Text('Keine Titel in der Bibliothek'),
                    )
                  : NotificationListener<ScrollNotification>(
                      onNotification: _onLibraryScroll,
                      child: ListView.builder(
                      controller: _libraryScrollController,
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemExtent: 72,
                      cacheExtent: 72,
                      itemCount: visibleTracks.length,
                      itemBuilder: (_, i) {
                        final t = visibleTracks[i];
                        _loadVisibleArtwork(t);
                        return ListTile(
                          selected: widget.player.currentTrack?.id == t.id,
                          leading: t.artwork == null
                              ? const CircleAvatar(
                                  child: Icon(Icons.music_note),
                                )
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.memory(
                                    t.artwork!,
                                    width: 48,
                                    height: 48,
                                    cacheWidth: 96,
                                    cacheHeight: 96,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  ),
                                ),
                          title: Text(
                            t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${t.artist} • ${t.album}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (t.bpm != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.only(right: 4),
                                  child: Text(
                                    _bpmLabel(t.bpm),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge,
                                  ),
                                ),
                              if (_spinningTrackIds.contains(t.id))
                                const Padding(
                                  padding: EdgeInsets.only(right: 2),
                                  child: Icon(
                                    Icons.directions_bike,
                                    size: 18,
                                  ),
                                ),
                              PopupMenuButton<String>(
                                tooltip: 'Titel-Aktion',
                                onSelected: (action) async {
                                  if (action == 'next') {
                                    await widget.player.playNext(t);
                                  }
                                  if (action == 'queue') {
                                    await widget.player.addToQueue(t);
                                  }
                                  if (action == 'spinning') {
                                    await _toggleSpinningTrack(t);
                                  }
                                  if (action == 'spinning-phases') {
                                     await _editSpinningPhases(t);
                                   }
                                   if (action == 'bpm') {
                                    await _editBpm(t);
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'next',
                                    child: Text(
                                      'Als Nächstes abspielen',
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'queue',
                                    child: Text('An Queue anhängen'),
                                  ),
                                  PopupMenuItem(
                                    value: 'spinning',
                                    child: Row(
                                      children: [
                                        Icon(
                                          _spinningTrackIds.contains(t.id)
                                              ? Icons.remove_circle_outline
                                              : Icons.directions_bike,
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          _spinningTrackIds.contains(t.id)
                                              ? 'Aus Spinning entfernen'
                                              : 'Für Spinning markieren',
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuItem(
                                     value: 'spinning-phases',
                                     child: Row(children: [
                                       Icon(Icons.tune), SizedBox(width: 10),
                                       Text('Spinning-Phasen wählen'),
                                     ]),
                                   ),
                                   PopupMenuItem(
                                     value: 'bpm',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.speed),
                                        const SizedBox(width: 10),
                                        Text(
                                          t.bpmManual
                                              ? 'BPM manuell ändern (aktuell ${t.bpm?.toStringAsFixed(1)})'
                                              : 'BPM manuell ändern',
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                icon: const Icon(Icons.more_vert),
                              ),
                            ],
                          ),
                          onTap: () => _playTrack(t),
                        );
                      },
                    ),
                    ),
            ),
          ],
        ),
      ),
    ]) : _player(),
  );
  }

  Widget _player() => StreamBuilder<PlayerState>(
    stream: widget.player.playerStateStream,
    builder: (_, ps) => StreamBuilder<Duration>(
      stream: widget.player.positionStream,
      builder: (_, pos) => StreamBuilder<Duration?>(
        stream: widget.player.durationStream,
        builder: (_, dur) => StreamBuilder<Track?>(
          stream: widget.player.currentTrackStream,
          initialData: widget.player.currentTrack,
          builder: (_, current) {
            final t = current.data;
            final d = dur.data ?? t?.duration ?? Duration.zero;
            final p = pos.data ?? Duration.zero;
            final max = d.inMilliseconds > 0 ? d.inMilliseconds.toDouble() : 1.0;
            final value = p.inMilliseconds.clamp(0, max.toInt()).toDouble();

            return SafeArea(
              minimum: const EdgeInsets.only(bottom: 8),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                      child: Column(children: [
                GestureDetector(
                  onTap: t == null
                      ? null
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => NowPlayingScreen(
                                player: widget.player,
                                spinningTrackIds: _spinningTrackIds,
                                onToggleSpinning: _toggleSpinningTrack,
                                onEditSpinningPhases: _editSpinningPhases,
                              ),
                            ),
                          ),
                  child: Hero(
                    tag: 'now-playing-cover',
                    child: SizedBox(
                      width: 170,
                      height: 170,
                      child: t?.artwork == null
                          ? const Card(child: Icon(Icons.album, size: 90))
                          : Image.memory(t!.artwork!, fit: BoxFit.cover),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(t?.title ?? 'Keine Wiedergabe',
                  style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                Text(t?.artist ?? 'Lokale Bibliothek'),
                if (t?.bpm != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Spinning: ${_bpmLabel(t!.bpm)}${t.bpmConfidence != null ? ' · Sicherheit ${(t.bpmConfidence! * 100).round()}%' : ''}',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                const SizedBox(height: 6),
                GlasiVisualizer(playing: ps.data?.playing ?? false, bpm: t?.bpm),
                const SizedBox(height: 8),
                Center(
                  child: FilterChip(
                    avatar: const Icon(Icons.graphic_eq, size: 18),
                    label: Text(widget.player.crossfadeEnabled
                        ? 'DJ-Crossfade AN · ${widget.player.crossfadeSeconds.round()} s'
                        : 'DJ-Crossfade AUS'),
                    selected: widget.player.crossfadeEnabled,
                    tooltip: 'DJ-Crossfade ein- oder ausschalten',
                    onSelected: (_) async {
                      await widget.player.toggleCrossfade();
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                Row(
                  children: [
                    const Text('1 s'),
                    Expanded(
                      child: Slider(
                        value: (widget.player.crossfadeSeconds > 0
                                ? widget.player.crossfadeSeconds
                                : 5)
                            .clamp(1.0, 12.0)
                            .toDouble(),
                        min: 1,
                        max: 12,
                        divisions: 11,
                        label: '${widget.player.crossfadeSeconds.round()} s',
                        onChanged: (v) {
                          // The service updates the chosen duration
                          // synchronously before persistence runs.
                          unawaited(widget.player.setFadeDuration(v));
                          setState(() {});
                        },
                        onChangeEnd: (v) async {
                          await widget.player.setFadeDuration(v);
                          await settings.setCrossfade(v);
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    Text('${(widget.player.crossfadeSeconds > 0 ? widget.player.crossfadeSeconds : 5).round()} s'),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                  BpmBadge(bpm: t?.bpm, loading: analyzing && t != null && t.bpm == null),
                  if (t != null) ...[
                    Tooltip(
                      message: _spinningTrackIds.contains(t.id)
                          ? 'Aus Spinning entfernen'
                          : 'Für Spinning markieren',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _toggleSpinningTrack(t),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: _spinningTrackIds.contains(t.id)
                                ? Theme.of(context).colorScheme.primaryContainer
                                : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.directions_bike,
                                size: 16,
                                color: _spinningTrackIds.contains(t.id)
                                    ? Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer
                                    : null,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                _spinningTrackIds.contains(t.id)
                                    ? 'Spinning'
                                    : 'Markieren',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  FilledButton.tonalIcon(
                    onPressed: t == null ? null : () => _analyzeTrack(t),
                    icon: const Icon(Icons.speed),
                    label: const Text('BPM'),
                  ),
                  if (t != null) ...[
                    FilledButton.tonalIcon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => LyricsScreen(track: t),
                        ),
                      ),
                      icon: const Icon(Icons.lyrics_outlined),
                      label: const Text('Lyrics'),
                    ),
                  ],
                ]),
                if (t != null) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () => _editSpinningPhases(t),
                    icon: const Icon(Icons.tune),
                    label: const Text('Spinning-Phasen wählen'),
                  ),
                ],
                if (t != null && onlineBpmTrackId == t.id && onlineBpmResult != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Online: ${onlineBpmResult!.bpm.round()} BPM · ${onlineBpmResult!.source} · Treffer ${(onlineBpmResult!.matchScore * 100).round()}%',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  if (bpmFusionResult != null)
                    Text(
                      _fusionLabel(bpmFusionResult!),
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                ],
                Slider(value: value, max: max,
                  onChanged: (v) => widget.player.seek(Duration(milliseconds: v.toInt()))),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Text(time(p)), Text(time(d))]),
                if (t != null && widget.player.queue.length > 1) ...[
                  const SizedBox(height: 4),
                  Builder(builder: (_) {
                    final index = widget.player.queue.indexWhere((x) => x.id == t.id);
                    final next = index >= 0 && index + 1 < widget.player.queue.length
                        ? widget.player.queue[index + 1]
                        : null;
                    return Text(
                      next == null ? 'Nächster Titel: Ende der Queue' : 'Nächster: ${next.title} · ${_tempoDelta(t, next)}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    );
                  }),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: widget.player.toggleShuffle,
                      color: widget.player.shuffle
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      icon: const Icon(Icons.shuffle),
                      tooltip: 'Zufallswiedergabe',
                    ),
                    const SizedBox(width: 24),
                    IconButton(
                      onPressed: widget.player.toggleRepeat,
                      color: widget.player.loopMode != LoopMode.off
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      icon: Icon(
                        widget.player.loopMode == LoopMode.one
                            ? Icons.repeat_one
                            : Icons.repeat,
                      ),
                      tooltip: 'Wiederholung',
                    ),
                  ],
                ),
                Row(children: [
                  const Icon(Icons.volume_down),
                  Expanded(child: Slider(value: volume, onChanged: (v) {
                    setState(() => volume = v);
                    widget.player.setVolume(v);
                  })),
                  const Icon(Icons.volume_up),
                ])
                      ]),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Vorheriger Titel',
                              onPressed: widget.player.previous,
                              icon: const Icon(Icons.skip_previous),
                              iconSize: 38,
                            ),
                            IconButton(
                              tooltip: '10 Sekunden zurück',
                              onPressed: t == null
                                  ? null
                                  : () => widget.player.seekRelative(
                                        const Duration(seconds: -10),
                                      ),
                              icon: const Icon(Icons.replay_10),
                              iconSize: 30,
                            ),
                            IconButton(
                              onPressed: t == null
                                  ? null
                                  : ((ps.data?.playing ?? false)
                                      ? widget.player.pause
                                      : widget.player.play),
                              icon: Icon(
                                (ps.data?.playing ?? false)
                                    ? Icons.pause_circle
                                    : Icons.play_circle,
                              ),
                              iconSize: 66,
                            ),
                            IconButton(
                              tooltip: '10 Sekunden vor',
                              onPressed: t == null
                                  ? null
                                  : () => widget.player.seekRelative(
                                        const Duration(seconds: 10),
                                      ),
                              icon: const Icon(Icons.forward_10),
                              iconSize: 30,
                            ),
                            IconButton(
                              tooltip: 'Nächster Titel',
                              onPressed: widget.player.next,
                              icon: const Icon(Icons.skip_next),
                              iconSize: 38,
                            ),
                          ],
                        ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}
