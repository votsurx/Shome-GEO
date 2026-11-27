import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'heartbeat_client.dart';
import 'mailru_service.dart';
import 'secure_credentials.dart';
import 'pairing_crypto.dart';

/// Точка входа фонового сервиса.
@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(PresenceTaskHandler());
}

/// Обрабатывает heartbeat и отправку GPS через Mail.ru WebDAV.
class PresenceTaskHandler extends TaskHandler {
  static const int _failsBeforeAway = 1;

  int _consecutiveFails = 0;
  HeartbeatClient? _client;
  final PairingCrypto _pairingCrypto = PairingCrypto();
  String? _clientConfigFingerprint;
  bool _cycleRunning = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('🚀 PresenceTaskHandler запущен');

    // Не ждём первого таймера: сразу выполняем проверку heartbeat.
    await onRepeatEvent(timestamp);
  }

  /// Перечитывает параметры связки из Secure Storage.
  /// Это также подхватывает изменения настроек без перезапуска сервиса.
  Future<bool> _refreshHeartbeatClient() async {
    final host =
        (await SecureCredentials.read(SecureCredentials.shomeHostKey) ?? '')
            .trim();
    final phoneId =
        (await SecureCredentials.read(SecureCredentials.phoneIdKey) ?? '')
            .trim();
    final phoneName =
        (await SecureCredentials.read(SecureCredentials.phoneNameKey) ??
                'Телефон')
            .trim();

    if (host.isEmpty || phoneId.isEmpty) {
      _client = null;
      _clientConfigFingerprint = null;
      debugPrint(
        '❌ Heartbeat не настроен: отсутствует IP SHome или Phone ID',
      );
      return false;
    }

    final fingerprint = '$host|$phoneId|$phoneName';

    if (_client == null || _clientConfigFingerprint != fingerprint) {
      _client = HeartbeatClient(
        shomeHost: host,
        phoneId: phoneId,
        phoneName: phoneName.isEmpty ? 'Телефон' : phoneName,
      );
      _clientConfigFingerprint = fingerprint;
      debugPrint('🔧 Heartbeat настроен для Phone ID=$phoneId, SHome=$host');
    }

    return true;
  }

  @override
  Future<void> onRepeatEvent(DateTime timestamp) async {
    if (_cycleRunning) {
      debugPrint('⏭ Предыдущий цикл ещё выполняется — пропускаем запуск');
      return;
    }

    _cycleRunning = true;

    try {
      final enabledValue =
          await SecureCredentials.read(SecureCredentials.enabledKey);

      if (enabledValue != 'true') {
        debugPrint('⏸ Отслеживание выключено — цикл пропущен');
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final phoneId =
          (await SecureCredentials.read(SecureCredentials.phoneIdKey) ?? '')
              .trim();

      if (phoneId.isEmpty) {
        debugPrint('❌ Не задан Phone ID — цикл пропущен');
        return;
      }

      // Не считаем отсутствие сопряжения признаком ухода.
      if (!await _pairingCrypto.isPaired(phoneId)) {
        debugPrint('❌ Для выбранного Phone ID нет сопряжения с SHome');
        return;
      }

      final configured = await _refreshHeartbeatClient();
      final client = _client;
      if (!configured || client == null) return;

      final battery = await _getBattery();
      final heartbeatOk = await client.sendHeartbeat(battery: battery);

      if (heartbeatOk) {
        _consecutiveFails = 0;

        final now = DateTime.now().millisecondsSinceEpoch;
        await prefs.setInt('last_home_ts', now);
        await prefs.setBool('is_via_wifi', true);

        FlutterForegroundTask.sendDataToMain({
          'event': 'heartbeat_ok',
          'ts': now,
        });

        debugPrint('🏠 Зашифрованный heartbeat подтверждён SHome');
        return;
      }

      _consecutiveFails++;
      await prefs.setBool('is_via_wifi', false);

      FlutterForegroundTask.sendDataToMain({
        'event': 'heartbeat_fail',
        'fails': _consecutiveFails,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });

      debugPrint('❌ Цикл heartbeat не прошёл: $_consecutiveFails');

      if (_consecutiveFails < _failsBeforeAway) {
        debugPrint(
          '⏳ Ждём ещё ${_failsBeforeAway - _consecutiveFails} '
          'неудачных циклов перед определением ухода',
        );
        return;
      }

      debugPrint('🚶 SHome недоступен — получаем GPS');

      final position = await _getPosition();
      if (position == null) {
        debugPrint('❌ GPS не получен — Presence-запись не загружаем');
        return;
      }

      final mailruLogin =
          (await SecureCredentials.readMailruLogin() ?? '').trim();
      final mailruPassword = await SecureCredentials.readMailruPassword() ?? '';

      if (mailruLogin.isEmpty || mailruPassword.isEmpty) {
        debugPrint('❌ Не настроены учётные данные Mail.ru Cloud');
        return;
      }

      final connected = await MailruService.ensureConnected(
        login: mailruLogin,
        password: mailruPassword,
      );

      if (!connected) {
        debugPrint('❌ Не удалось подключиться к Mail.ru Cloud');
        return;
      }

      final now = DateTime.now().millisecondsSinceEpoch;

      final presencePayload = <String, Object?>{
        'phoneId': phoneId,
        'status': 'away',
        'lat': position.latitude,
        'lng': position.longitude,
        'accuracy': position.accuracy,
        'battery': battery,
        'ts': now,
        'companionVersion': '1.0.0',
      };

      final encryptedPresence = await _pairingCrypto.sealJson(
        phoneId: phoneId,
        purpose: 'presence',
        payload: presencePayload,
      );

      final path = '/SHome/presence/$phoneId.json';
      final uploaded = await MailruService.uploadFile(
        path,
        encryptedPresence,
      );

      if (!uploaded) {
        debugPrint('❌ Зашифрованная Presence-запись не загружена');
        return;
      }

      await prefs.setInt('last_gps_sent', now);

      FlutterForegroundTask.sendDataToMain({
        'event': 'gps_sent',
        'ts': now,
      });

      debugPrint('✅ Зашифрованная Presence-запись загружена в Mail.ru Cloud');
    } catch (error, stackTrace) {
      debugPrint('❌ PresenceTaskHandler.onRepeatEvent: $error');
      debugPrint('$stackTrace');
    } finally {
      _cycleRunning = false;
    }
  }

  Future<Position?> _getPosition() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        debugPrint('❌ Служба геолокации Android выключена');
        return null;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        debugPrint('❌ Нет разрешения на получение GPS');
        return null;
      }

      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 30),
        ),
      );
    } catch (error) {
      debugPrint('❌ Ошибка получения GPS: $error');
      return null;
    }
  }

  Future<int> _getBattery() async {
    // Пока battery_plus не подключён к этому коду.
    return 0;
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    debugPrint('🛑 Foreground service остановлен');
  }

  @override
  void onReceiveData(Object data) {}

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  @override
  void onNotificationDismissed() {}
}

