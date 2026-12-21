import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/models/track.dart';
import 'package:mp3_by_glasi/services/library_duplicate_filter.dart';

void main() {
  Track song({
    required String path,
    String title = 'Across The River',
    String artist = 'Peter Gabriel',
    String album = 'So',
    int? durationSeconds = 281,
    bool bpmManual = false,
    double? bpm = 118,
  }) =>
      Track(
        id: path,
        path: path,
        title: title,
        artist: artist,
        album: album,
        duration: durationSeconds == null
            ? null
            : Duration(seconds: durationSeconds),
        bpm: bpm,
        bpmManual: bpmManual,
      );

  test('same song copied into different folders appears once', () {
    final one = song(path: '/Music/So/01 Across The River.mp3');
    final two = song(path: '/Backup/So/01 Across The River.mp3');
    final visible = LibraryDuplicateFilter.visibleTracks([one, two]);
    expect(visible, [one]);
  });

  test('manually corrected BPM copy is preferred without editing either', () {
    final plain = song(path: '/Music/Song.mp3', bpm: 90);
    final manual = song(
      path: '/Backup/Song.mp3',
      bpmManual: true,
      bpm: 118,
    );
    final visible = LibraryDuplicateFilter.visibleTracks([plain, manual]);
    expect(visible, [manual]);
    expect(plain.bpm, 90);
    expect(manual.bpm, 118);
  });

  test('different recording lengths remain separate', () {
    final short = song(path: '/A/song.mp3', durationSeconds: 281);
    final live = song(path: '/B/song.mp3', durationSeconds: 390);
    expect(LibraryDuplicateFilter.visibleTracks([short, live]), [short, live]);
  });

  test('different filenames or albums remain separate', () {
    final original = song(path: '/A/song.mp3');
    final remaster = song(path: '/B/song-remaster.mp3');
    final compilation = song(
      path: '/C/song.mp3',
      album: 'Best of',
    );
    expect(LibraryDuplicateFilter.visibleTracks([
      original, remaster, compilation,
    ]), [original, remaster, compilation]);
  });

  test('unknown duration does not collapse distinct physical files', () {
    final first = song(path: '/A/song.mp3', durationSeconds: null);
    final second = song(path: '/B/song.mp3', durationSeconds: null);
    expect(LibraryDuplicateFilter.visibleTracks([first, second]), [
      first, second,
    ]);
  });

  test('untagged files in separate folders are never collapsed', () {
    final first = song(path: '/A/song.mp3', artist: 'Unbekannt', album: 'Unbekannt');
    final second = song(path: '/B/song.mp3', artist: 'Unbekannt', album: 'Unbekannt');
    expect(LibraryDuplicateFilter.visibleTracks([first, second]), [first, second]);
  });

  test('duration is rounded instead of truncated', () {
    final first = song(path: '/A/song.mp3').copyWith(
      duration: const Duration(milliseconds: 280900));
    final second = song(path: '/B/song.mp3').copyWith(
      duration: const Duration(milliseconds: 281100));
    expect(LibraryDuplicateFilter.visibleTracks([first, second]), [first]);
  });

  test('repeated path is shown once even when metadata differs', () {
    final first = song(path: '/A/song.mp3');
    final second = song(path: '/A/song.mp3', title: 'different metadata');
    expect(LibraryDuplicateFilter.visibleTracks([first, second]), [first]);
  });
}
