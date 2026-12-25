import 'dart:typed_data';

class Track {
  final String id;
  final String path;
  final String title;
  final String artist;
  final String album;
  final int? year;
  final int? trackNumber;
  final Duration? duration;
  final int? sourceModifiedMs;
  final int? sourceSize;
  final double? bpm;
  final double? bpmConfidence;
  final bool bpmManual;
  final Uint8List? artwork;

  const Track({
    required this.id, required this.path, required this.title,
    this.artist = 'Unbekannt', this.album = 'Unbekannt',
    this.year, this.trackNumber, this.duration, this.bpm, this.bpmConfidence,
    this.sourceModifiedMs, this.sourceSize,
    this.bpmManual = false, this.artwork,
  });

  /// Whether an asynchronous analysis still refers to this recording.
  /// BPM and artwork updates do not change its identity.
  bool sameAudioSourceAs(Track other) =>
      id == other.id && path == other.path &&
      sourceModifiedMs == other.sourceModifiedMs && sourceSize == other.sourceSize &&
      title == other.title && artist == other.artist && album == other.album &&
      duration == other.duration;

  Track copyWith({String? title, String? artist, String? album, int? year,
      int? trackNumber, Duration? duration, double? bpm, double? bpmConfidence,
      bool? bpmManual, Uint8List? artwork, bool clearArtwork = false,
      int? sourceModifiedMs, int? sourceSize}) => Track(
    id: id, path: path, title: title ?? this.title,
    artist: artist ?? this.artist, album: album ?? this.album,
    year: year ?? this.year, trackNumber: trackNumber ?? this.trackNumber,
    duration: duration ?? this.duration,
    sourceModifiedMs: sourceModifiedMs ?? this.sourceModifiedMs,
    sourceSize: sourceSize ?? this.sourceSize,
    bpm: bpm ?? this.bpm, bpmConfidence: bpmConfidence ?? this.bpmConfidence,
    bpmManual: bpmManual ?? this.bpmManual,
    artwork: clearArtwork ? null : (artwork ?? this.artwork),
  );
}
