import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/models/track.dart';

void main() {
  const snapshot = Track(
    id: 'song', path: '/music/song.mp3', title: 'Song',
    duration: Duration(seconds: 180), sourceModifiedMs: 100, sourceSize: 500,
  );

  test('BPM edits are not a change to the recording', () {
    expect(snapshot.sameAudioSourceAs(snapshot.copyWith(bpm: 120, bpmManual: true)), isTrue);
  });

  test('changed file fingerprint or metadata invalidates in-flight results', () {
    expect(snapshot.sameAudioSourceAs(snapshot.copyWith(sourceModifiedMs: 200)), isFalse);
    expect(snapshot.sameAudioSourceAs(snapshot.copyWith(sourceSize: 900)), isFalse);
    expect(snapshot.sameAudioSourceAs(snapshot.copyWith(title: 'New song')), isFalse);
    expect(snapshot.sameAudioSourceAs(snapshot.copyWith(duration: const Duration(seconds: 200))), isFalse);
  });
}
