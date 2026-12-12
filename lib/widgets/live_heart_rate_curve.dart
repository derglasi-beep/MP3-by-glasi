import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/spinning_session_controller.dart';

/// Displays the *target* heart-rate history, not BLE sensor measurements.
/// Recorded points are immutable once their timestamp has passed.
class LiveHeartRateCurve extends StatefulWidget {
  final SpinningSessionController session;
  final int baselinePercent;
  final int? manualPercent;
  final int Function(Duration) plannedPercentAt;
  final ValueChanged<int?> onManualPercentChanged;

  const LiveHeartRateCurve({
    super.key,
    required this.session,
    required this.baselinePercent,
    required this.manualPercent,
    required this.plannedPercentAt,
    required this.onManualPercentChanged,
  });

  @override
  State<LiveHeartRateCurve> createState() => _LiveHeartRateCurveState();
}

class _LiveHeartRateCurveState extends State<LiveHeartRateCurve> {
  final List<({double seconds, double percent})> _history = [];
  Timer? _timer;
  double? _lastPercent;

  @override
  void initState() {
    super.initState();
    _lastPercent = _target.toDouble();
    _record();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || widget.session.ended) return;
      if (widget.session.isRunning) _record();
      if (mounted) setState(() {});
    });
  }

  int get _target => widget.manualPercent ?? widget.baselinePercent;

  void _record() {
    final time = widget.session.elapsed.inMilliseconds / 1000.0;
    if (_history.isNotEmpty && time <= _history.last.seconds) return;
    final previous = _lastPercent ?? _target.toDouble();
    // About eight seconds of smoothing, but never modify an old sample.
    final updated = previous + (_target - previous) * (1 - math.exp(-1 / 8));
    _lastPercent = updated;
    _history.add((seconds: time, percent: updated));
    // Keep a rolling memory bound even for very long manual sessions.
    if (_history.length > 7200) _history.removeAt(0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !widget.session.completed && !widget.session.ended;
    final target = _target.clamp(40, 100);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('HF-Zielkurve · live',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Letzte 2 Min. · nächste 90 Sek. als Vorschau mit geplanten Phasen',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 150,
              width: double.infinity,
              child: CustomPaint(
                painter: _HeartRateCurvePainter(
                  history: List.of(_history),
                  elapsed: widget.session.elapsed.inMilliseconds / 1000.0,
                  total: widget.session.plan.duration.inMilliseconds / 1000.0,
                  target: target.toDouble(),
                  plannedPercentAt: widget.plannedPercentAt,
                  manualOverride: widget.manualPercent != null,
                  color: Theme.of(context).colorScheme.primary,
                  gridColor: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            Row(
              children: [
                const Icon(Icons.favorite_outline, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('HF-Ziel: $target % HFmax')),
                if (widget.manualPercent != null)
                  TextButton(
                    onPressed: enabled
                        ? () => widget.onManualPercentChanged(null)
                        : null,
                    child: const Text('Automatisch'),
                  ),
              ],
            ),
            Slider(
              value: target.toDouble(),
              min: 40,
              max: 100,
              divisions: 60,
              label: '$target %',
              onChanged: enabled
                  ? (value) => widget.onManualPercentChanged(value.round())
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _HeartRateCurvePainter extends CustomPainter {
  final List<({double seconds, double percent})> history;
  final double elapsed;
  final double total;
  final double target;
  final int Function(Duration) plannedPercentAt;
  final bool manualOverride;
  final Color color;
  final Color gridColor;

  const _HeartRateCurvePainter({
    required this.history,
    required this.elapsed,
    required this.total,
    required this.target,
    required this.plannedPercentAt,
    required this.manualOverride,
    required this.color,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const left = 30.0;
    const bottom = 16.0;
    const top = 8.0;
    final width = math.max(1.0, size.width - left - 6);
    final height = math.max(1.0, size.height - top - bottom);
    // A whole-session chart squeezed a 24-second change into just a few
    // pixels on long workouts. Keep history, but zoom into the live window.
    const pastSeconds = 120.0;
    const futureSeconds = 90.0;
    final startTime = math.max(0.0, elapsed - pastSeconds);
    final endTime = math.max(
      startTime + 1,
      math.min(math.max(total, elapsed + futureSeconds),
          math.max(elapsed + futureSeconds, pastSeconds + futureSeconds)),
    );
    final visibleSeconds = endTime - startTime;
    Offset point(double seconds, double value) => Offset(
          left + (seconds.clamp(startTime, endTime) - startTime) /
              visibleSeconds * width,
          top + (100 - value.clamp(40.0, 100.0)) / 60 * height,
        );
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    for (final p in [40.0, 60.0, 80.0, 100.0]) {
      final y = point(0, p).dy;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), grid);
      final label = TextPainter(
        text: TextSpan(
          text: p.round().toString(),
          style: TextStyle(color: gridColor, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(1, y - 6));
    }

    final solid = Paint()
      ..color = color
      ..strokeWidth = 2.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (history.isNotEmpty) {
      final path = Path();
      final visible = history.where((sample) =>
          sample.seconds >= startTime && sample.seconds <= elapsed).toList();
      final previous = history.lastWhere(
        (sample) => sample.seconds < startTime,
        orElse: () => history.first,
      );
      if (visible.isEmpty || visible.first.seconds > startTime) {
        visible.insert(0, previous);
      }
      final first = point(visible.first.seconds, visible.first.percent);
      path.moveTo(first.dx, first.dy);
      for (final sample in visible.skip(1)) {
        final next = point(sample.seconds, sample.percent);
        path.lineTo(next.dx, next.dy);
      }
      canvas.drawPath(path, solid);
    }

    final start = history.isEmpty
        ? target
        : history.last.percent;
    final future = Path();
    final cursor = point(elapsed, start);
    future.moveTo(cursor.dx, cursor.dy);
    // Forecast the upcoming training phases instead of holding the current
    // target flat. A manual override stays in effect across those phases.
    final secondsRemaining = endTime - elapsed;
    final steps = math.max(1, (secondsRemaining / 2).ceil());
    var predicted = start;
    var previousSeconds = elapsed;
    for (var i = 1; i <= steps; i++) {
      final seconds = math.min(endTime, elapsed + i * 2.0);
      final planned = manualOverride
          ? target
          : plannedPercentAt(Duration(milliseconds: (seconds * 1000).round()))
              .clamp(40, 100)
              .toDouble();
      final dt = seconds - previousSeconds;
      predicted += (planned - predicted) * (1 - math.exp(-dt / 8));
      final next = point(seconds, predicted);
      future.lineTo(next.dx, next.dy);
      previousSeconds = seconds;
    }
    final dashed = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawPath(future, dashed);
    final marker = point(elapsed, start);
    canvas.drawCircle(marker, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _HeartRateCurvePainter old) => true;
}
