import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'services/audio_handler.dart';
import 'services/audio_player_service.dart';
import 'services/training_privacy_service.dart';
import 'services/training_secure_storage.dart';
import 'services/windows_audio_files.dart';
import 'services/windows_single_instance.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final startupFiles = Platform.isWindows
      ? WindowsAudioFiles.startupArguments(arguments)
      : const <String>[];
  WindowsSingleInstance? instance;
  if (Platform.isWindows) {
    try {
      final support = await getApplicationSupportDirectory();
      instance = await WindowsSingleInstance.start(
        Directory(support.path + Platform.pathSeparator + 'single-instance-v1'),
        startupFiles,
      );
      // Returning from main alone would leave the native runner alive.
      if (instance == null) exit(0);
    } catch (error) {
      // If the local handoff itself is unavailable, do not lose the file.
      debugPrint('[Explorer] Single-instance handoff unavailable: $error');
    }
  }
  JustAudioMediaKit.ensureInitialized();
  await TrainingPrivacyService.initialize();
  try {
    await TrainingSecureStorage.migrateExisting();
  } catch (_) {
    // Do not block the music player or discard existing legacy data.
    // A protected storage failure never enables new training collection.
    try { await TrainingPrivacyService.setConsent(false); } catch (_) {}
  }

  final player = AudioPlayerService();

  if (Platform.isAndroid) {
    await AudioService.init(
      builder: () => GlasiAudioHandler(player),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'de.glasi.mp3byglasi.audio',
        androidNotificationChannelName: 'MP3 by Glasi',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        androidResumeOnClick: true,
      ),
    );
  }

  // Configure the shared audio session after all audio plugins are initialized.
  final session = await AudioSession.instance;
  await session.configure(AudioSessionConfiguration.music());

  if (startupFiles.isNotEmpty) {
    // When launched from Explorer, apply audio settings before autoplay.
    try { await player.restoreAudioSettings(); } catch (_) {}
  }
  runApp(Mp3ByGlasiApp(
    player: player, startupFiles: startupFiles, incomingFiles: instance?.files,
  ));
  if (startupFiles.isEmpty) unawaited(player.restoreAudioSettings());
}
