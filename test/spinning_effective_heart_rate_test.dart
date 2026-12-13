import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/spinning_playlist_service.dart';

void main() {
  group('Spinning effective heart-rate target', () {
    const build = (min: 65, max: 69);

    test('without overrides keeps the phase HF range', () {
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(phaseRange: build),
        (min: 65, max: 69),
      );
    });

    test('manual target cannot raise a lower phase limit', () {
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(
          phaseRange: build,
          manualMaxPercent: 95,
        ),
        (min: 65, max: 69),
      );
    });

    test('track limit cannot raise a lower phase limit', () {
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(
          phaseRange: build,
          trackMaxPercent: 90,
        ),
        (min: 65, max: 69),
      );
    });

    test('lower manual limit caps the displayed range', () {
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(
          phaseRange: (min: 70, max: 79),
          manualMaxPercent: 65,
        ),
        (min: 65, max: 65),
      );
    });

    test('lower of track and manual ceilings wins', () {
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(
          phaseRange: (min: 70, max: 90),
          trackMaxPercent: 82,
          manualMaxPercent: 76,
        ),
        (min: 70, max: 76),
      );
      expect(
        SpinningPlaylistService.effectiveHeartRateRange(
          phaseRange: (min: 70, max: 90),
          trackMaxPercent: 74,
          manualMaxPercent: 85,
        ),
        (min: 70, max: 74),
      );
    });
  });
}
