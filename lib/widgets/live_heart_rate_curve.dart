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
  final ValueChanged<int?> onManualPercentChanged;

  const LiveHeartRateCurve({
    super.key,
    required this.session,
    required this.baselinePercent,
    required this.manualPercent,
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
              'Bisheriger Zielverlauf bleibt erhalten. Änderungen wirken ab jetzt.',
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
  final Color color;
  final Color gridColor;

  const _HeartRateCurvePainter({
    required this.history,
    required this.elapsed,
    required this.total,
    required this.target,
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
    final end = math.max(1.0, math.max(total, elapsed));
    Offset point(double seconds, double value) => Offset(
          left + seconds.clamp(0.0, end) / end * width,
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
      final first = history.first;
      path.moveTo(point(first.seconds, first.percent).dx,
          point(first.seconds, first.percent).dy);
      for (final sample in history.skip(1)) {
        final next = point(sample.seconds, sample.percent);
        path.lineTo(next.dx, next.dy);
      }
      canvas.drawPath(path, solid);
    }

    final start = history.isEmpty
        ? target
        : history.last.percent;
    final future = Path();
    var next = point(elapsed, start);
    future.moveTo(next.dx, next.dy);
    for (var i = 1; i <= 24; i++) {
      final seconds = elapsed + i.toDouble();
      if (seconds > end) break;
      final percent = target + (start - target) * math.exp(-i / 8);
      next = point(seconds, percent);
      future.lineTo(next.dx, next.dy);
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
