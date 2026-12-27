import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../services/audio_player_service.dart';
import '../services/settings_service.dart';
import '../services/equalizer_service.dart';
import '../services/training_privacy_service.dart';
import '../services/training_secure_storage.dart';
import '../services/spinning_session_history_service.dart';
import '../services/custom_bpm_profile_service.dart';
import '../widgets/training_privacy_notice.dart';
import '../widgets/windows_default_app_notice.dart';

class SettingsScreen extends StatefulWidget {
  final AudioPlayerService player;
  const SettingsScreen({super.key, required this.player});
  @override State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final s = SettingsService();
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();
  late final EqualizerService eq;
  StreamSubscription? _trackSub;
  bool _eqRefreshRunning = false;
  List<double> bands = const [];
  List<String> bandLabels = const [];
  double eqMin = -12;
  double eqMax = 12;
  bool eqAvailable = false;
  bool? _onlineMetadataEnabled;
  bool _savingOnlineMetadata = false;
  bool _savingTrainingPrivacy = false;
  double bass=0, treble=0, preamp=0, crossfade=0, speed=1, volume=.8;

  @override
  void initState() {
    super.initState();
    eq=EqualizerService(effect: widget.player.equalizer);
    _trackSub = widget.player.currentTrackStream.listen((track) {
      if (track != null && !eqAvailable) {
        unawaited(_refreshEq());
      }
    });
    _load();
    unawaited(_loadOnlineMetadata());
  }

  @override
  void dispose() {
    _trackSub?.cancel();
    super.dispose();
  }

  Future<void> _loadOnlineMetadata() async {
    final enabled = await s.onlineMetadataEnabled;
    if (mounted) setState(() => _onlineMetadataEnabled = enabled);
  }

