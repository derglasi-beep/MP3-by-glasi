import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'training_secure_storage.dart';

/// A versioned, explicit opt-in. Missing or unreadable preferences fail closed.
class TrainingPrivacyService {
  static const _key = 'training_health_consent_v1';
  static final ValueNotifier<bool> _consent = ValueNotifier(false);
  static ValueListenable<bool> get consent => _consent;
  static bool get allowed => _consent.value;

  static Future<void> initialize() async {
    _consent.value = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      _consent.value = prefs.getBool(_key) == true;
    } catch (_) {
      // No implicit consent.
    }
  }

  static Future<void> setConsent(bool allowed) async {
    // Revoke in memory immediately so pending readings cannot enter a session.
    if (!allowed) _consent.value = false;
    if (allowed) await TrainingSecureStorage.migrateExisting();
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_key, allowed)) {
      throw StateError('Einwilligung konnte nicht gespeichert werden.');
    }
    _consent.value = allowed;
  }
}
