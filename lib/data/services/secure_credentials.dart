import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureCredentials {
  SecureCredentials._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static const String shomeHostKey = 'geo_shome_host';
  static const String phoneIdKey = 'geo_phone_id';
  static const String phoneNameKey = 'geo_phone_name';
  static const String homeSsidKey = 'geo_home_ssid';
  static const String updateIntervalKey = 'geo_update_interval';
  static const String enabledKey = 'geo_enabled';
  static const String mailruLoginKey = 'geo_mailru_login';
  static const String mailruPasswordKey = 'geo_mailru_password';

  static Future<String?> read(String key) {
    return _storage.read(key: key);
  }

  static Future<void> write(String key, String value) async {
    await _storage.write(key: key, value: value);
  }

  static Future<void> delete(String key) async {
    await _storage.delete(key: key);
  }

  static Future<String?> readMailruLogin() => read(mailruLoginKey);

  static Future<String?> readMailruPassword() => read(mailruPasswordKey);

  /// Сохраняет все настройки Companion в Secure Storage.
  static Future<void> writeSettings({
    required String shomeHost,
    required String phoneId,
    required String phoneName,
    required String homeSsid,
    required int updateIntervalSec,
    required bool enabled,
    required String mailruLogin,
    required String mailruPassword,
  }) async {
    await write(shomeHostKey, shomeHost);
    await write(phoneIdKey, phoneId);
    await write(phoneNameKey, phoneName);
    await write(homeSsidKey, homeSsid);
    await write(updateIntervalKey, updateIntervalSec.toString());
    await write(enabledKey, enabled.toString());

    await _writeOrDelete(mailruLoginKey, mailruLogin.trim());
    await _writeOrDelete(mailruPasswordKey, mailruPassword);
  }

  /// Переносит прежние настройки из SharedPreferences.
  ///
  /// Если настройка уже есть в Secure Storage, она сохраняется.
  /// Старое значение удаляется только после успешной проверки/записи.
  static Future<void> migrateLegacySettings(
      SharedPreferences prefs,
      ) async {
    await _migrateString(
      prefs: prefs,
      oldKey: 'shome_host',
      secureKey: shomeHostKey,
    );
    await _migrateString(
      prefs: prefs,
      oldKey: 'phone_id',
      secureKey: phoneIdKey,
    );
    await _migrateString(
      prefs: prefs,
      oldKey: 'phone_name',
      secureKey: phoneNameKey,
    );
    await _migrateString(
      prefs: prefs,
      oldKey: 'home_ssid',
      secureKey: homeSsidKey,
    );
    await _migrateInt(
      prefs: prefs,
      oldKey: 'update_interval',
      secureKey: updateIntervalKey,
    );
    await _migrateBool(
      prefs: prefs,
      oldKey: 'enabled',
      secureKey: enabledKey,
    );
    await _migrateString(
      prefs: prefs,
      oldKey: 'mailru_login',
      secureKey: mailruLoginKey,
    );
    await _migrateString(
      prefs: prefs,
      oldKey: 'mailru_password',
      secureKey: mailruPasswordKey,
    );

    // Удаляем остатки удалённого облачного MQTT.
    await prefs.remove('cloud_mqtt_host');
    await prefs.remove('cloud_mqtt_port');
    await prefs.remove('cloud_mqtt_user');
    await prefs.remove('cloud_mqtt_password');
  }

  static Future<void> _migrateString({
    required SharedPreferences prefs,
    required String oldKey,
    required String secureKey,
  }) async {
    if (!prefs.containsKey(oldKey)) return;

    final oldValue = prefs.getString(oldKey);
    final currentValue = await read(secureKey);

    if ((currentValue == null || currentValue.isEmpty) &&
        oldValue != null &&
        oldValue.isNotEmpty) {
      await write(secureKey, oldValue);
    }

    await prefs.remove(oldKey);
  }

  static Future<void> _migrateInt({
    required SharedPreferences prefs,
    required String oldKey,
    required String secureKey,
  }) async {
    if (!prefs.containsKey(oldKey)) return;

    final oldValue = prefs.getInt(oldKey);
    final currentValue = await read(secureKey);

    if ((currentValue == null || currentValue.isEmpty) &&
        oldValue != null) {
      await write(secureKey, oldValue.toString());
    }

    await prefs.remove(oldKey);
  }

  static Future<void> _migrateBool({
    required SharedPreferences prefs,
    required String oldKey,
    required String secureKey,
  }) async {
    if (!prefs.containsKey(oldKey)) return;

    final oldValue = prefs.getBool(oldKey);
    final currentValue = await read(secureKey);

    if ((currentValue == null || currentValue.isEmpty) &&
        oldValue != null) {
      await write(secureKey, oldValue.toString());
    }

    await prefs.remove(oldKey);
  }

  static Future<void> _writeOrDelete(String key, String value) async {
    if (value.isEmpty) {
      await delete(key);
    } else {
      await write(key, value);
    }
  }
}