  Future<void> _setOnlineMetadata(bool enabled) async {
    setState(() => _savingOnlineMetadata = true);
    try {
      await s.setOnlineMetadataEnabled(enabled);
      if (mounted) setState(() => _onlineMetadataEnabled = enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Einstellung konnte nicht gespeichert werden.')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingOnlineMetadata = false);
    }
  }

  Future<void> _setTrainingConsent(bool value) async {
    if (_savingTrainingPrivacy) return;
    setState(() => _savingTrainingPrivacy = true);
    try {
      if (value) {
        await TrainingPrivacyNotice.requireConsent(context);
      } else {
        await TrainingPrivacyService.setConsent(false);
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Widerruf konnte nicht dauerhaft gespeichert werden. Bitte erneut versuchen.')),
      );
    } finally {
      if (mounted) setState(() => _savingTrainingPrivacy = false);
    }
  }

  Future<void> _deleteTrainingData() async {
    if (_savingTrainingPrivacy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Trainingsdaten endgültig löschen?'),
        content: const Text('Beende zuerst eine laufende Session. Diese Aktion löscht die gesamte Session-Historie einschließlich Wiederherstellungskopien, eigene Trainingsprofile und HFmax. Musikbibliothek und exportierte Dateien bleiben erhalten.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Endgültig löschen')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _savingTrainingPrivacy = true);
    try {
      await TrainingPrivacyService.setConsent(false);
      await SpinningSessionHistoryService().clear();
      await TrainingSecureStorage.delete('custom_bpm_profiles_v1');
      await TrainingSecureStorage.delete('spinning_max_heart_rate_v1');
      await CustomBpmProfileService().saveActiveProfileId(null);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gespeicherte Trainingsdaten gelöscht.')),
      );
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Löschen nicht vollständig abgeschlossen. Bitte erneut versuchen.')),
      );
    } finally {
      if (mounted) setState(() => _savingTrainingPrivacy = false);
    }
  }

  Future<void> _refreshEq() async {
    if (_eqRefreshRunning || eqAvailable) return;
    _eqRefreshRunning = true;
    try {
      for (var attempt = 0; attempt < 8 && mounted && !eqAvailable; attempt++) {
        final info = await widget.player.ensureEqualizerReady();
        if (info != null && info.bands.isNotEmpty) {
          final savedBands = await s.eqBands;
          eqAvailable = true;
          eqMin = info.minDecibels;
          eqMax = info.maxDecibels;
          bands = List.generate(
            info.bands.length,
            (i) => i < savedBands.length
                ? savedBands[i].clamp(eqMin, eqMax).toDouble()
                : 0,
          );
          bandLabels = info.bands.map((band) {
            final hz = band.centerFrequency;
            return hz >= 1000
                ? '${(hz / 1000).toStringAsFixed(hz >= 10000 ? 0 : 1)}k'
                : hz.round().toString();
          }).toList();
          if (mounted) setState(() {});
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 750));
      }
    } finally {
      _eqRefreshRunning = false;
    }
  }

  Future<void> _load() async {
    final values = await Future.wait([
      s.eqBands, s.bass, s.treble, s.preamp, s.crossfade, s.speed, s.volume,
    ]);
    final savedBands = values[0] as List<double>;

    final info = await widget.player.ensureEqualizerReady();

    eqAvailable = info != null && info.bands.isNotEmpty;
    if (eqAvailable) {
      eqMin = info!.minDecibels;
      eqMax = info.maxDecibels;
      bands = List.generate(
        info.bands.length,
        (i) => i < savedBands.length
            ? savedBands[i].clamp(eqMin, eqMax).toDouble()
            : 0,
      );
      bandLabels = info.bands.map((band) {
        final hz = band.centerFrequency;
        return hz >= 1000
            ? '${(hz / 1000).toStringAsFixed(hz >= 10000 ? 0 : 1)}k'
            : hz.round().toString();
      }).toList();
    } else {
      bands = const [];
      bandLabels = const [];
    }

    bass=values[1] as double;
    treble=values[2] as double;
    preamp=values[3] as double;
    crossfade=values[4] as double;
    speed=values[5] as double;
    volume=values[6] as double;
    if (!mounted) return;
    setState(() {});
  }

  Widget slider(String title,double value,double min,double max,ValueChanged<double> onChanged)=>
      Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title), Slider(value:value,min:min,max:max,onChanged:onChanged)
      ]);

  Future<void> _band(int i,double v) async {
    setState(()=>bands[i]=v);
    await widget.player.setEqBand(i,v);
    await s.setEqBand(i,v);
  }

  Future<void> _resetEq() async {
    for (var i=0;i<bands.length;i++) {
      bands[i]=0;
      await widget.player.setEqBand(i,0);
      await s.setEqBand(i,0);
    }
    if (mounted) setState(() {});
  }

  Future<void> _showAppInfo() async {
    try {
      final info = await _packageInfo;
      if (!mounted) return;
      showAboutDialog(
        context: context,
        applicationName: 'MP3 by Glasi',
        applicationVersion: 'Version ${info.version} (Build ${info.buildNumber})',
        applicationLegalese: 'Musikplayer für Windows und Android',
        children: const [
          SizedBox(height: 8),
          Text('Spinning-Training, Musikbibliothek und BPM-Analyse.'),
        ],
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('App-Informationen nicht verfügbar: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar: AppBar(
      title: const Text('Audio & Einstellungen'),
      actions: [
        IconButton(
          icon: const Icon(Icons.info_outline),
          tooltip: 'Info über MP3 by Glasi',
          onPressed: _showAppInfo,
        ),
      ],
    ),
    body:ListView(padding:const EdgeInsets.all(20),children:[
      Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
        Text(eqAvailable ? '${bands.length}-Band EQ' : 'Equalizer',style:Theme.of(context).textTheme.headlineSmall),
        TextButton.icon(onPressed:_resetEq,icon:const Icon(Icons.restart_alt),label:const Text('Reset')),
      ]),
      const SizedBox(height:8),
      if (!eqAvailable)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            children: [
              const Text('Android-Equalizer ist momentan nicht verfügbar.'),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _refreshEq,
                icon: const Icon(Icons.refresh),
                label: const Text('Erneut prüfen'),
              ),
            ],
          ),
        )
      else
        SizedBox(height:220,child:Row(
          crossAxisAlignment:CrossAxisAlignment.stretch,
          children:List.generate(bands.length,(i)=>Expanded(child:Column(children:[
            Expanded(child:RotatedBox(quarterTurns:3,child:Slider(
              min:eqMin,max:eqMax,value:bands[i],onChanged:(v)=>_band(i,v),
            ))),
            Text(bandLabels[i],style:Theme.of(context).textTheme.labelSmall),
            Text(bands[i].toStringAsFixed(0),style:Theme.of(context).textTheme.labelSmall),
          ]))),
        )),
      if (eqAvailable)
        Text('Gerätebereich: ${eqMin.toStringAsFixed(0)} bis ${eqMax.toStringAsFixed(0)} dB'),
      const Divider(height:32),
      Text('Player-Lautstärke',style:Theme.of(context).textTheme.headlineSmall),
      const Text('Unabhängig von der Android-Medienlautstärke.'),
      slider('${(volume*100).round()} %',volume,0,1,(v){
        setState(()=>volume=v); widget.player.setVolume(v); s.setVolume(v);
      }),
      const Divider(height:32),
      Text('Sound',style:Theme.of(context).textTheme.headlineSmall),
      slider('Preamp  ${preamp.toStringAsFixed(1)} dB',preamp,-12,12,(v){
        setState(()=>preamp=v); widget.player.setPreamp(v); s.setPreamp(v);
      }),
      slider('Bass  ${bass.toStringAsFixed(0)} dB',bass,-12,12,(v){
        setState(()=>bass=v); widget.player.setBass(v); s.setBass(v);
      }),
      slider('Treble  ${treble.toStringAsFixed(0)} dB',treble,-12,12,(v){
        setState(()=>treble=v); widget.player.setTreble(v); s.setTreble(v);
      }),
      const Divider(height:32),
      Text('Wiedergabe',style:Theme.of(context).textTheme.headlineSmall),
      slider('Geschwindigkeit  ${speed.toStringAsFixed(2)}×',speed,.5,2,(v){
        setState(()=>speed=v); widget.player.setSpeed(v); s.setSpeed(v);
      }),
      slider(
        crossfade <= 0
            ? 'DJ-Crossfade: Aus'
            : 'DJ-Crossfade: ${crossfade.toStringAsFixed(0)} s',
        crossfade, 0, 12, (v) {
          setState(() => crossfade = v);
          unawaited(widget.player.setFadeDuration(v));
          unawaited(s.setCrossfade(v));
        },
      ),
      const SizedBox(height: 8),
      const Text(
        'Der alte Titel blendet aus, während der nächste einblendet – '
        'bei manuellen und automatischen Übergängen. '
        '0 s = Aus. Im Spinning-Modus bleibt Crossfade ausgeschaltet.',
      ),
      const Divider(height: 32),
      if (Platform.isWindows) ...[
        Text('Windows', style: Theme.of(context).textTheme.headlineSmall),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.library_music_outlined),
          title: const Text('Als Standard-Musikplayer festlegen'),
          subtitle: const Text('Öffnet Windows-Standard-Apps für die Dateizuordnung.'),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => WindowsDefaultAppNotice.openSettings(context),
        ),
        const Divider(height: 32),
      ],
      Text('Datenschutz', style: Theme.of(context).textTheme.headlineSmall),
      ValueListenableBuilder<bool>(
        valueListenable: TrainingPrivacyService.consent,
        builder: (context, allowed, _) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Herzfrequenzdaten erlauben'),
          subtitle: Text(allowed
              ? 'Aktiviert. Ausschalten beendet Pulserfassung; vorhandene Historie bleibt geschützt abrufbar.'
              : 'Deaktiviert. Musik und Training ohne Puls bleiben verfügbar.'),
          value: allowed,
          onChanged: _savingTrainingPrivacy ? null : _setTrainingConsent,
        ),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.delete_outline),
        title: const Text('Gespeicherte Trainingsdaten löschen'),
        onTap: _savingTrainingPrivacy ? null : _deleteTrainingData,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.privacy_tip_outlined),
        title: const Text('Datenschutzerklärung'),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => TrainingPrivacyNotice.openPolicy(context),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Online-Abgleich für BPM und Cover'),
        subtitle: const Text(
          'Optional: Titel und Interpret (ggf. Spieldauer) werden an '
          'Deezer, Apple/iTunes, MusicBrainz/Cover Art Archive und ggf. '
          'einen konfigurierten Amazon-Cover-Dienst übermittelt. '
          'Lokale Analyse und gespeicherte Cover bleiben verfügbar.',
        ),
        value: _onlineMetadataEnabled ?? false,
        onChanged: _onlineMetadataEnabled == null || _savingOnlineMetadata
            ? null
            : _setOnlineMetadata,
      ),
      const Divider(height: 32),
      Center(
        child: FutureBuilder<PackageInfo>(
          future: _packageInfo,
          builder: (context, snapshot) {
            final info = snapshot.data;
            if (info == null) return const SizedBox.shrink();
            return Text(
              'MP3 by Glasi · Version ${info.version} (Build ${info.buildNumber})',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            );
          },
        ),
      ),
      const SizedBox(height: 12),
    ]),
  );
}
