import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// On mobile, the system document picker writes bytes to the chosen URI.
/// On desktop, the picker returns a file path; the app writes the payload.
class ExportFileService {
  static Future<String?> save({
    required String dialogTitle,
    required String fileName,
    required String extension,
    required Uint8List bytes,
  }) => saveBytes(
    bytes: bytes,
    writeToPath: Platform.isWindows || Platform.isLinux || Platform.isMacOS,
    pickPath: (payload) => FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: [extension],
      bytes: payload,
    ),
  );

  static Future<String?> saveBytes({
    required Uint8List bytes,
    required bool writeToPath,
    required Future<String?> Function(Uint8List) pickPath,
  }) async {
    final path = await pickPath(bytes);
    if (path == null || path.isEmpty) return null;
    if (writeToPath) {
      await File(path).writeAsBytes(bytes, flush: true);
    }
    return path;
  }
}
