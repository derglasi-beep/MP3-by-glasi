import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/spinning_session_history_service.dart';
import 'package:mp3_by_glasi/widgets/spinning_history_heart_rate_chart.dart';

void main() {
  testWidgets('old training history reports missing timeline truthfully',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SpinningHistoryHeartRateChart(
            samples: [],
            durationSeconds: 2400,
            averageHeartRate: 134,
          ),
        ),
      ),
    );
    expect(find.textContaining('kein zeitlicher Pulsverlauf'), findsOneWidget);
    expect(find.text('Pulsverlauf'), findsNothing);
  });

  testWidgets('real recorded pulse samples render a chart and duration',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(12),
            child: SpinningHistoryHeartRateChart(
              samples: [
                SpinningHeartRateSample(secondsFromStart: 5, bpm: 115),
                SpinningHeartRateSample(secondsFromStart: 10, bpm: 123),
                SpinningHeartRateSample(secondsFromStart: 60, bpm: 140),
              ],
              durationSeconds: 3600,
              averageHeartRate: 126,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Pulsverlauf'), findsOneWidget);
    expect(find.text('3 Messpunkte'), findsOneWidget);
    expect(find.text('60:00'), findsOneWidget);
    expect(find.textContaining('Lücken sichtbar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
