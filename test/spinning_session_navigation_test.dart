import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/audio_player_service.dart';

void main() {
  test('failed final session track cannot repeat indefinitely', () {
    final attempted = <int>{};
    expect(AudioPlayerService.canAttemptSessionTarget(4, 5, attempted), isTrue);
    attempted.add(4);
    expect(AudioPlayerService.canAttemptSessionTarget(4, 5, attempted), isFalse);
  });

  test('only valid untried successors can be loaded', () {
    final attempted = <int>{1, 2};
    expect(AudioPlayerService.canAttemptSessionTarget(3, 5, attempted), isTrue);
    expect(AudioPlayerService.canAttemptSessionTarget(2, 5, attempted), isFalse);
    for (final target in <int?>[null, -1, 5, 6]) {
      expect(AudioPlayerService.canAttemptSessionTarget(target, 5, attempted), isFalse);
    }
  });
}
