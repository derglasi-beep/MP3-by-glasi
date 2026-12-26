import 'package:flutter/material.dart';

import '../services/heart_rate_sensor_service.dart';

/// The displayed value must be an actual recent sensor measurement, not a
/// target, playback marker or cached pre-revocation value.
int? freshLiveHeartRate(
  HeartRateSensorState state, {
  required bool consent,
  required DateTime now,
}) {
  final measuredAt = state.measuredAt;
  final bpm = state.bpm;
  if (!consent ||
      state.status != HeartRateSensorStatus.connected ||
      measuredAt == null ||
      measuredAt.isAfter(now) ||
      now.difference(measuredAt) > const Duration(seconds: 4) ||
      bpm == null || bpm <= 0 || bpm >= 255) {
    return null;
  }
  return bpm;
}

class LiveHeartRateReadout extends StatelessWidget {
  final HeartRateSensorState state;
  final bool consent;
  final DateTime now;
  final int? maxHeartRate;

  const LiveHeartRateReadout({
    super.key,
    required this.state,
    required this.consent,
    required this.now,
    required this.maxHeartRate,
  });

  @override
  Widget build(BuildContext context) {
    final bpm = freshLiveHeartRate(state, consent: consent, now: now);
    final max = maxHeartRate;
    final percent = bpm != null && max != null && max > 0
        ? (bpm / max * 100).round()
        : null;
    final value = bpm == null ? '— bpm' : '$bpm bpm';
    final status = bpm != null
        ? (percent == null ? 'Live-Messung' : '$percent % HFmax')
        : !consent
            ? 'Pulserfassung deaktiviert'
            : state.status == HeartRateSensorStatus.connected
                ? 'Warte auf aktuellen Messwert'
                : state.status == HeartRateSensorStatus.connecting
                    ? 'Sensor wird verbunden'
                    : state.status == HeartRateSensorStatus.scanning
                        ? 'Sensorsuche läuft'
                        : 'Kein HF-Sensor verbunden';
    final theme = Theme.of(context);
    return Semantics(
      label: 'Aktuelle Herzfrequenz',
      value: bpm == null ? status : '$bpm Schläge pro Minute',
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.favorite,
              size: 23, color: bpm == null ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error),
          Text(value,
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          Text(status, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
