# Datenschutzerklärung – MP3 by Glasi

Glasi Software · Stand: 26. Dezember 2026

## 1. Verantwortlicher

Andreas Glasmacher (Glasi Software)
Stralsunder Str. 8
47877 Willich, Deutschland
E-Mail: der.glasi@outlook.com

## 2. Geltungsbereich und Grundfunktionen

Diese Erklärung gilt für MP3 by Glasi, insbesondere die Windows-Version ab 0.5.45 (Build 50, MSIX 1.0.50.0). Sie beschreibt die Verarbeitung in der App, bei freiwillig genutzten Onlinefunktionen und beim Abruf dieser Datenschutzseite.

Für die lokale Wiedergabe ist kein Glasi-Benutzerkonto erforderlich. Die App verarbeitet die ausgewählten Audiodateien und Ordner, Dateipfade, Titel, Interpret, Album, Cover, Spieldauer, Wiedergabelisten, Audio- und Wiedergabeeinstellungen sowie lokal ermittelte BPM-Werte. Damit spielt sie Musik ab, organisiert die Bibliothek, analysiert Musik und stellt Einstellungen wieder her. Diese Daten werden lokal auf dem Gerät bzw. in vom Nutzer ausgewählten Speicherorten verarbeitet. Ein ausgewähltes Netzlaufwerk kann über das eigene Netzwerk angesprochen werden. Für diese Grundfunktionen werden die Musikdateien nicht an Glasi Software gesendet.

Soweit die Verarbeitung personenbezogene Daten betrifft, erfolgt sie zur Bereitstellung der angeforderten App-Funktionen (Art. 6 Abs. 1 lit. b DSGVO).

## 3. Trainings- und Herzfrequenzdaten

Bei einer freiwillig gestarteten Trainingseinheit verarbeitet die App Trainingsprofile, Ziele, Zeitintervalle, Dauer, gespielte Titel, Session-Verläufe und gegebenenfalls vom Nutzer eingegebene Namen und Notizen. Die Angaben dienen Planung, Steuerung und Dokumentation des Trainings.

Die Herzfrequenzfunktion ist standardmäßig nicht freigegeben. Bei erstmaliger Nutzung der Pulsfunktionen zeigt die App einen Einwilligungsdialog. Erst nach ausdrücklicher Einwilligung wird die Pulserfassung freigegeben. Bei Nutzung eines kompatiblen Bluetooth-LE-Sensors verarbeitet die App dessen Geräteinformationen (z. B. Name und Geräte-ID), Herzfrequenzmessungen, Zeitpunkte, gegebenenfalls HFmax und daraus berechnete Zielbereiche, Durchschnitts- und Höchstwerte sowie Zeit in Belastungszonen. Die Daten dienen der Anzeige, Trainingssteuerung und lokalen Auswertung; eine Glasi-Cloud-Synchronisation für Trainingsdaten ist nicht vorgesehen.

Solche Messwerte können Gesundheitsdaten sein. Die Verarbeitung erfolgt auf Grundlage der freiwilligen, ausdrücklichen Einwilligung (Art. 6 Abs. 1 lit. a und Art. 9 Abs. 2 lit. a DSGVO). Musik und Training ohne Pulserfassung bleiben ohne Einwilligung nutzbar. Unter Audio → Datenschutz → Herzfrequenzdaten erlauben kann die Einwilligung jederzeit mit Wirkung für die Zukunft widerrufen werden. Die App beendet dann die Erfassung neuer Pulswerte; vorhandene Aufzeichnungen bleiben geschützt zur Einsicht, zum Export oder zur Löschung verfügbar. Der Widerruf berührt nicht die Rechtmäßigkeit der vorherigen Verarbeitung.

Trainingshistorie einschließlich Wiederherstellungskopien, eigene Trainingsprofile und der gespeicherte HFmax-Wert werden seit Build 50 über Flutter Secure Storage in einem vom Betriebssystem geschützten Speicher abgelegt. Unter Windows verwendet das Plugin verschlüsselte lokale Speicherung und geschützte Schlüsselverwaltung. Vorhandene ältere Werte werden beim Upgrade in den geschützten Speicher übernommen; ungeschützte Altwerte werden erst nach erfolgreicher Prüfung der Kopie entfernt. Bei Fehlern wird die automatische Freigabe neuer Pulserfassung unterbunden. Externe Alt-Sicherungen können weiterhin bestehen.

Die Trainingshistorie hält regulär bis zu 100 neueste Sessions vor. Wiederherstellungskopien beschädigter Datensätze bleiben bis zur Löschung erhalten. Unter Audio → Datenschutz → Gespeicherte Trainingsdaten löschen können Historie, Wiederherstellungskopien, eigene Trainingsprofile und HFmax gelöscht werden; die Einwilligung wird dabei widerrufen. Außerdem kann die Historie separat gelöscht werden.

## 4. Freiwilliger Export und Import

