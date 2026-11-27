import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'pairing_crypto.dart';

/// Отправляет heartbeat SHome только в зашифрованном формате.
///
/// Открытый JSON heartbeat и незашифрованный /ping намеренно не используются.
class HeartbeatClient {
  HeartbeatClient({
    required this.shomeHost,
    this.port = 7777,
    required this.phoneId,
    required this.phoneName,
    PairingCrypto? pairingCrypto,
    http.Client? httpClient,
  })  : _pairingCrypto = pairingCrypto ?? PairingCrypto(),
        _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null;

  final String shomeHost;
  final int port;
  final String phoneId;
  final String phoneName;

  final PairingCrypto _pairingCrypto;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  /// Отправляет один зашифрованный heartbeat.
  ///
  /// Повторяется до трёх раз. Каждая попытка получает новый nonce и счётчик,
  /// поскольку sealJson вызывается заново.
  Future<bool> sendHeartbeat({
    required int battery,
  }) async {
    final host = shomeHost.trim();
    final id = phoneId.trim();

    if (host.isEmpty || id.isEmpty) {
      debugPrint('❌ Heartbeat не настроен: отсутствует адрес или phoneId');
      return false;
    }

    final uri = _heartbeatUri(host);
    const attempts = 3;
    const timeout = Duration(seconds: 3);
    const retryDelay = Duration(seconds: 2);

    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        // Каждой попытке выдаётся новый nonce и counter.
        final envelope = await _pairingCrypto.sealJson(
          phoneId: id,
          purpose: 'heartbeat',
          payload: {
            'phoneId': id,
            'phoneName': phoneName,
            'status': 'home',
            'battery': battery,
            'ts': DateTime.now().toUtc().millisecondsSinceEpoch,
          },
        );

        final response = await _httpClient
            .post(
          uri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: envelope,
        )
            .timeout(timeout);

        if (response.statusCode == 200) {
          debugPrint('💓 Зашифрованный heartbeat принят SHome '
              '(попытка $attempt/$attempts)');
          return true;
        }

        debugPrint(
          '❌ Heartbeat отклонён: HTTP ${response.statusCode} '
              '(попытка $attempt/$attempts)',
        );
      } on StateError catch (error) {
        debugPrint('❌ Heartbeat не отправлен: $error');
        return false;
      } catch (error) {
        debugPrint('💔 Heartbeat: ошибка попытки $attempt/$attempts: $error');
      }

      if (attempt < attempts) {
        await Future<void>.delayed(retryDelay);
      }
    }

    debugPrint('💔 Heartbeat: все $attempts попытки в цикле провалились');
    return false;
  }

  Uri _heartbeatUri(String host) {
    // Настройка Companion ожидает IP или hostname без схемы и порта.
    final normalizedHost = host
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceFirst(RegExp(r':\d+$'), '')
        .trim();

    if (normalizedHost.isEmpty) {
      throw const FormatException('Не задан адрес SHome.');
    }

    return Uri(
      scheme: 'http',
      host: normalizedHost,
      port: port,
      path: '/heartbeat',
    );
  }

  /// Закрывает HTTP-клиент, если он был создан этим объектом.
  void close() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }
}