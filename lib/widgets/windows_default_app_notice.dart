import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Windows owns the actual default-app selection. This UI only offers it.
class WindowsDefaultAppNotice {
  static const _offeredKey = 'windows_default_audio_app_offered_v1';

  static Future<void> openSettings(BuildContext context) async {
    if (!Platform.isWindows) return;
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse('ms-settings:defaultapps'),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Windows-Einstellungen → Apps → Standard-Apps öffnen und MP3 by Glasi auswählen.'),
      ));
    }
  }

  static Future<void> offerOnce(BuildContext context) async {
    if (!Platform.isWindows) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!context.mounted || (prefs.getBool(_offeredKey) ?? false)) return;
      final open = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('MP3 by Glasi als Standard-Musikplayer?'),
          content: const Text('Möchtest du MP3 by Glasi zum Öffnen von MP3 und anderen unterstützten Audiodateien verwenden? Die Zuordnung legst du in den Windows-Einstellungen selbst fest. Du kannst sie jederzeit ändern.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Nein, danke')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Standard-Apps öffnen')),
          ],
        ),
      );
      if (open == null) return;
      await prefs.setBool(_offeredKey, true);
      if (open && context.mounted) await openSettings(context);
    } catch (_) {
      // The optional offer must not block startup or playback.
    }
  }
}