Nutzer können Bibliotheks- und Trainingsinformationen selbst exportieren oder importieren. Trainingsdateien können dabei Herzfrequenz, Messzeitpunkte und weitere Trainingsinformationen enthalten. Exporte (z. B. CSV, JSON, FIT oder TCX) werden am vom Nutzer ausgewählten Ort gespeichert. Sie sind nicht automatisch durch den geschützten App-Speicher verschlüsselt. Empfänger und Weitergabe bestimmt der Nutzer. Durch die Löschung innerhalb der App werden extern gespeicherte oder geteilte Kopien nicht automatisch entfernt. Die Rechtsgrundlage ist die Bereitstellung der angeforderten Funktion (Art. 6 Abs. 1 lit. b DSGVO), bei freiwilligen Gesundheitsdaten die ausdrückliche Einwilligung (Art. 9 Abs. 2 lit. a DSGVO).

## 5. Optionale Online-Metadaten und Songtexte

Der Online-Abgleich für Cover und BPM ist standardmäßig deaktiviert. Er kann unter Audio → Datenschutz aktiviert oder widerrufen werden. Bei Aktivierung werden Titel, Interpret und gegebenenfalls Spieldauer an externe Metadatendienste gesendet: Deezer (api.deezer.com), Apple/iTunes (itunes.apple.com), MusicBrainz (musicbrainz.org) und das Cover Art Archive (coverartarchive.org). In entsprechend konfigurierten Builds kann zusätzlich ein Amazon-Cover-Proxy verwendet werden; der reguläre Store-Build 50 wird ohne zusätzlichen Proxy-Konfigurationsparameter erstellt.

Online-Songtextsuche ist eine separate Funktion mit Bestätigungsdialog; sie kann Titel, Interpret, Album und Dauer an LRCLIB (lrclib.net) oder Lyrics.ovh (api.lyrics.ovh) übertragen. Die Anbieter erhalten bei Netzwerkanfragen auch technisch notwendige Informationen, insbesondere IP-Adresse, Anfragedaten und HTTP-Header. Trainings- und Herzfrequenzdaten sowie die Audiodateien selbst sind nicht Bestandteil dieser Metadaten- oder Songtextabfragen.

Rechtsgrundlage für diese freiwilligen Online-Abfragen ist die Einwilligung nach Art. 6 Abs. 1 lit. a DSGVO. Durch Abschalten des Metadatenabgleichs werden neue Abfragen verhindert; eine bereits laufende Anfrage kann noch beendet werden. Bei Songtexten kann eine weitere Online-Abfrage unterlassen bzw. abgebrochen werden. Ergebnisse können lokal gespeichert werden; Online-BPM-Cachewerte werden nach 30 Tagen nicht mehr als aktuell verwendet. Lokal gespeicherte Cover und BPM bleiben verfügbar. Gespeicherte Songtexte können in der Songtextansicht gelöscht werden.

## 6. Optionale Streaming-Dienste

Spotify und Apple Music sind als optionale Integrationen vorgesehen. Der reguläre Windows-Store-Build 50 enthält keine zum Aktivieren dieser Anbindungen erforderlichen Entwickler-Konfigurationsparameter. Amazon Music ist als separate Anbindung vorbereitet. In einem entsprechend konfigurierten Build kann der Nutzer sich freiwillig beim jeweiligen Streaming-Anbieter autorisieren und der App Zugriff auf die dort erlaubten Musikbibliotheks- und Playlist-Daten, Suchanfragen und Wiedergabefunktionen ermöglichen.

Bei aktiver Verbindung werden Autorisierungsdaten, Suchanfragen, Musikbibliotheks- und Wiedergabeinformationen an den gewählten Anbieter übertragen. Zugriffs- und ggf. Aktualisierungstokens werden im geschützten Speicher der App abgelegt. Die Verbindung kann durch Abmeldung getrennt und die Anbieterfreigabe beim Anbieter widerrufen werden. Die Verarbeitung erfolgt zur Bereitstellung der ausdrücklich angeforderten Kontofunktion (Art. 6 Abs. 1 lit. b DSGVO), soweit sie auf einer gesonderten Einwilligung beruht nach Art. 6 Abs. 1 lit. a DSGVO.

## 7. Empfänger und internationale Datenverarbeitung

Für die eigenen Datenverarbeitungen der direkt vom Nutzer angesprochenen externen Dienste gelten deren jeweilige Datenschutzinformationen. Dazu zählen Deezer, Apple, MusicBrainz/MetaBrainz, Cover Art Archive, LRCLIB und Lyrics.ovh sowie bei entsprechend konfigurierten Builds Spotify und gegebenenfalls ein Amazon-Cover-Proxy. Die Daten werden nur im Umfang der jeweils genutzten Funktion an den betreffenden Dienst gesendet. Der Nutzer kann die Onlinefunktionen deaktiviert lassen.

Abhängig vom Dienst und dessen Infrastruktur können Netzwerkdaten auch außerhalb des Europäischen Wirtschaftsraums verarbeitet werden. Die jeweiligen Anbieter erläutern ihre Datenverarbeitung und gegebenenfalls die bei internationalen Übermittlungen verwendeten Schutzmechanismen in ihren eigenen Datenschutzinformationen. Die vorliegende App-Erklärung verspricht keine bestimmten Speicherfristen oder Schutzmaßnahmen fremder unabhängiger Dienste.

