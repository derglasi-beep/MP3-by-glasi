import 'dart:async';

import 'package:flutter/material.dart';

import '../services/audio_player_service.dart';
import '../services/settings_service.dart';

/// Displays the regular player's crossfade setting inside Spinning DJ.
class SpinningCrossfadeControl extends StatefulWidget {
  final AudioPlayerService player;
  final VoidCallback? onChanged;

  const SpinningCrossfadeControl({super.key, required this.player, this.onChanged});

  @override
  State<SpinningCrossfadeControl> createState() =>
      _SpinningCrossfadeControlState();
}

class _SpinningCrossfadeControlState extends State<SpinningCrossfadeControl> {
  final SettingsService _settings = SettingsService();

  @override
  Widget build(BuildContext context) {
    final active = widget.player.crossfadeEnabled;
    final seconds = (widget.player.crossfadeSeconds > 0
            ? widget.player.crossfadeSeconds
            : 5.0)
        .clamp(1.0, 12.0)
        .toDouble();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.graphic_eq),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    active
                        ? 'DJ-Crossfade aktiv · ${seconds.round()} s'
                        : 'DJ-Crossfade derzeit deaktiviert',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (!active)
                  TextButton(
                    onPressed: () async {
                      await widget.player.toggleCrossfade();
                      if (mounted) {
                        setState(() {});
                        widget.onChanged?.call();
                      }
                    },
                    child: const Text('Aktivieren'),
                  ),
              ],
            ),
            const Text(
              'Automatisch am Songende und bei manuellem Titel- oder Phasenwechsel.',
            ),
            Row(
              children: [
                const Text('1 s'),
                Expanded(
                  child: Slider(
                    value: seconds,
                    min: 1,
                    max: 12,
                    divisions: 11,
                    label: '${seconds.round()} s',
                    onChanged: (value) {
                      unawaited(widget.player.setFadeDuration(value));
                      setState(() {});
                      widget.onChanged?.call();
                    },
                    onChangeEnd: (value) async {
                      await widget.player.setFadeDuration(value);
                      await _settings.setCrossfade(value);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                Text('${seconds.round()} s'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
