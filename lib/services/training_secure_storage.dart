import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local training data: use the platform's protected storage, not plaintext
/// SharedPreferences. Serialize operations across service instances. Legacy
/// values are deleted only after an exact read-back of their protected copy.
class TrainingSecureStorage {
  static const _storage = FlutterSecureStorage();
  static Future<void> _tail = Future<void>.value();

  static String protectedKey(String legacyKey) => 'training_secure_v1_$legacyKey';

  static Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<void> _verifiedWrite(String key, String value) async {
    await _storage.write(key: key, value: value);
    if (await _storage.read(key: key) != value) {
      throw StateError('Geschützter Trainingsspeicher konnte nicht geprüft werden.');
    }
  }

  static Future<String?> _migrate(String key, String? Function(SharedPreferences) legacy) async {
    final prefs = await SharedPreferences.getInstance();
    final protected = protectedKey(key);
    final old = legacy(prefs);
    final current = await _storage.read(key: protected);
    if (old == null) return current;
    // A conflicting copy is never silently discarded.
    if (current != null && current != old) {
      throw StateError('Zwei unterschiedliche Trainingsdatenstände gefunden. Daten bleiben erhalten.');
    }
    if (current == null) await _verifiedWrite(protected, old);
    if (!await prefs.remove(key)) {
      throw StateError('Altdaten konnten noch nicht aus dem ungeschützten Speicher entfernt werden.');
    }
    return old;
  }

  static Future<String?> readString(String key) =>
      _serial(() => _migrate(key, (p) => p.getString(key)));

  static Future<void> writeString(String key, String value) =>
      _serial(() async {
        await _migrate(key, (p) => p.getString(key));
        await _verifiedWrite(protectedKey(key), value);
      });

  static Future<int?> readInt(String key) => _serial(() async {
    final value = await _migrate(key, (p) => p.getInt(key)?.toString());
    return value == null ? null : int.parse(value);
  });

  static Future<void> writeInt(String key, int value) => _serial(() async {
    await _migrate(key, (p) => p.getInt(key)?.toString());
    await _verifiedWrite(protectedKey(key), value.toString());
  });

  static Future<List<String>> readList(String key) => _serial(() async {
    final raw = await _migrate(key, (p) {
      final values = p.getStringList(key);
      return values == null ? null : jsonEncode(values);
    });
    if (raw == null) return <String>[];
    return List<String>.from(jsonDecode(raw) as List);
  });

  static Future<void> writeList(String key, List<String> value) =>
      _serial(() async {
        await _migrate(key, (p) {
          final values = p.getStringList(key);
          return values == null ? null : jsonEncode(values);
        });
        await _verifiedWrite(protectedKey(key), jsonEncode(value));
      });

  /// Explicit deletion removes both copies, including any legacy value.
  static Future<void> delete(String key) => _serial(() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(key) && !await prefs.remove(key)) {
      throw StateError('Altdaten konnten nicht gelöscht werden.');
    }
    await _storage.delete(key: protectedKey(key));
    if (await _storage.read(key: protectedKey(key)) != null) {
      throw StateError('Geschützte Daten konnten nicht gelöscht werden.');
    }
  });

  /// Upgrade pre-existing data even when new collection is disabled.
  /// Migration does not grant consent. No plaintext fallback is used.
  static Future<void> migrateExisting() async {
    await readString('spinning_session_history_v1');
    await readList('spinning_session_history_recovery_v1');
    await readString('custom_bpm_profiles_v1');
    await readInt('spinning_max_heart_rate_v1');
  }
}
