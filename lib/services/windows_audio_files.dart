import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import '../models/track.dart';

class WindowsAudioFiles {
  static const extensions = {'.mp3', '.flac', '.wav', '.m4a', '.ogg', '.opus', '.ape', '.aif', '.aiff'};

  static String normalizeArgument(String value) {
    // Preserve spaces and UNC separators in the actual file name.
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    if (value.toLowerCase().startsWith('file:')) {
      try { return Uri.parse(value).toFilePath(windows: true); } catch (_) {}
    }
    return value;
  }

  static bool supports(String path) {
    final dot = path.lastIndexOf('.');
    return dot >= 0 && extensions.contains(path.substring(dot).toLowerCase());
  }

  static List<String> audioArguments(Iterable<String> arguments) =>
      arguments.map(normalizeArgument)
          .where((path) => !path.startsWith('-') && supports(path)).toList();

  // The Flutter runner normally forwards argv. Fall back to the original
  // Unicode process command line if the engine supplies no audio arguments.
  static List<String> startupArguments(List<String> arguments) {
    final forwarded = audioArguments(arguments);
    if (forwarded.isNotEmpty || !Platform.isWindows) return forwarded;
    try { return audioArguments(_nativeArguments()); } catch (_) { return forwarded; }
  }

  static List<String> _nativeArguments() {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final shell = DynamicLibrary.open('shell32.dll');
    final getCommandLine = kernel.lookupFunction<
        Pointer<Utf16> Function(), Pointer<Utf16> Function()>('GetCommandLineW');
    final parse = shell.lookupFunction<
        Pointer<Pointer<Utf16>> Function(Pointer<Utf16>, Pointer<Int32>),
        Pointer<Pointer<Utf16>> Function(Pointer<Utf16>, Pointer<Int32>)>('CommandLineToArgvW');
    final localFree = kernel.lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)>('LocalFree');
    final count = calloc<Int32>();
    final argv = parse(getCommandLine(), count);
    try {
      if (argv == nullptr) return const [];
      return [for (var index = 1; index < count.value; index++) argv[index].toDartString()];
    } finally {
      if (argv != nullptr) localFree(argv.cast<Void>());
      calloc.free(count);
    }
  }

  static Future<List<File>> existingFromArguments(Iterable<String> arguments) async {
    final files = <File>[];
    final seen = <String>{};
    for (final path in audioArguments(arguments)) {
      final file = File(path);
      final key = file.absolute.path.toLowerCase();
      if (!seen.add(key)) continue;
      try {
        if (await file.exists()) files.add(file);
      } catch (_) {
        // Ignore inaccessible paths.
      }
    }
    return files;
  }

  // A playable queue entry is independent of library and metadata imports.
  static Track provisionalTrack(File file) {
    final name = file.path.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    return Track(
      id: file.path, path: file.path,
      title: dot > 0 ? name.substring(0, dot) : name,
    );
  }
}