/// Менеджер foreground service.
class ForegroundServiceManager {
  static int _intervalMs = 30000;
  static const int minIntervalMs = 1000;
  static const int maxIntervalMs = 300000;

  static Future<void> init({int intervalMs = 30000}) async {
    _intervalMs = intervalMs.clamp(minIntervalMs, maxIntervalMs).toInt();

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'shome_geo_service',
        channelName: 'SHome-GEO',
        channelDescription: 'Отправка координат в SHome',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(_intervalMs),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    debugPrint(
      '🔧 ForegroundServiceManager.init: interval=$_intervalMs ms',
    );
  }

  static Future<bool> start() async {
    final permission =
        await FlutterForegroundTask.checkNotificationPermission();

    if (permission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }

    if (await FlutterForegroundTask.isRunningService) {
      debugPrint('ℹ️ Foreground service уже запущен');
      return true;
    }

    await FlutterForegroundTask.startService(
      notificationTitle: 'SHome-GEO активно',
      notificationText: 'Фоновое отслеживание включено',
      callback: startCallback,
      serviceTypes: [ForegroundServiceTypes.location],
    );

    debugPrint('✅ Foreground service запущен');
    return true;
  }

  static Future<void> stop() async {
    await FlutterForegroundTask.stopService();
    debugPrint('⏹ Foreground service остановлен');
  }

  static Future<void> restart({required int intervalMs}) async {
    debugPrint('🔄 Перезапуск сервиса с интервалом $intervalMs мс');
    await stop();
    await init(intervalMs: intervalMs);
    await start();
  }

  static Future<bool> isRunning() async {
    return FlutterForegroundTask.isRunningService;
  }
}
