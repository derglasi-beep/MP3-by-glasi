import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/export_file_service.dart';

void main() {
  test('desktop export writes the exact selected payload', () async {
    final directory = await Directory.systemTemp.createTemp('glasi-export-');
    addTearDown(() => directory.delete(recursive: true));
    final bytes = Uint8List.fromList([0, 0xEF, 0xBB, 0xBF, 255]);
    for (final extension in ['csv', 'json', 'fit', 'tcx']) {
      final file = File('${directory.path}${Platform.pathSeparator}test.$extension');
      final path = await ExportFileService.saveBytes(
        bytes: bytes,
        writeToPath: true,
        pickPath: (payload) async {
          expect(payload, orderedEquals(bytes));
          return file.path;
        },
      );
      expect(path, file.path);
      expect(await file.readAsBytes(), orderedEquals(bytes));
    }
  });

  test('mobile picker owns the write and cancellation returns null', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final path = await ExportFileService.saveBytes(
      bytes: bytes,
      writeToPath: false,
      pickPath: (payload) async {
        expect(payload, orderedEquals(bytes));
        return 'content://documents/export';
      },
    );
    expect(path, 'content://documents/export');
    expect(await ExportFileService.saveBytes(
      bytes: bytes,
      writeToPath: true,
      pickPath: (_) async => null,
    ), isNull);
  });
}
