import 'dart:io';
import 'package:just_audio/just_audio.dart';

/// Feed the Windows decoder through just_audio's loopback HTTP proxy.
/// Dart opens the original SMB file and serves only the requested byte range.
/// Nothing is uploaded or copied into the library.
class WindowsNetworkAudioSource extends StreamAudioSource {
  final File file;
  WindowsNetworkAudioSource(this.file);

  static bool isUncPath(String path) =>
      path.startsWith(r'\\') || path.startsWith('//');

  static String contentTypeFor(String path) {
    final dot = path.lastIndexOf('.');
    final extension = dot < 0 ? '' : path.substring(dot).toLowerCase();
    return switch (extension) {
      '.mp3' => 'audio/mpeg',
      '.flac' => 'audio/flac',
      '.wav' => 'audio/wav',
      '.m4a' || '.mp4' => 'audio/mp4',
      '.ogg' || '.opus' => 'audio/ogg',
      '.aif' || '.aiff' => 'audio/aiff',
      '.ape' => 'audio/ape',
      _ => 'application/octet-stream',
    };
  }

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final length = await file.length();
    final offset = start ?? 0;
    final limit = end ?? length;
    if (offset < 0 || offset > length || limit < offset) {
      throw RangeError('Invalid audio byte range');
    }
    final boundedEnd = limit.clamp(offset, length).toInt();
    return StreamAudioResponse(
      sourceLength: length,
      contentLength: boundedEnd - offset,
      offset: offset,
      stream: file.openRead(offset, boundedEnd),
      contentType: contentTypeFor(file.path),
    );
  }
}
