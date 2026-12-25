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

  test('pulse statistics reject stale or pre-pause measurements', () {
    final now = DateTime.utc(2026, 12, 20, 20, 0, 10);
    final resumed = now.subtract(const Duration(seconds: 2));
    bool valid(int? bpm, DateTime? at) =>
        SpinningSessionController.isUsableHeartRate(
          bpm: bpm,
          measuredAt: at,
          now: now,
          runningSince: resumed,
        );
    expect(valid(140, now), isTrue);
    expect(valid(140, resumed), isTrue);
    expect(valid(140, resumed.subtract(const Duration(seconds: 1))), isFalse);
    expect(valid(140, now.add(const Duration(seconds: 1))), isFalse);
    expect(valid(140, null), isFalse);
    for (final bpm in [null, 0, -1, 255, 300]) {
      expect(valid(bpm, now), isFalse);
    }
    expect(
      SpinningSessionController.isUsableHeartRate(
        bpm: 140,
        measuredAt: now.subtract(const Duration(seconds: 5)),
        now: now,
        runningSince: now.subtract(const Duration(minutes: 5)),
      ),
      isFalse,
    );
  });
}
