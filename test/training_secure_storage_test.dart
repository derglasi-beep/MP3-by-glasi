import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mp3_by_glasi/services/training_secure_storage.dart';
import 'package:mp3_by_glasi/services/training_privacy_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await TrainingPrivacyService.initialize();
  });

  test('consent defaults off and persists explicit opt-in and withdrawal', () async {
    expect(TrainingPrivacyService.allowed, isFalse);
    await TrainingPrivacyService.setConsent(true);
    await TrainingPrivacyService.initialize();
    expect(TrainingPrivacyService.allowed, isTrue);
    await TrainingPrivacyService.setConsent(false);
    await TrainingPrivacyService.initialize();
    expect(TrainingPrivacyService.allowed, isFalse);
  });

  test('legacy data is preserved, verified and removed from preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('spinning_session_history_v1', '[{"id":"one"}]');
    await prefs.setStringList('spinning_session_history_recovery_v1', ['damaged']);
    await prefs.setInt('spinning_max_heart_rate_v1', 180);
    await TrainingSecureStorage.migrateExisting();
    expect(await TrainingSecureStorage.readString('spinning_session_history_v1'), '[{"id":"one"}]');
    expect(await TrainingSecureStorage.readList('spinning_session_history_recovery_v1'), ['damaged']);
    expect(await TrainingSecureStorage.readInt('spinning_max_heart_rate_v1'), 180);
    expect(prefs.containsKey('spinning_session_history_v1'), isFalse);
    expect(prefs.containsKey('spinning_session_history_recovery_v1'), isFalse);
    expect(prefs.containsKey('spinning_max_heart_rate_v1'), isFalse);
    expect(TrainingPrivacyService.allowed, isFalse);
  });

  test('conflicting copies stay intact; no silent overwrite', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('example', 'legacy');
    const storage = FlutterSecureStorage();
    await storage.write(key: TrainingSecureStorage.protectedKey('example'), value: 'different');
    await expectLater(TrainingSecureStorage.readString('example'), throwsStateError);
    expect(prefs.getString('example'), 'legacy');
    expect(await storage.read(key: TrainingSecureStorage.protectedKey('example')), 'different');
  });

  test('explicit deletion removes both copies', () async {
    final prefs = await SharedPreferences.getInstance();
    await TrainingSecureStorage.writeString('example', 'protected');
    await prefs.setString('example', 'legacy');
    await TrainingSecureStorage.delete('example');
    expect(prefs.containsKey('example'), isFalse);
    expect(await TrainingSecureStorage.readString('example'), isNull);
  });
}
