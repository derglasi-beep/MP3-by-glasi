import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mp3_by_glasi/services/spinning_session_controller.dart';

void main() {
  test('training clock advances only during ready audio playback', () {
    expect(
      SpinningSessionController.shouldAdvanceTrainingClock(
        true, ProcessingState.ready,
      ),
      isTrue,
    );
    for (final state in [
      ProcessingState.idle,
      ProcessingState.loading,
      ProcessingState.buffering,
      ProcessingState.completed,
    ]) {
      expect(
        SpinningSessionController.shouldAdvanceTrainingClock(true, state),
        isFalse,
        reason: 'Must not count non-ready audio state $state',
      );
    }
    expect(
      SpinningSessionController.shouldAdvanceTrainingClock(
        false, ProcessingState.ready,
      ),
      isFalse,
      reason: 'Manually paused playback must not count training seconds',
    );
  });
}
