import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/training_privacy_service.dart';

class TrainingPrivacyNotice {
  // Review URL until the definitive, verified Store policy is published.
  static final policyUrl = Uri.parse(
    'https://github.com/derglasi-beep/MP3-by-glasi/blob/feature/tablet-parity-integration-20261213/docs/privacy-policy-draft.md',
  );

  static Future<void> openPolicy(BuildContext context) async {
    try {
      if (await launchUrl(policyUrl, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Show the exact URL if no external browser is available.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Datenschutzerklärung (Entwurf)'),
        content: SelectableText(policyUrl.toString()),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen'))],
      ),
    );
  }

  static Future<bool> requireConsent(BuildContext context) async {
    if (TrainingPrivacyService.allowed) return true;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Einwilligung: Herzfrequenzdaten'),
        content: const SingleChildScrollView(
          child: Text(
            'Optional: MP3 by Glasi verarbeitet bei Nutzung der Pulsfunktionen '
            'Herzfrequenz, HFmax, Trainingswerte und Sensordaten zur Anzeige, '
            'Trainingssteuerung und lokalen Historie. Diese Daten werden im '
            'geschützten Gerätespeicher gespeichert. Der Sensor sendet lokal '
            'über Bluetooth; ein Export erfolgt nur auf deine Anforderung. '
            'Der Online-Abgleich für Cover, BPM und Lyrics erhält keine Pulsdaten. '
            'Du kannst die Einwilligung in Audio → Datenschutz jederzeit '
            'widerrufen. Vorhandene Aufzeichnungen kannst du in der Historie '
            'ansehen, exportieren oder löschen. Ohne Einwilligung funktionieren '
            'Musik und das Training ohne Puls weiterhin.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Nicht einwilligen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ausdrücklich einwilligen')),
        ],
      ),
    );
    if (accepted != true || !context.mounted) return false;
    try {
      await TrainingPrivacyService.setConsent(true);
      return true;
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Einwilligung konnte nicht gespeichert werden. Puls bleibt aus.')),
      );
      return false;
    }
  }
}
