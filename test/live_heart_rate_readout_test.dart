import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/heart_rate_sensor_service.dart';
import 'package:mp3_by_glasi/widgets/live_heart_rate_readout.dart';

void main() {
  final now = DateTime.utc(2026, 12, 26, 12);
  HeartRateSensorState reading(DateTime measuredAt) => HeartRateSensorState(
    status: HeartRateSensorStatus.connected, bpm: 143, measuredAt: measuredAt,
  );

  test('valid pulse is independent of HFmax; invalid or stale values are rejected', () {
    expect(freshLiveHeartRate(reading(now), consent: true, now: now), 143);
    expect(freshLiveHeartRate(reading(now), consent: false, now: now), isNull);
    expect(freshLiveHeartRate(reading(now.subtract(const Duration(seconds: 5))), consent: true, now: now), isNull);
    expect(freshLiveHeartRate(reading(now.add(const Duration(seconds: 1))), consent: true, now: now), isNull);
    expect(freshLiveHeartRate(const HeartRateSensorState.disconnected(), consent: true, now: now), isNull);
  });

  Future<void> pumpReadout(WidgetTester tester, HeartRateSensorState state,
      {required bool consent, int? max}) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: LiveHeartRateReadout(
      state: state, now: now, consent: consent, maxHeartRate: max,
    ))));
  }

  testWidgets('numeric live BPM appears even without configured HFmax', (tester) async {
    await pumpReadout(tester, reading(now), consent: true);
    expect(find.text('143 bpm'), findsOneWidget);
    expect(find.text('Live-Messung'), findsOneWidget);
  });

  testWidgets('numeric BPM and relative percent appear together when HFmax exists', (tester) async {
    await pumpReadout(tester, reading(now), consent: true, max: 180);
    expect(find.text('143 bpm'), findsOneWidget);
    expect(find.text('79 % HFmax'), findsOneWidget);
  });

  testWidgets('stale samples and revoked consent are not presented as live', (tester) async {
    await pumpReadout(tester, reading(now.subtract(const Duration(seconds: 5))), consent: true);
    expect(find.text('— bpm'), findsOneWidget);
    expect(find.text('Warte auf aktuellen Messwert'), findsOneWidget);
    await pumpReadout(tester, reading(now), consent: false);
    expect(find.text('143 bpm'), findsNothing);
    expect(find.text('Pulserfassung deaktiviert'), findsOneWidget);
  });
}
