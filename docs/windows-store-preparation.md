# MP3 by Glasi – Vorbereitung für den Microsoft Store

**Status: Version 1.0.51.0 wurde für die private Testgruppe zertifiziert und laut Rückmeldung des Projektinhabers erfolgreich installiert und gestartet (27.12.2026). Neue Builds bleiben separate, unsignierte Einreichungskandidaten; sie werden nicht automatisch veröffentlicht.**

## Paketbau

Der Workflow **Windows Store MSIX Preparation** baut die vorhandene x64-Windows-Release-Anwendung als MSIX. Bei Pushes mit relevanten Änderungen wird ein **unsigniertes Einreichungspaket** mit der registrierten Identität erstellt. Der manuelle Modus `validation` bleibt für technische Tests mit separater Identität verfügbar. Beide Pakete sind vor Store-Zertifizierung nicht zur Endanwender-Installation bestimmt.

Das Paket enthält die vollständige Flutter-Release-Ausgabe (EXE, DLLs, Assets und Plugins), drei aus dem eigenen Glasi-Launcher-Icon abgeleitete Logos, ein Desktop-Manifest mit `runFullTrust` sowie eine Abhängigkeit vom Visual-C++-Desktop-Runtimepaket. MakeAppx prüft und entpackt das Paket; alle Nutzdateien werden anschließend per SHA-256 verglichen. Eine CSV listet die Signaturzustände der EXE- und DLL-Dateien. Die CSV ist eine Bestandsaufnahme, kein Sicherheits- oder Zertifizierungsnachweis.

Die Store-Paketversion wird von der pubspec-Buildnummer abgeleitet: beispielsweise Flutter `0.5.44+49` → MSIX `1.0.49.0`. Die sichtbare Flutter-Version bleibt unverändert. Vor der nächsten Store-Einreichung muss die Paketversion höher sein als bei der letzten Einreichung. Die vierte Stelle bleibt 0.

## Was der Projektinhaber erledigen muss

1. Erledigt: Im [Microsoft Store Developer Portal](https://storedeveloper.microsoft.com/) als privater Entwickler registrieren (sofern passend). Microsoft verlangt eine Identitätsprüfung. Keine Passwörter, Ausweisdokumente oder MFA-Codes ins Repository oder in den Chat hochladen.
2. Erledigt: **MP3 by Glasi** bei Microsoft reserviert. Herausgeber: **Glasi Software**. Die exakten öffentlichen Manifestwerte stehen in `installer/windows/msix/store-identity.json`. Store-ID: `9NJFNLS532GJ`.
3. Den Workflow im Modus `store` mit der registrierten Identität und ggf. einer höheren Paketversion starten. Der Workflow erzeugt ein **unsigniertes Einreichungspaket**. Er meldet sich nicht bei einem Microsoft-Konto an und lädt nichts zu Partner Center hoch.
4. Eine vollständige Datenschutzerklärung, Supportkontakt, Screenshots, Store-Texte und gegebenenfalls Altersfreigabe vorbereiten. Inhalte vor Einreichung mit dem Projektinhaber abstimmen. Für die eingeschränkte Fähigkeit `runFullTrust` erläutern, dass der Player eine native Flutter-Desktop-Anwendung ist und lokale Audio-Dateien sowie optionale Bluetooth-Sensoren nutzt.
5. Als erstes Ziel eine private Testgruppe prüfen. Erst nach ausdrücklicher Freigabe und Microsoft-Zertifizierung eine breitere Veröffentlichung vornehmen.

## Lokale Prüfung

Auf einem Windows-Rechner mit Flutter und Windows SDK im Projektordner:

```powershell
flutter pub get
powershell -NoProfile -File .\tool\set_windows_window_title.ps1
flutter build windows --release
powershell -NoProfile -File .\tool\build_windows_msix.ps1
```

Der Output steht in `dist/msix`. Keine Sicherheitsfunktionen des Rechners abschalten, um das unsignierte Prüf-MSIX zu installieren. Für einen Endanwender-Test den von Microsoft signierten Store-Kandidaten verwenden.

## Offene Praxistests und Store-Anforderungen

- [x] Microsoft-Identität und tatsächlich reservierter Name.
- [ ] Installations- und Starttest über den Store auf Windows 11 mit aktiviertem Smart App Control (tatsächlicher Anlass: unsignierte desktop_webview_window_plugin.dll, Fehler 0xc0e90002).
- [ ] Sicherstellen, dass alle nativen Plugins und Medienbibliotheken auf einem sauberen Windows-System laden; auch WebView2-Verfügbarkeit prüfen.
- [ ] Musikordner, NAS-Pfade, Musikdatenbank, Wiederherstellung und Audioausgabe.
- [ ] Bluetooth-Herzfrequenzsensor, Trainingshistorie, FIT/TCX/CSV/JSON-Exporte und App-Daten nach Updates.
- [ ] Vor Wechsel vom bisherigen EXE-Installer lokale Daten sichern und den separaten/virtualisierten MSIX-Datenpfad prüfen; automatische Migration ist noch nicht bestätigt.
- [ ] Optionale Online-Metadaten, Lyrics-Abfrage und Streaming-Anmeldungen in der paketierten Umgebung.
- [ ] Store-Datenschutz- und Lizenzprüfung (insbesondere eingebundene Medien- und FFmpeg-Bibliotheken sowie optionale Drittanbieter-Integrationen).
- [x] Eigene Store-Abbildungen und App-Logo erstellt; ab Build 52 sind die Launcher-Grafiken für Android und MSIX sowie das Windows-ICO im Repository. Sichtprüfung auf Geräten steht noch aus.
- [x] Erste Zertifizierung und Testinstallation von 1.0.51.0 bestätigt; breitere Veröffentlichung bleibt offen.

## Offizielle Hinweise

- [MSIX für Desktop-Apps erstellen](https://learn.microsoft.com/de-de/windows/msix/desktop/desktop-to-uwp-manual-conversion)
- [Store-Readiness-Checkliste](https://learn.microsoft.com/de-de/windows/apps/publish/store-readiness-checklist)
- [Kostenlose Entwicklerregistrierung](https://learn.microsoft.com/en-us/windows/apps/publish/whats-new-individual-developer)
- [Store-Sichtbarkeit und private Testgruppe](https://learn.microsoft.com/windows/apps/publish/publish-your-app/visibility-options?pivots=store-installer-msix)
- [Smart App Control](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/smart-app-control)

## Update-Test für die private Store-Gruppe

Vor dem Einreichen eines neuen Pakets eine Testsession/Playlist und Einstellungen in der installierten 1.0.51.0 anlegen; Trainingsdaten bewusst exportieren und die Musikbibliothek dokumentieren. Nach Zertifizierung und manueller privater Freigabe die neue Version über den Microsoft Store **als Update** installieren, nicht deinstallieren. Anschließend Version, Programmstart, Musikbibliothek, Playlists, Datenschutzeinwilligung und Trainingshistorie vergleichen; optional einen Bluetooth-Sensor verbinden und Live-Herzfrequenz/Export testen. Smart App Control eingeschaltet lassen. Bereits vorhandene EXE-Installationen separat behandeln; automatische Migration aus anderen Datenpfaden ist nicht nachgewiesen. Keine Nutzerdaten automatisch verschieben oder löschen.
