import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const pairingQrPrefix = 'SHOME-PAIR1';
const encryptedMessageVersion = 1;
const encryptedMessageAlgorithm = 'A256GCM';

const _pairingStoragePrefix = 'shome_pair_v1_';
const _counterStoragePrefix = 'shome_counter_v1_';

/// Ключевые данные одного сопряжённого Companion.
class PairingMaterial {
  const PairingMaterial({
    required this.phoneId,
    required this.pairingId,
    required this.secret,
  });

  final String phoneId;
  final String pairingId;

  /// Секрет ровно 32 байта, закодированный Base64URL без padding.
  /// Не логировать и не показывать после импорта QR.
  final String secret;

  List<int> get secretBytes => _decodeBase64Url(secret);
}

/// Сохраняет pairing secrets и создаёт AEAD-конверты для SHome.
///
/// Формат входного QR:
/// SHOME-PAIR1.`<base64url(UTF-8 JSON)>`
///
/// JSON:
/// {
///   "v": 1,
///   "product": "SHome",
///   "phoneId": "...",
///   "pairingId": "...",
///   "secret": `"<base64url 32-byte secret>"`
/// }
///
/// Формат JSON-конверта после sealJson:
/// {
///   "protocol": "SHOME-ENC1",
///   "v": 1,
///   "alg": "A256GCM",
///   "purpose": "heartbeat" | "presence",
///   "phoneId": "...",
///   "pairingId": "...",
///   "counter": 1,
///   "nonce": "`<base64url>`",
///   "ciphertext": "`<base64url>`",
///   "tag": "`<base64url>`"
/// }
class PairingCrypto {
  PairingCrypto({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const _product = 'SHome';
  static const _messageProtocol = 'SHOME-ENC1';

  static const _allowedPurposes = <String>{
    'heartbeat',
    'presence',
  };

  static final _aesGcm = AesGcm.with256bits();

  final FlutterSecureStorage _storage;

  /// Проверяет QR сопряжения, сохраняет секрет отдельно для phoneId
  /// и возвращает безопасные метаданные без раскрытия секрета.
  Future<PairingMaterial> pairFromQr(String rawQr) async {
    final pairing = parsePairingQr(rawQr);

    await _storage.write(
      key: _pairingKey(pairing.phoneId),
      value: jsonEncode({
        'v': 1,
        'pairingId': pairing.pairingId,
        'secret': pairing.secret,
      }),
    );

    await _storage.write(
      key: _counterKey(pairing.phoneId),
      value: '0',
    );

    return pairing;
  }

  /// Разбирает и валидирует QR, но ничего не сохраняет.
  static PairingMaterial parsePairingQr(String rawQr) {
    final parts = rawQr.trim().split('.');
    if (parts.length != 2 || parts.first != pairingQrPrefix) {
      throw const FormatException(
        'Неверный формат QR сопряжения SHome.',
      );
    }

    try {
      final decoded = jsonDecode(
        utf8.decode(_decodeBase64Url(parts[1])),
      );

      if (decoded is! Map ||
          decoded['v'] != 1 ||
          decoded['product'] != _product) {
        throw const FormatException(
          'QR сопряжения имеет неизвестную версию или продукт.',
        );
      }

      final phoneId = decoded['phoneId'];
      final pairingId = decoded['pairingId'];
      final rawSecret = decoded['secret'];

      if (phoneId is! String ||
          phoneId.trim().isEmpty ||
          phoneId.length > 128) {
        throw const FormatException(
          'В QR сопряжения отсутствует корректный phoneId.',
        );
      }

      if (pairingId is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(pairingId)) {
        throw const FormatException(
          'В QR сопряжения отсутствует корректный pairingId.',
        );
      }

      if (rawSecret is! String) {
        throw const FormatException(
          'В QR сопряжения отсутствует pairing secret.',
        );
      }

      final secretBytes = _decodeBase64Url(rawSecret);
      if (secretBytes.length != 32) {
        throw const FormatException(
          'Pairing secret должен быть ровно 32 байта.',
        );
      }

      return PairingMaterial(
        phoneId: phoneId.trim(),
        pairingId: pairingId,
        secret: _encodeBase64Url(secretBytes),
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Не удалось прочитать данные QR сопряжения.',
      );
    }
  }

  /// Проверяет, есть ли сопряжение для указанного телефона.
  Future<bool> isPaired(String phoneId) async {
    final raw = await _storage.read(key: _pairingKey(phoneId));
    return raw != null && raw.isNotEmpty;
  }

  /// Возвращает pairingId без выдачи самого секрета.
  Future<String?> readPairingId(String phoneId) async {
    final pairing = await _readPairing(phoneId);
    return pairing?.pairingId;
  }

  /// Удаляет сопряжение и счётчик только для указанного телефона.
  Future<void> unpair(String phoneId) async {
    await _storage.delete(key: _pairingKey(phoneId));
    await _storage.delete(key: _counterKey(phoneId));
  }

  /// Шифрует payload AES-256-GCM и возвращает JSON-конверт.
  ///
  /// purpose должен быть "heartbeat" или "presence".
  /// Счётчик увеличивается и сохраняется до шифрования, чтобы его нельзя
  /// было случайно повторно использовать после перезапуска приложения.
  Future<String> sealJson({
    required String phoneId,
    required String purpose,
    required Map<String, Object?> payload,
  }) async {
    if (!_allowedPurposes.contains(purpose)) {
      throw ArgumentError.value(purpose, 'purpose', 'Unsupported purpose');
    }

    final pairing = await _readPairing(phoneId);
    if (pairing == null) {
      throw StateError('Для этого phoneId нет сопряжения с SHome.');
    }

    final counter = await _nextCounter(phoneId);
    final nonce = _aesGcm.newNonce();

    final aad = utf8.encode(
      'SHome|v1|$purpose|${pairing.phoneId}|${pairing.pairingId}',
    );

    final plaintext = utf8.encode(jsonEncode(payload));

    final secretBox = await _aesGcm.encrypt(
      plaintext,
      secretKey: SecretKey(pairing.secretBytes),
      nonce: nonce,
      aad: aad,
    );

    final envelope = <String, Object?>{
      'protocol': _messageProtocol,
      'v': encryptedMessageVersion,
      'alg': encryptedMessageAlgorithm,
      'purpose': purpose,
      'phoneId': pairing.phoneId,
      'pairingId': pairing.pairingId,
      'counter': counter,
      'nonce': _encodeBase64Url(secretBox.nonce),
      'ciphertext': _encodeBase64Url(secretBox.cipherText),
      'tag': _encodeBase64Url(secretBox.mac.bytes),
    };

    return jsonEncode(envelope);
  }

  /// Проверяет структуру конверта и возвращает его метаданные.
  ///
  /// Используется для диагностик или подготовки входящего ответа;
  /// проверка подписи/расшифровка выполняется методом openJson().
  static EncryptedMessageHeader parseEnvelopeHeader(String rawEnvelope) {
    final decoded = jsonDecode(rawEnvelope);

    if (decoded is! Map) {
      throw const FormatException(
          'Encrypted envelope должен быть JSON object.');
    }

    final protocol = decoded['protocol'];
    final version = decoded['v'];
    final algorithm = decoded['alg'];
    final purpose = decoded['purpose'];
    final phoneId = decoded['phoneId'];
    final pairingId = decoded['pairingId'];
    final counter = decoded['counter'];
    final nonce = decoded['nonce'];
    final ciphertext = decoded['ciphertext'];
    final tag = decoded['tag'];

    if (protocol != _messageProtocol ||
        version != encryptedMessageVersion ||
        algorithm != encryptedMessageAlgorithm ||
        purpose is! String ||
        !_allowedPurposes.contains(purpose) ||
        phoneId is! String ||
        phoneId.isEmpty ||
        pairingId is! String ||
        pairingId.isEmpty ||
        counter is! int ||
        counter <= 0 ||
        nonce is! String ||
        ciphertext is! String ||
        tag is! String) {
      throw const FormatException(
        'Encrypted envelope содержит некорректные или неподдерживаемые поля.',
      );
    }

    final nonceBytes = _decodeBase64Url(nonce);
    final ciphertextBytes = _decodeBase64Url(ciphertext);
    final tagBytes = _decodeBase64Url(tag);

    if (nonceBytes.length != 12 || tagBytes.length != 16) {
      throw const FormatException(
        'Некорректная длина nonce или AES-GCM tag.',
      );
    }

    return EncryptedMessageHeader(
      purpose: purpose,
      phoneId: phoneId,
      pairingId: pairingId,
      counter: counter,
      nonce: nonceBytes,
      ciphertext: ciphertextBytes,
      tag: tagBytes,
    );
  }

  Future<PairingMaterial?> _readPairing(String phoneId) async {
    final raw = await _storage.read(key: _pairingKey(phoneId));
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          decoded['v'] != 1 ||
          decoded['pairingId'] is! String ||
          decoded['secret'] is! String) {
        throw const FormatException('Stored pairing data is invalid.');
      }

      final pairingId = decoded['pairingId'] as String;
      final secret = decoded['secret'] as String;
      final secretBytes = _decodeBase64Url(secret);

      if (pairingId.isEmpty || secretBytes.length != 32) {
        throw const FormatException('Stored pairing material is invalid.');
      }

      return PairingMaterial(
        phoneId: phoneId,
        pairingId: pairingId,
        secret: _encodeBase64Url(secretBytes),
      );
    } catch (_) {
      // Не используем повреждённые/неполные ключевые данные.
      return null;
    }
  }

