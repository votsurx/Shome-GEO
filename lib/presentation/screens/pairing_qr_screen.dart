import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../application/state/geo_settings_provider.dart';
import '../../data/services/foreground_service.dart';
import '../../data/services/pairing_crypto.dart';

class PairingQrScreen extends ConsumerStatefulWidget {
  const PairingQrScreen({super.key});

  @override
  ConsumerState<PairingQrScreen> createState() => _PairingQrScreenState();
}

class _PairingQrScreenState extends ConsumerState<PairingQrScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  final PairingCrypto _pairingCrypto = PairingCrypto();

  bool _handled = false;
  bool _processing = false;
  bool _isPaired = false;
  bool _loadingPairing = true;

  @override
  void initState() {
    super.initState();
    _loadPairingState();
  }

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _loadPairingState() async {
    try {
      final settingsNotifier = ref.read(geoSettingsProvider.notifier);
      await settingsNotifier.ready;

      final settings = ref.read(geoSettingsProvider);
      final phoneId = settings.phoneId.trim();

      final paired =
          phoneId.isNotEmpty && await _pairingCrypto.isPaired(phoneId);

      if (!mounted) return;
      setState(() {
        _isPaired = paired;
        _loadingPairing = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isPaired = false;
        _loadingPairing = false;
      });
      _showMessage('Не удалось проверить сопряжение: $error');
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || _processing) return;

    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();

      if (value == null || !value.startsWith('$pairingQrPrefix.')) {
        continue;
      }

      _handled = true;
      unawaited(_scannerController.stop());
      unawaited(_confirmAndPair(value));
      return;
    }
  }

  Future<void> _confirmAndPair(String rawQr) async {
    if (mounted) {
      setState(() => _processing = true);
    }

    try {
      final pairing = PairingCrypto.parsePairingQr(rawQr);
      if (!mounted) return;

      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Подтвердить сопряжение'),
          content: Text(
            'Подключить этот Companion к телефону SHome '
            'с ID «${pairing.phoneId}»?\n\n'
            'Ключ сопряжения будет сохранён в защищённом хранилище.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Сопрячь'),
            ),
          ],
        ),
      );

      if (!mounted) return;

      if (approved != true) {
        setState(() {
          _processing = false;
          _handled = false;
        });
        await _scannerController.start();
        return;
      }

      final settingsNotifier = ref.read(geoSettingsProvider.notifier);
      await settingsNotifier.ready;

      // Секрет хранится отдельно для каждого phoneId.
      await _pairingCrypto.pairFromQr(rawQr);

      final settings = ref.read(geoSettingsProvider);
      await settingsNotifier.update(
        settings.copyWith(phoneId: pairing.phoneId),
      );

      if (!mounted) return;

      setState(() {
        _isPaired = true;
        _processing = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Сопряжение с телефоном «${pairing.phoneId}» сохранено.',
          ),
        ),
      );

      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _processing = false;
        _handled = false;
      });

      _showMessage('Не удалось выполнить сопряжение: $error');
      await _scannerController.start();
    }
  }

  Future<void> _unpairCurrentPhone() async {
    final settingsNotifier = ref.read(geoSettingsProvider.notifier);
    await settingsNotifier.ready;
    if (!mounted) return;

    final settings = ref.read(geoSettingsProvider);
    final phoneId = settings.phoneId.trim();

    if (phoneId.isEmpty) {
      _showMessage('Нет выбранного телефона для отвязки.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Отвязать телефон?'),
        content: Text(
          'Удалить сопряжение для «$phoneId» на этом Companion? '
          'Фоновое отслеживание будет остановлено. '
          'Другие pairing-ключи не затрагиваются.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Отвязать'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _processing = true);

    try {
      await ForegroundServiceManager.stop();
      await _pairingCrypto.unpair(phoneId);

      await settingsNotifier.update(
        settings.copyWith(
          phoneId: '',
          phoneName: '',
          enabled: false,
        ),
      );

      if (!mounted) return;

      setState(() {
        _isPaired = false;
        _processing = false;
        _handled = false;
      });

      _showMessage('Телефон отвязан. Для работы отсканируйте новый QR SHome.');
    } catch (error) {
      if (!mounted) return;

      setState(() => _processing = false);
      _showMessage('Не удалось отвязать телефон: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(geoSettingsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Сопряжение с SHome'),
        actions: [
          if (_isPaired)
            IconButton(
              tooltip: 'Отвязать текущий телефон',
              onPressed: _processing ? null : _unpairCurrentPhone,
              icon: const Icon(Icons.link_off),
            ),
          IconButton(
            tooltip: 'Переключить камеру',
            onPressed: _processing ? null : _scannerController.switchCamera,
            icon: const Icon(Icons.cameraswitch),
          ),
          IconButton(
            tooltip: 'Вспышка',
            onPressed: _processing ? null : _scannerController.toggleTorch,
            icon: const Icon(Icons.flash_on),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scannerController,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 28,
            child: Card(
              color: Colors.black87,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _loadingPairing
                      ? 'Проверяем состояние сопряжения…'
                      : _processing
                          ? 'Выполняется операция…'
                          : _isPaired
                              ? 'Текущий телефон: ${settings.phoneId}. '
                                  'Для добавления другого телефона '
                                  'отсканируйте его QR-код.'
                              : 'Наведите камеру на QR сопряжения, '
                                  'созданный в SHome.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
