import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/services/secure_credentials.dart';
import '../models/geo_settings.dart';

final geoSettingsProvider =
NotifierProvider<GeoSettingsNotifier, GeoSettings>(
  GeoSettingsNotifier.new,
);

class GeoSettingsNotifier extends Notifier<GeoSettings> {
  int _loadGeneration = 0;

  late Future<void> _ready;

  Future<void> get ready => _ready;

  @override
  GeoSettings build() {
    final generation = ++_loadGeneration;
    _ready = _load(generation);
    return GeoSettings();
  }

  Future<void> _load(int generation) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Миграция старых настроек, включая Phone ID, имя и Mail.ru credentials.
      await SecureCredentials.migrateLegacySettings(prefs);

      final storedHost = await SecureCredentials.read(
        SecureCredentials.shomeHostKey,
      );
      final storedPhoneId = await SecureCredentials.read(
        SecureCredentials.phoneIdKey,
      );
      final storedPhoneName = await SecureCredentials.read(
        SecureCredentials.phoneNameKey,
      );
      final storedHomeSsid = await SecureCredentials.read(
        SecureCredentials.homeSsidKey,
      );
      final storedInterval = await SecureCredentials.read(
        SecureCredentials.updateIntervalKey,
      );
      final storedEnabled = await SecureCredentials.read(
        SecureCredentials.enabledKey,
      );
      final mailruLogin = await SecureCredentials.readMailruLogin();
      final mailruPassword = await SecureCredentials.readMailruPassword();

      debugPrint(
        'SECURE SETTINGS READ: '
            'phoneIdPresent=${(storedPhoneId ?? '').isNotEmpty}, '
            'phoneNamePresent=${(storedPhoneName ?? '').isNotEmpty}, '
            'enabled=${storedEnabled == 'true'}, '
            'interval=${int.tryParse(storedInterval ?? '')}',
      );

      // Не затираем более новые значения поздно завершившейся загрузкой.
      if (generation != _loadGeneration) return;

      state = GeoSettings(
        shomeHost: storedHost ?? '192.168.1.100',
        phoneId: storedPhoneId ?? '',
        phoneName: storedPhoneName ?? '',
        homeSsid: storedHomeSsid ?? '',
        updateIntervalSec: int.tryParse(storedInterval ?? '') ?? 60,
        enabled: storedEnabled == 'true',
        mailruLogin: mailruLogin ?? '',
        mailruPassword: mailruPassword ?? '',
      );

      debugPrint(
        'GEO SETTINGS LOAD: '
            'phoneIdPresent=${(storedPhoneId ?? '').isNotEmpty}, '
            'phoneNamePresent=${(storedPhoneName ?? '').isNotEmpty}, '
            'enabled=${storedEnabled == 'true'}',
      );
    } catch (error, stackTrace) {
      debugPrint('Не удалось загрузить настройки SHome-GEO: $error');
      debugPrint('$stackTrace');
    }
  }

  Future<void> update(GeoSettings settings) async {
    // Инвалидируем незавершённую первоначальную загрузку до первого await.
    ++_loadGeneration;

    // Сначала сохраняем настройки в Secure Storage.
    await SecureCredentials.writeSettings(
      shomeHost: settings.shomeHost,
      phoneId: settings.phoneId,
      phoneName: settings.phoneName,
      homeSsid: settings.homeSsid,
      updateIntervalSec: settings.updateIntervalSec,
      enabled: settings.enabled,
      mailruLogin: settings.mailruLogin,
      mailruPassword: settings.mailruPassword,
    );

    debugPrint(
      'SECURE SETTINGS WRITE: '
          'phoneIdPresent=${settings.phoneId.isNotEmpty}, '
          'phoneNamePresent=${settings.phoneName.isNotEmpty}, '
          'enabled=${settings.enabled}, '
          'interval=${settings.updateIntervalSec}',
    );

    // Удаляем прежние копии из SharedPreferences и синхронизируемый ими кэш.
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('shome_host');
    await prefs.remove('phone_id');
    await prefs.remove('phone_name');
    await prefs.remove('home_ssid');
    await prefs.remove('update_interval');
    await prefs.remove('enabled');
    await prefs.remove('mailru_login');
    await prefs.remove('mailru_password');

    // Сохраняем состояние только после успешной записи.
    state = settings;
  }

  /// Перечитывает настройки из Secure Storage.
  Future<void> reload() async {
    final generation = ++_loadGeneration;
    await _load(generation);
  }
}