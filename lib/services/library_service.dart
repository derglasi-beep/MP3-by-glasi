import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

List<Track> _decodeTrackMetadata(String raw) {
  final list = jsonDecode(raw) as List;
  return [
    for (final entry in list)
      _trackFromJsonStatic(Map<String, dynamic>.from(entry as Map)),
  ];
}

Track _trackFromJsonStatic(
  Map<String, dynamic> j, {
  List<int>? artwork,
}) =>
    Track(
      id: j['id'] as String,
      path: j['path'] as String,
      title: j['title'] as String? ?? 'Unbekannt',
      artist: j['artist'] as String? ?? 'Unbekannt',
      album: j['album'] as String? ?? 'Unbekannt',
      year: (j['year'] as num?)?.toInt(),
      trackNumber: (j['trackNumber'] as num?)?.toInt(),
      duration: (j['durationMs'] as num?) == null
          ? null
          : Duration(milliseconds: (j['durationMs'] as num).toInt()),
      sourceModifiedMs: (j['sourceModifiedMs'] as num?)?.toInt(),
      sourceSize: (j['sourceSize'] as num?)?.toInt(),
      bpm: (j['bpm'] as num?)?.toDouble(),
      bpmConfidence: (j['bpmConfidence'] as num?)?.toDouble(),
      bpmManual: j['bpmManual'] as bool? ?? false,
      artwork: artwork == null ? null : Uint8List.fromList(artwork),
    );

Map<String, dynamic> _trackToJsonStatic(Track t) => {
      'id': t.id,
      'path': t.path,
      'title': t.title,
      'artist': t.artist,
      'album': t.album,
      'year': t.year,
      'trackNumber': t.trackNumber,
      'durationMs': t.duration?.inMilliseconds,
      'sourceModifiedMs': t.sourceModifiedMs,
      'sourceSize': t.sourceSize,
      'bpm': t.bpm,
      'bpmConfidence': t.bpmConfidence,
      'bpmManual': t.bpmManual,
    };

String _encodeTrackMetadata(List<Track> tracks) =>
    jsonEncode(tracks.map(_trackToJsonStatic).toList());

class LibraryService {
  static const _tracksKey = 'library_tracks_v1';
  static const _playlistsKey = 'library_playlists_v1';
  static const _libraryFileName = 'library_tracks_v2.json';
  static const _artworkMissesFileName = 'artwork_misses_v1.json';
  static const _spinningTrackIdsKey = 'spinning_track_ids_v1';
  static const _spinningTrackPhasesKey = 'spinning_track_phases_v1';
  static const _spinningTrainingProfileKey = 'spinning_training_profile_v1';

  Future<void> _trackSaveTail = Future.value();

  Future<File> _libraryFile() async {
    final support = await getApplicationSupportDirectory();
    return File(
      '${support.path}${Platform.pathSeparator}$_libraryFileName',
    );
  }

  Future<File> _artworkMissesFile() async {
    final support = await getApplicationSupportDirectory();
    return File(
      '${support.path}${Platform.pathSeparator}$_artworkMissesFileName',
    );
  }

