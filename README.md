# MP3 by Glasi

PowerAmp-inspirierter, plattformübergreifender Musikplayer für Android, Windows und Linux.

## Aktueller Stand

- lokale MP3/FLAC/M4A/WAV/OGG/OPUS/APE/AIFF/AIF-Wiedergabe
- Dateiauswahl und rekursiver Musikordner-Scan
- persistente lokale Musikbibliothek
- Bibliothek wird beim nächsten Start automatisch wiederhergestellt; nicht mehr vorhandene Dateien werden ausgefiltert
- Titel-/Interpret-/Album-Suche
- Cover und ID3/Metadaten-Anzeige
- Play/Pause, Vor/Zurück, Seek und Lautstärke
- Repeat Off / All / One mit manueller Queue-Navigation
- plattformübergreifende Shuffle-Navigation
- Playlists erstellen, löschen, Titel hinzufügen/entfernen und direkt abspielen
- automatische BPM-Analyse beim Start eines Titels
- BPM-Cache, damit bereits analysierte Titel nicht erneut berechnet werden
- 10-Band-EQ-Oberfläche mit nativer Android-Effektpipeline
- Geschwindigkeit 0,5× bis 2×
- Preamp, Bass, Treble und Crossfade-Einstellungen als persistente Audio-Optionen
- Provider-Abstraktion für Local / Spotify / Amazon Music
- Android-Hintergrundwiedergabe über audio_service
- Sperrbildschirm-/Benachrichtigungssteuerung, Headset-Tasten sowie Next/Previous/Seek

## Spotify und Amazon Music

Spotify und Amazon Music sind als getrennte Provider-Schnittstellen vorbereitet. Eine echte Anmeldung und Wiedergabe wird nur über die jeweils offiziellen, zulässigen APIs/SDKs integriert; der Player extrahiert keine geschützten Audiodaten.

## BPM

Die BPM-Pipeline dekodiert die ersten bis zu 90 Sekunden einer Datei über FFmpeg in Mono-PCM und führt darauf eine Onset-/Tempo-Schätzung aus. Das Ergebnis wird lokal gecacht und beim nächsten Start automatisch wieder angezeigt.

## Voraussetzungen

Flutter 3.x und Dart 3.x.

Nach dem Klonen:

    flutter create .
    flutter pub get
    flutter run

Für die Android-Plattform kann gezielt nur der fehlende Android-Unterbau erzeugt werden.

Unter Windows **CMD**:

    tool\\setup_android.bat

Unter Git Bash / Linux / macOS:

    bash tool/setup_android.sh

Beide Scripts erzeugen ausschließlich die Flutter-Android-Plattformdateien; der bestehende Dart-Code und die `pubspec.yaml` bleiben unangetastet.

Wenn Windows meldet, dass `flutter` nicht gefunden wurde, ist Flutter noch nicht im PATH. Teste zuerst:

    flutter --version

Erst wenn dieser Befehl funktioniert, sollte das Android-Setup gestartet werden.

Für Windows:

    flutter run -d windows

Für Linux:

    flutter run -d linux

Für Android:

    flutter run -d android

## Architektur

lib/
- main.dart
- app.dart
- models/track.dart
- services/audio_player_service.dart
- services/bpm_analyzer.dart
- services/bpm_cache.dart
- services/bpm_service.dart
- services/equalizer_service.dart
- services/library_service.dart
- services/music_provider.dart
- services/music_scanner.dart
- services/settings_service.dart
- screens/player_screen.dart
- screens/playlists_screen.dart
- screens/settings_screen.dart
- theme/glasi_theme.dart
- widgets/bpm_badge.dart

### Android Media Service

`audio_service` benötigt zusätzlich die Android-Service-Konfiguration in `android/app/src/main/AndroidManifest.xml`. Das Repository enthält aktuell bewusst nur den Flutter/Dart-Kern; der native Android-Unterbau wird mit `tool/setup_android.sh` bzw. `flutter create --platforms=android .` erzeugt. Danach müssen Wake-Lock, Foreground-Media-Playback sowie AudioService und MediaButtonReceiver eingetragen werden.

```xml
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>

<service android:name="com.ryanheise.audioservice.AudioService"
    android:foregroundServiceType="mediaPlayback"
    android:exported="true">
  <intent-filter>
    <action android:name="android.media.browse.MediaBrowserService" />
  </intent-filter>
</service>

<receiver android:name="com.ryanheise.audioservice.MediaButtonReceiver"
    android:exported="true">
  <intent-filter>
    <action android:name="android.intent.action.MEDIA_BUTTON" />
  </intent-filter>
</receiver>
```


## Datenschutz und Online-Abgleich

Lokale Wiedergabe, Bibliothek, BPM-Analyse und Trainingshistorie funktionieren ohne Online-Abgleich. Unter **Audio → Datenschutz** kann der optionale Cover- und BPM-Abgleich aktiviert werden (standardmäßig aus, auch bei Updates). Dabei werden Titel und Interpret sowie ggf. die Spieldauer an Deezer, Apple/iTunes, MusicBrainz/Cover Art Archive und ggf. einen konfigurierten Amazon-Cover-Proxy übermittelt. Ein laufender HTTP-Aufruf kann beim Ausschalten noch abgeschlossen werden; neue Abfragen sind gesperrt. Bereits gespeicherte Ergebnisse bleiben lokal nutzbar. Die getrennte Lyrics-Suche erfordert eine Bestätigung und kann Titel, Interpret, Album und Dauer an LRCLIB bzw. Lyrics.ovh senden. Audiodateien und Trainingsdaten sind nicht Bestandteil dieser Abfragen.

Android-App-Backups sind in der Manifest-Konfiguration deaktiviert. Trainingsdaten lassen sich weiterhin bewusst über den Export sichern.

## Android-Test-APK und Release-Signatur

Für Tests bleibt `flutter build apk --debug` ohne privaten Schlüssel verfügbar. Release-Builds benötigen eine eigene, private Signatur. Dazu lokal die ignorierte Datei `android/key.properties` erstellen:

```properties
storeFile=/absoluter/pfad/zum/release-keystore.jks
storePassword=DEIN_PASSWORT
keyAlias=DEIN_ALIAS
keyPassword=DEIN_PASSWORT
```

Alternativ ist der Keystore-Pfad relativ zum Android-Verzeichnis möglich. Keystore und Passwörter niemals ins Repository einchecken. Mit vollständiger Konfiguration kann `flutter build apk --release` oder `flutter build appbundle --release` gestartet werden. Ein Release benötigt den passenden Signaturschlüssel, um eine bereits mit diesem Schlüssel installierte Version zu aktualisieren. Eine vorhandene Debug-Installation ist nicht direkt mit einer anders signierten Release-Version aktualisierbar.


## Microsoft Store – MSIX (Vorbereitung)

Ein separater Windows-Workflow erzeugt ein unsigniertes MSIX-Prüfpaket mit Integritäts- und Signaturbericht. Der vorhandene EXE-Installer bleibt unverändert. Das Prüf-MSIX ist kein Endanwender-Installer und löst die Smart-App-Control-Blockierung noch nicht. Für die Store-Signierung sind eine registrierte Produktidentität, Zertifizierung und Freigabe erforderlich. Siehe [Store-Vorbereitung](docs/windows-store-preparation.md).
