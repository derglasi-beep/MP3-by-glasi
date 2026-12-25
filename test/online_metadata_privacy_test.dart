import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3_by_glasi/services/online_artwork_service.dart';
import 'package:mp3_by_glasi/services/online_bpm_service.dart';
import 'package:mp3_by_glasi/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingClient implements HttpClient {
  int requests = 0;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests++;
    throw const SocketException('network intentionally disabled in test');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('online lookups are off by default and respect saved opt-in', () async {
    final settings = SettingsService();
    final bpmClient = _RecordingClient();
    final coverClient = _RecordingClient();
    final bpm = OnlineBpmService(client: bpmClient);
    final cover = OnlineArtworkService(client: coverClient);
    addTearDown(bpm.dispose);
    addTearDown(cover.dispose);

    Future<void> lookupBoth() async {
      await bpm.lookup(title: 'Example song', artist: 'Example artist');
      await cover.lookup(title: 'Example song', artist: 'Example artist');
    }

    expect(await settings.onlineMetadataEnabled, isFalse);
    await lookupBoth();
    expect(bpmClient.requests, 0);
    expect(coverClient.requests, 0);

    await settings.setOnlineMetadataEnabled(true);
    expect(await SettingsService().onlineMetadataEnabled, isTrue);
    await lookupBoth();
    expect(bpmClient.requests, greaterThan(0));
    expect(coverClient.requests, greaterThan(0));

    final bpmRequests = bpmClient.requests;
    final coverRequests = coverClient.requests;
    await settings.setOnlineMetadataEnabled(false);
    await lookupBoth();
    expect(bpmClient.requests, bpmRequests);
    expect(coverClient.requests, coverRequests);
  });
}