  Future<Directory> _albumArtworkDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}album_artwork',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<Directory> _artworkDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}artwork',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  String _artworkFileName(String id) {
    final bytes = utf8.encode(id);
    var hash = 0xcbf29ce484222325;
    for (final byte in bytes) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return '${hash.toRadixString(16)}.img';
  }

  Future<List<Track>> loadTracks() async {
    String? raw;
    final file = await _libraryFile();

    if (await file.exists()) {
      try {
        raw = await file.readAsString();
      } catch (_) {
        raw = null;
      }
    }

    // One-time migration from the old SharedPreferences library.
    if (raw == null || raw.isEmpty) {
      final p = await SharedPreferences.getInstance();
      raw = p.getString(_tracksKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          await _writeLibraryFile(file, raw);
        } catch (_) {
          // Keep using the legacy copy if migration cannot be written yet.
        }
      }
    }

    if (raw == null || raw.isEmpty) return [];

    try {
      if (Platform.isAndroid) {
        final rawSnapshot = raw;
        return await Isolate.run(() => _decodeTrackMetadata(rawSnapshot));
      }

      final list = jsonDecode(raw) as List;
      final artworkDirectory = await _artworkDirectory();
      final tracks = <Track>[];

      for (final entry in list) {
        final json = Map<String, dynamic>.from(entry as Map);
        Uint8List? artwork;

        // On Android the library must restore quickly even with 10k+ tracks.
        // Artwork loading is intentionally skipped here and can be handled
        // separately/lazily later.
        final id = json['id'] as String;
        final artworkFile = File(
          '${artworkDirectory.path}${Platform.pathSeparator}${_artworkFileName(id)}',
        );

        if (await artworkFile.exists()) {
          artwork = await artworkFile.readAsBytes();
        } else if (json['artwork'] is String &&
            (json['artwork'] as String).isNotEmpty) {
          artwork = base64Decode(json['artwork'] as String);
        }

        tracks.add(_trackFromJson(json, artwork: artwork));
      }

      return tracks;
    } catch (_) {
      return [];
    }
  }

  Future<bool> hasAlbumArtwork(String albumKey) async {
    try {
      final directory = await _albumArtworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName('album:$albumKey')}',
      );
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> loadAlbumArtwork(String albumKey) async {
    try {
      final directory = await _albumArtworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName('album:$albumKey')}',
      );
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAlbumArtwork(String albumKey, Uint8List artwork) async {
    if (artwork.isEmpty) return;
    try {
      final directory = await _albumArtworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName('album:$albumKey')}',
      );
      await file.writeAsBytes(artwork, flush: false);
    } catch (_) {
      // Album artwork is optional; failures must not affect playback.
    }
  }

  Future<bool> hasArtwork(String id) async {
    try {
      final directory = await _artworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName(id)}',
      );
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  Future<Set<String>> loadArtworkMisses() async {
    try {
      final file = await _artworkMissesFile();
      if (!await file.exists()) return <String>{};
      final raw = await file.readAsString();
      if (raw.isEmpty) return <String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded.map((value) => value.toString()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> saveArtworkMisses(Set<String> ids) async {
    try {
      final file = await _artworkMissesFile();
      await _writeLibraryFile(file, jsonEncode(ids.toList(growable: false)));
    } catch (_) {
      // A miss cache is only an optimization.
    }
  }

  Future<Uint8List?> loadArtwork(String id) async {
    try {
      final directory = await _artworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName(id)}',
      );
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveArtwork(String id, Uint8List artwork) async {
    if (artwork.isEmpty) return;
    try {
      final directory = await _artworkDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_artworkFileName(id)}',
      );
      await file.writeAsBytes(artwork, flush: false);
    } catch (_) {
      // Artwork is optional; a failed cache write must not affect playback.
    }
  }

  Future<void> saveTracks(List<Track> tracks) {
    final snapshot = List<Track>.from(tracks);
    _trackSaveTail = _trackSaveTail
        .catchError((_) {})
        .then((_) => _saveTracksNow(snapshot));
    return _trackSaveTail;
  }

  Future<void> saveTrackMetadata(List<Track> tracks) {
    final snapshot = List<Track>.from(tracks);
    _trackSaveTail = _trackSaveTail
        .catchError((_) {})
        .then((_) => _saveTrackMetadataNow(snapshot));
    return _trackSaveTail;
  }

  Future<void> _saveTrackMetadataNow(List<Track> tracks) async {
    final snapshot = List<Track>.from(tracks);
    final raw = await Isolate.run(() => _encodeTrackMetadata(snapshot));
    final file = await _libraryFile();
    await _writeLibraryFile(file, raw);

    final p = await SharedPreferences.getInstance();
    await p.remove(_tracksKey);
  }

  Future<void> _saveTracksNow(List<Track> tracks) async {
    final artworkDirectory = await _artworkDirectory();
    final liveArtworkFiles = <String>{};

    for (final track in tracks) {
      final fileName = _artworkFileName(track.id);
      liveArtworkFiles.add(fileName);

      final artwork = track.artwork;
      if (artwork == null || artwork.isEmpty) continue;

      final file = File(
        '${artworkDirectory.path}${Platform.pathSeparator}$fileName',
      );

      if (!await file.exists()) {
        await file.writeAsBytes(artwork, flush: false);
      }
    }

    await for (final entity in artworkDirectory.list()) {
      if (entity is File &&
          entity.path.endsWith('.img') &&
          !liveArtworkFiles.contains(entity.uri.pathSegments.last)) {
        try {
          await entity.delete();
        } catch (_) {
          // A stale artwork file is harmless and can be retried next save.
        }
      }
    }

    await _saveTrackMetadataNow(tracks);
  }

  Future<void> _writeLibraryFile(File file, String raw) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(raw, flush: true);

    try {
      // Never delete the only valid library snapshot before replacement.
      // Windows may refuse to overwrite; the guarded fallback writes then.
      await temp.rename(file.path);
    } catch (_) {
      await file.writeAsString(raw, flush: true);
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {}
      }
    }
  }

  Future<Map<String, List<String>>> loadPlaylists() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_playlistsKey);
    if (raw == null) return {};
    try {
      final data = Map<String, dynamic>.from(jsonDecode(raw));
      return data.map((k, v) => MapEntry(k, List<String>.from(v as List)));
    } catch (_) {
      return {};
    }
  }

  Future<void> savePlaylists(Map<String, List<String>> playlists) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_playlistsKey, jsonEncode(playlists));
  }

  Future<Set<String>> loadSpinningTrackIds() async {
    final p = await SharedPreferences.getInstance();
    return (p.getStringList(_spinningTrackIdsKey) ?? const <String>[]).toSet();
  }

  Future<void> saveSpinningTrackIds(Set<String> ids) async {
    final p = await SharedPreferences.getInstance();
    final sorted = ids.toList(growable: false)..sort();
    await p.setStringList(_spinningTrackIdsKey, sorted);
  }

  Future<Map<String, Set<String>>> loadSpinningTrackPhases() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_spinningTrackPhasesKey);
    if (raw == null || raw.isEmpty) return <String, Set<String>>{};

    try {
      final decoded = Map<String, dynamic>.from(jsonDecode(raw));
      return decoded.map(
        (trackId, value) => MapEntry(
          trackId,
          (value as List).map((phase) => phase.toString()).toSet(),
        ),
      );
    } catch (_) {
      return <String, Set<String>>{};
    }
  }

  Future<void> saveSpinningTrackPhases(
    Map<String, Set<String>> phasesByTrackId,
  ) async {
    final p = await SharedPreferences.getInstance();
    final cleaned = <String, List<String>>{};

    for (final entry in phasesByTrackId.entries) {
      if (entry.value.isEmpty) continue;
      final phases = entry.value.toList(growable: false)..sort();
      cleaned[entry.key] = phases;
    }

    await p.setString(_spinningTrackPhasesKey, jsonEncode(cleaned));
  }

  Future<String?> loadSpinningTrainingProfile() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_spinningTrainingProfileKey);
  }

  Future<void> saveSpinningTrainingProfile(String profile) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_spinningTrainingProfileKey, profile);
  }

  Track _trackFromJson(
    Map<String, dynamic> j, {
    List<int>? artwork,
  }) =>
      _trackFromJsonStatic(j, artwork: artwork);
}
