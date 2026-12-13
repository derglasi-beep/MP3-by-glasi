import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/spinning_session_history_service.dart';

/// Displays only real sensor readings recorded during a Spinning session.
/// Missing sensor data creates a gap instead of a fabricated continuous pulse.
class SpinningHistoryHeartRateChart extends StatelessWidget {
  final List<SpinningHeartRateSample> samples;
  final int durationSeconds;
  final int? averageHeartRate;

  const SpinningHistoryHeartRateChart({
    super.key,
    required this.samples,
    required this.durationSeconds,
    required this.averageHeartRate,
  });

  @override
  Widget build(BuildContext context) {
    final valid = samples
        .where((sample) =>
            sample.secondsFromStart >= 0 &&
            sample.secondsFromStart <= durationSeconds &&
            sample.bpm > 0 &&
            sample.bpm < 255)
        .toList()
      ..sort((a, b) => a.secondsFromStart.compareTo(b.secondsFromStart));

    if (valid.isEmpty) {
      return Text(
        'Für diese Session liegt kein zeitlicher Pulsverlauf vor. '
        'Neue Trainings mit verbundenem HF-Sensor zeichnen echte '
        'Pulswerte für die Kurve auf.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }

    final colors = Theme.of(context).colorScheme;
    final maxBpm = valid.map((sample) => sample.bpm).reduce(math.max);
    final minBpm = valid.map((sample) => sample.bpm).reduce(math.min);
    final lower = math.max(0, ((minBpm - 15) ~/ 10) * 10);
    final upper = ((maxBpm + 15) / 10).ceil() * 10;
    final duration = Duration(seconds: durationSeconds);
    String clock(int seconds) {
      final minutes = seconds ~/ 60;
      final secs = seconds % 60;
      return '${minutes.toString().padLeft(2, '0')}:'
          '${secs.toString().padLeft(2, '0')}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Pulsverlauf',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const Spacer(),
            Text(
              '${valid.length} Messpunkte',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 150,
          width: double.infinity,
          child: CustomPaint(
            painter: _RecordedPulsePainter(
              samples: valid,
              durationSeconds: math.max(1, durationSeconds),
              minBpm: lower,
              maxBpm: math.max(lower + 10, upper),
              averageHeartRate: averageHeartRate,
              lineColor: colors.error,
              gridColor: colors.outlineVariant,
              averageColor: colors.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('00:00', style: Theme.of(context).textTheme.labelSmall),
            Text(
              clock(duration.inSeconds ~/ 2),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            Text(
              clock(duration.inSeconds),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Nur gemessene HF-Werte. Verbindungsunterbrechungen bleiben '
          'als Lücken sichtbar.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _RecordedPulsePainter extends CustomPainter {
  final List<SpinningHeartRateSample> samples;
  final int durationSeconds;
  final int minBpm;
  final int maxBpm;
  final int? averageHeartRate;
  final Color lineColor;
  final Color gridColor;
  final Color averageColor;

  const _RecordedPulsePainter({
    required this.samples,
    required this.durationSeconds,
    required this.minBpm,
    required this.maxBpm,
    required this.averageHeartRate,
    required this.lineColor,
    required this.gridColor,
    required this.averageColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 44 || size.height <= 20 || samples.isEmpty) return;
    const left = 35.0;
    const right = 5.0;
    const top = 7.0;
    const bottom = 5.0;
    final width = size.width - left - right;
    final height = size.height - top - bottom;

    double x(int seconds) => left +
        seconds.clamp(0, durationSeconds) / durationSeconds * width;
    double y(int bpm) => top +
        (1 - (bpm - minBpm) / (maxBpm - minBpm)) * height;

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    final labelStyle = TextStyle(fontSize: 10, color: averageColor);
    for (final bpm in [minBpm, (minBpm + maxBpm) ~/ 2, maxBpm]) {
      final py = y(bpm);
      canvas.drawLine(Offset(left, py), Offset(size.width - right, py), grid);
      final label = TextPainter(
        text: TextSpan(text: '$bpm', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(0, py - label.height / 2));
    }

    final average = averageHeartRate;
    if (average != null && average >= minBpm && average <= maxBpm) {
      final line = Paint()
        ..color = averageColor.withValues(alpha: .75)
        ..strokeWidth = 1;
      final py = y(average);
      canvas.drawLine(Offset(left, py), Offset(size.width - right, py), line);
    }

    final stroke = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final dot = Paint()..color = lineColor;
    final trace = Path();
    var drawing = false;
    SpinningHeartRateSample? previous;
    for (final sample in samples) {
      final point = Offset(x(sample.secondsFromStart), y(sample.bpm));
      // Sampling is normally every 5 s; never bridge gaps >15 s.
      if (previous == null ||
          sample.secondsFromStart - previous.secondsFromStart > 15 ||
          sample.secondsFromStart <= previous.secondsFromStart) {
        if (drawing) canvas.drawPath(trace, stroke);
        trace.reset();
        trace.moveTo(point.dx, point.dy);
        drawing = true;
        canvas.drawCircle(point, 2, dot);
      } else {
        trace.lineTo(point.dx, point.dy);
      }
      previous = sample;
    }
    if (drawing) canvas.drawPath(trace, stroke);
  }

  @override
  bool shouldRepaint(covariant _RecordedPulsePainter old) =>
      old.samples != samples ||
      old.durationSeconds != durationSeconds ||
      old.minBpm != minBpm ||
      old.maxBpm != maxBpm ||
      old.averageHeartRate != averageHeartRate ||
      old.lineColor != lineColor ||
      old.gridColor != gridColor ||
      old.averageColor != averageColor;
}
