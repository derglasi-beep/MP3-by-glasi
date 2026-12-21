import '../models/track.dart';

/// Only collapse likely *identical copies* in the visible song list.
/// Never delete or rewrite persisted tracks, playlists, or manually set BPM.
class LibraryDuplicateFilter {
  static String _keyText(String text) =>
      text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static String? duplicateKey(Track track) {
    final duration = track.duration;
    // Without a trustworthy duration we cannot distinguish edits or
    // different recordings that happen to share the same metadata.
    if (duration == null || duration.inMilliseconds <= 0) return null;
    final fileName = track.path
        .replaceAll('\\', '/')
        .split('/')
        .last
        .toLowerCase();
    if (fileName.isEmpty) return null;
    final title = _keyText(track.title);
    final artist = _keyText(track.artist);
    final album = _keyText(track.album);
    const unknown = {'', 'unbekannt', 'unknown', '<unknown>'};
    if (unknown.contains(title) || unknown.contains(artist) ||
        unknown.contains(album)) return null;
    // Duration is rounded to full seconds, avoiding differences between
    // MediaStore and metadata readers for a single physical audio copy.
    final seconds = (duration.inMilliseconds / 1000).round();
    return '$title\u0000$artist\u0000$album\u0000$fileName\u0000$seconds';
  }

  /// Keep the first visible copy, except when another has manually adjusted
  /// BPM; in that case prefer the user's manually corrected version.
  static List<Track> visibleTracks(Iterable<Track> candidates) {
    final visible = <Track>[];
    final seen = <String, int>{};
    final paths = <String>{};
    for (final track in candidates) {
      // The exact same path must never be shown twice, even if metadata
      // differs due to an old scan snapshot.
      final path = track.path.replaceAll('\\', '/');
      if (!paths.add(path)) continue;

      final key = duplicateKey(track);
      if (key == null) {
        visible.add(track);
        continue;
      }
      final previousIndex = seen[key];
      if (previousIndex == null) {
        seen[key] = visible.length;
        visible.add(track);
      } else {
        final previous = visible[previousIndex];
        if (track.bpmManual && !previous.bpmManual) {
          visible[previousIndex] = track;
        }
      }
    }
    return visible;
  }
}
