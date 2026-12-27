import 'dart:io';

/// Only associate audio formats already handled by the player. MP4 is
/// intentionally omitted so a music player is not offered for video files.
class WindowsAudioFiles {
  static const extensions = {'.mp3', '.flac', '.wav', '.m4a', '.ogg', '.opus', '.ape', '.aif', '.aiff'};

  static bool supports(String path) {
    final dot = path.lastIndexOf('.');
    return dot >= 0 && extensions.contains(path.substring(dot).toLowerCase());
  }

  static Future<List<File>> existingFromArguments(Iterable<String> arguments) async {
    final files = <File>[];
    final seen = <String>{};
    for (final path in arguments) {
      if (path.isEmpty || path.startsWith('-') || !supports(path)) continue;
      final file = File(path);
      final key = file.absolute.path.toLowerCase();
      if (!seen.add(key)) continue;
      try {
        if (await file.exists()) files.add(file);
      } catch (_) {
        // Ignore inaccessible paths, rather than importing a broken entry.
      }
    }
    return files;
  }
}