## 8. Speicherung, Löschung und Sicherheit

Lokale Bibliotheks-, Einstellungs- und Cache-Daten werden gespeichert, solange sie für die Funktionen benötigt werden oder der Nutzer sie entfernt. Trainingsdaten und Wiederherstellungskopien werden nach den in Abschnitt 3 beschriebenen Regeln gespeichert. Lokale Daten können mittels der verfügbaren Löschfunktionen und – je nach Betriebssystem – durch Entfernen der App-Daten gelöscht werden. Eine Deinstallation allein garantiert nicht die Entfernung aller Dateien, Kontoschlüssel, Sicherungen oder Exporte.

Der Herausgeber hat nicht automatisch Zugriff auf die lokale Bibliothek oder Trainingshistorie. Die App verwendet für Trainingsdaten und Streaming-Tokens den beschriebenen geschützten Gerätespeicher. Geräteschutz, Dateisicherungen, selbst gewählte Speicherorte, exportierte Dateien und gegebenenfalls vom Betriebssystem erstellte Backups sind gesondert vom Nutzer zu kontrollieren.

## 9. Datenschutzseite, Microsoft Store und Kontakt

Diese Seite wird über GitHub Pages bereitgestellt. Sie enthält keine eigenen Tracking-Skripte, Werbeanzeigen, Eingabeformulare oder von dieser Seite gesetzten Analyse-Cookies. Beim Abruf speichert GitHub nach eigenen Angaben die IP-Adresse für Sicherheitszwecke; der Hosting-Dienst kann weitere technische Zugriffsdaten verarbeiten. Dies erfolgt zur Bereitstellung und Absicherung der Seite (berechtigtes Interesse, Art. 6 Abs. 1 lit. f DSGVO). GitHub verarbeitet Daten auch in den USA und anderen Ländern und beschreibt seine internationalen Übermittlungsmechanismen, einschließlich Standardvertragsklauseln, in seiner allgemeinen Datenschutzerklärung. Speicherfristen und weitere Details richten sich nach den Angaben des Anbieters.

Beim Erwerb oder Update über den Microsoft Store verarbeitet Microsoft Daten in eigener Verantwortung gemäß seiner Datenschutzerklärung. Wenn du uns per E-Mail kontaktierst, verarbeiten wir deine E-Mail-Adresse, Nachricht und gegebenenfalls freiwillig beigefügte Informationen zur Bearbeitung. Rechtsgrundlagen sind Art. 6 Abs. 1 lit. b bzw. lit. f DSGVO (Beantwortung und Support), gegebenenfalls lit. c bei gesetzlichen Pflichten. Kontaktinformationen werden nach Abschluss der Bearbeitung gelöscht, soweit keine gesetzlichen Aufbewahrungspflichten oder berechtigte Gründe zur Rechtsverteidigung bestehen. Bitte sende keine Gesundheitsdaten, wenn sie für dein Anliegen nicht erforderlich sind.

## 10. Deine Datenschutzrechte

Soweit die gesetzlichen Voraussetzungen vorliegen, hast du das Recht auf Auskunft (Art. 15 DSGVO), Berichtigung (Art. 16), Löschung (Art. 17), Einschränkung (Art. 18), Datenübertragbarkeit (Art. 20), Widerspruch gegen Verarbeitung aufgrund berechtigter Interessen (Art. 21) und Widerruf einer Einwilligung (Art. 7 Abs. 3). Kontakt: der.glasi@outlook.com. Bei ausschließlich lokal gespeicherten Daten ist gegebenenfalls deine Mitwirkung erforderlich. Du hast außerdem das Recht auf Beschwerde bei einer Datenschutzaufsichtsbehörde (Art. 77), beispielsweise der Landesbeauftragten für Datenschutz und Informationsfreiheit Nordrhein-Westfalen (LDI NRW), www.ldi.nrw.de.

Die Bereitstellung von Herzfrequenz-, Streaming-Konto- und optionalen Online-Metadaten ist nicht erforderlich, um den lokalen Musikplayer zu nutzen. Ein Verzicht hat lediglich zur Folge, dass die jeweils freiwillige Funktion nicht nutzbar ist. Eine ausschließlich automatisierte Entscheidung mit rechtlicher oder vergleichbar erheblicher Wirkung ist durch die beschriebenen Musik- und Trainingsfunktionen nicht vorgesehen.

## 11. Weitere Informationen

GitHub – allgemeine Datenschutzerklärung: https://docs.github.com/de/site-policy/privacy-policies/github-general-privacy-statement

GitHub Pages – Datenverarbeitung: https://docs.github.com/de/pages/getting-started-with-github-pages/what-is-github-pages

Microsoft – Datenschutzerklärung: https://privacy.microsoft.com/de-de/privacystatement

Datenschutzaufsicht NRW: https://www.ldi.nrw.de/
