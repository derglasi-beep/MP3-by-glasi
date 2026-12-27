import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/music_scanner.dart';
import 'package:mp3_by_glasi/services/windows_audio_files.dart';
import 'package:mp3_by_glasi/services/windows_network_audio_source.dart';
import 'package:mp3_by_glasi/services/windows_single_instance.dart';
import 'package:mp3_by_glasi/services/windows_native_inbox.dart';

void main() {
  test('Windows associations offer supported audio formats, not video', () {
    expect(WindowsAudioFiles.supports(r'C:\Music\A SONG.MP3'), isTrue);
    expect(WindowsAudioFiles.supports(r'C:\Music\Track.FLAC'), isTrue);
    expect(WindowsAudioFiles.supports('video.mp4'), isFalse);
    expect(WindowsAudioFiles.supports('document.pdf'), isFalse);
    expect(MusicScanner.extensions.containsAll(WindowsAudioFiles.extensions), isTrue);
  });

  test('Explorer arguments retain existing paths and order, ignoring duplicates', () async {
    final dir = await Directory.systemTemp.createTemp('glasi-open-');
    try {
      final a = File('${dir.path}${Platform.pathSeparator}Z track.mp3');
      final b = File('${dir.path}${Platform.pathSeparator}A track.FLAC');
      final invalid = File('${dir.path}${Platform.pathSeparator}video.mp4');
      await a.writeAsBytes([0]);
      await b.writeAsBytes([0]);
      await invalid.writeAsBytes([0]);
      final files = await WindowsAudioFiles.existingFromArguments([
        a.path, '--flag', b.path, a.path, invalid.path,
        '${dir.path}${Platform.pathSeparator}missing.mp3',
      ]);
      expect(files.map((file) => file.path), [a.path, b.path]);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('UNC and quoted Explorer arguments keep spaces and Unicode intact', () {
    const unc = r'\\MYNAS\Musik\Ein Album\ 01 - Über den Wolken.mp3';
    expect(WindowsAudioFiles.audioArguments([unc, '"$unc"', '--flag']),
        [unc, unc]);
    // Dart URI canonicalization lowercases the server name; share and file stay intact.
    expect(WindowsAudioFiles.normalizeArgument('file://MYNAS/Musik/Ein%20Album/01.mp3'),
        r'\\mynas\Musik\Ein Album\01.mp3');
    final track = WindowsAudioFiles.provisionalTrack(File(unc));
    expect(track.path, unc);
    expect(track.title, ' 01 - Über den Wolken');
  });

  test('Network stream detects UNC paths and preserves byte range seeking', () async {
    expect(WindowsNetworkAudioSource.isUncPath(r'\\NAS\Music\ Track.mp3'), isTrue);
    expect(WindowsNetworkAudioSource.isUncPath('//NAS/Music/Track.mp3'), isTrue);
    expect(WindowsNetworkAudioSource.isUncPath(r'C:\Music\Track.mp3'), isFalse);
    final dir = await Directory.systemTemp.createTemp('glasi-stream-');
    try {
      final file = File(dir.path + Platform.pathSeparator + 'test.MP3');
      await file.writeAsBytes([0, 1, 2, 3, 4, 5]);
      final source = WindowsNetworkAudioSource(file);
      final full = await source.request();
      expect(full.sourceLength, 6);
      expect(full.contentLength, 6);
      expect(full.contentType, 'audio/mpeg');
      expect(await full.stream.expand((chunk) => chunk).toList(), [0, 1, 2, 3, 4, 5]);
      final range = await source.request(2, 5);
      expect(range.offset, 2);
      expect(range.contentLength, 3);
      expect(await range.stream.expand((chunk) => chunk).toList(), [2, 3, 4]);
      expect(WindowsNetworkAudioSource.contentTypeFor('track.FLAC'), 'audio/flac');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('Single instance buffers and forwards Explorer requests exactly once', () async {
    final directory = await Directory.systemTemp.createTemp('glasi-instance-');
    final host = await WindowsSingleInstance.start(directory, []);
    expect(host, isNotNull);
    try {
      const first = r'\\NAS\Musik\ 01 - Über den Wolken.mp3';
      const second = r'C:\Music\A song.mp3';
      expect(await WindowsSingleInstance.forward(directory, [first], requestId: 'first'), isTrue);
      expect(await WindowsSingleInstance.forward(directory, [first], requestId: 'first'), isTrue);
      expect(await WindowsSingleInstance.forward(directory, [second], requestId: 'second'), isTrue);
      expect(await host!.files.take(2).toList(), [[first], [second]]);
    } finally {
      await host!.close();
      await directory.delete(recursive: true);
    }
  });

  test('Native inbox forwards completed requests in order, ignores partial writes', () async {
    final directory = await Directory.systemTemp.createTemp('glasi-native-inbox-');
    final inbox = WindowsNativeInbox(directory);
    try {
      const first = r'\\NAS\Music\ 01 - Über den Wolken.mp3';
      const second = r'C:\Music\A song.mp3';
      await File(directory.path + Platform.pathSeparator + '001.ready').writeAsString('$first\n');
      await File(directory.path + Platform.pathSeparator + '002.tmp').writeAsString('$second\n');
      await File(directory.path + Platform.pathSeparator + '003.ready').writeAsString('$second\n');
      final requests = await inbox.files.take(2).toList().timeout(const Duration(seconds: 5));
      expect(requests, [[first], [second]]);
      expect(await File(directory.path + Platform.pathSeparator + '002.tmp').exists(), isTrue);
    } finally {
      inbox.close();
      await directory.delete(recursive: true);
    }
  });

  test('MSIX and EXE installer register the same supported audio types', () {
    final manifest = File('installer/windows/msix/AppxManifest.xml').readAsStringSync();
    final installer = File('installer/windows/mp3_by_glasi.iss').readAsStringSync();
    final msixTypes = RegExp(r'<uap:FileType>(\.[a-z0-9]+)</uap:FileType>')
        .allMatches(manifest).map((match) => match.group(1)!).toSet();
    final installerTypes = RegExp(r'Capabilities\\FileAssociations"; ValueType: string; ValueName: "(\.[a-z0-9]+)"')
        .allMatches(installer).map((match) => match.group(1)!).toSet();
    expect(msixTypes, WindowsAudioFiles.extensions);
    expect(installerTypes, WindowsAudioFiles.extensions);
    expect(installer.contains('Software\\RegisteredApplications'), isTrue);
    expect(manifest.contains('MultiSelectModel="Player"'), isTrue);
  });
}
