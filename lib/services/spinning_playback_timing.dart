import '../models/track.dart';

/// Estimate one uninterrupted pass through a queue. The player's auto-fade
/// trigger uses source position, not wall-clock seconds. Loading delays,
/// manual skips, pauses and timed-session repeats are not predictable.
class SpinningPlaybackTiming {
  final double crossfadeSeconds;
  final double speed;
  const SpinningPlaybackTiming({this.crossfadeSeconds = 0, this.speed = 1});

  int get _fadeMs => crossfadeSeconds.isFinite
      ? (crossfadeSeconds.clamp(0, 12) * 1000).round() : 0;
  double get _speed => speed.isFinite && speed > 0 ? speed : 1;

  int sourceOverlapMs(Track track, {required bool hasNext}) {
    final ms = track.duration?.inMilliseconds ?? 0;
    final fade = _fadeMs;
    // Same short-track guard as AudioPlayerService._checkAutomaticCrossfade.
    return hasNext && fade > 0 && ms > fade + 2000 ? fade : 0;
  }

  int sourceContributionMs(Track track, {required bool hasNext}) {
    final ms = track.duration?.inMilliseconds ?? 0;
    if (ms <= 0) return 0;
    return ms - sourceOverlapMs(track, hasNext: hasNext);
  }

  int sourceTotalMs(List<Track> tracks) {
    var total = 0;
    for (var i = 0; i < tracks.length; i++) {
      total += sourceContributionMs(tracks[i], hasNext: i + 1 < tracks.length);
    }
    return total;
  }

  Duration playbackFromSourceMs(int ms) =>
      Duration(milliseconds: (ms / _speed).round());

  Duration estimate(List<Track> tracks) => playbackFromSourceMs(sourceTotalMs(tracks));

  Duration crossfadeSavings(List<Track> tracks) {
    var overlap = 0;
    for (var i = 0; i < tracks.length; i++) {
      overlap += sourceOverlapMs(tracks[i], hasNext: i + 1 < tracks.length);
    }
    return playbackFromSourceMs(overlap);
  }

  /// Update a precomputed source total in O(1), including changes to the
  /// last-track boundary. Used by the one-song adjustment search.
  int sourceTotalAfterEdit(List<Track> tracks, int total, int index, {
    Track? add, bool remove = false,
  }) {
    final hasNext = index + 1 < tracks.length;
    var result = total;
    if (remove) {
      result -= sourceContributionMs(tracks[index], hasNext: hasNext);
      if (add != null) {
        result += sourceContributionMs(add, hasNext: hasNext);
      } else if (!hasNext && index > 0) {
        // The previous track is now last, so its overlap disappears.
        result += sourceOverlapMs(tracks[index - 1], hasNext: true);
      }
    } else if (add != null) {
      // An insertion appends immediately after index.
      if (!hasNext) {
        result -= sourceOverlapMs(tracks[index], hasNext: true);
      }
      result += sourceContributionMs(add, hasNext: hasNext);
    }
    return result;
  }
}