  Future<int> _nextCounter(String phoneId) async {
    final key = _counterKey(phoneId);
    final raw = await _storage.read(key: key);
    final current = int.tryParse(raw ?? '') ?? 0;

    if (current >= 0x7ffffffffffffffe) {
      throw StateError(
        'Pairing counter исчерпан. Выполните повторное сопряжение.',
      );
    }

    final next = current + 1;
    await _storage.write(key: key, value: next.toString());
    return next;
  }

  String _pairingKey(String phoneId) =>
      '$_pairingStoragePrefix${_encodeBase64Url(utf8.encode(phoneId))}';

  String _counterKey(String phoneId) =>
      '$_counterStoragePrefix${_encodeBase64Url(utf8.encode(phoneId))}';
}

class EncryptedMessageHeader {
  const EncryptedMessageHeader({
    required this.purpose,
    required this.phoneId,
    required this.pairingId,
    required this.counter,
    required this.nonce,
    required this.ciphertext,
    required this.tag,
  });

  final String purpose;
  final String phoneId;
  final String pairingId;
  final int counter;
  final List<int> nonce;
  final List<int> ciphertext;
  final List<int> tag;
}

String _encodeBase64Url(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

List<int> _decodeBase64Url(String value) {
  try {
    return base64Url.decode(base64Url.normalize(value));
  } catch (_) {
    throw const FormatException('Некорректное Base64URL значение.');
  }
}
