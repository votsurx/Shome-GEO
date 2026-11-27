import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../application/models/geo_settings.dart';
import '../../application/state/geo_settings_provider.dart';
import '../../data/services/foreground_service.dart';
import 'pairing_qr_screen.dart';
import '../../data/services/pairing_crypto.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(geoSettingsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: const Text('Включить отслеживание'),
            subtitle: const Text('Автоматически отправлять координаты'),
            value: settings.enabled,
            onChanged: (value) {
              ref.read(geoSettingsProvider.notifier).update(
                settings.copyWith(enabled: value),
              );
            },
          ),
          const Divider(height: 32),

          _buildCard(
            context: context,
            icon: Icons.qr_code_2,
            color: Colors.deepPurple,
            title: 'Сопряжение с SHome',
            subtitle: settings.phoneId.isEmpty
                ? 'Отсканировать QR-код из SHome'
                : 'Текущий телефон: ${settings.phoneName} (${settings.phoneId})',
            onTap: () => _openPairing(context, ref),
          ),

          _buildCard(
            context: context,
            icon: Icons.cloud,
            color: Colors.lightBlue,
            title: 'Mail.ru Cloud',
            subtitle: settings.mailruLogin.isEmpty
                ? 'Не настроено'
                : settings.mailruLogin,
            onTap: () => _showMailruDialog(context, ref, settings),
          ),

          _buildCard(
            context: context,
            icon: Icons.router,
            color: Colors.cyan,
            title: 'SHome (планшет)',
            subtitle: settings.shomeHost.isEmpty
                ? 'Не настроено'
                : settings.shomeHost,
            onTap: () => _showShomeHostDialog(context, ref, settings),
          ),

          _buildCard(
            context: context,
            icon: Icons.timer,
            color: Colors.orange,
            title: 'Интервал отправки',
            subtitle: '${settings.updateIntervalSec} сек',
            onTap: () => _showIntervalDialog(context, ref, settings),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required BuildContext context,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: color, size: 32),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  // ─── ДИАЛОГИ ───

  void _showMailruDialog(
      BuildContext context, WidgetRef ref, GeoSettings settings) {
    final loginCtrl = TextEditingController(text: settings.mailruLogin);
    final passCtrl = TextEditingController(text: settings.mailruPassword);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mail.ru Cloud'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: loginCtrl,
              decoration: const InputDecoration(
                labelText: 'Логин',
                hintText: 'user@mail.ru',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: passCtrl,
              decoration: const InputDecoration(
                labelText: 'Пароль для внешних приложений',
              ),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              ref.read(geoSettingsProvider.notifier).update(
                    settings.copyWith(
                      mailruLogin: loginCtrl.text.trim(),
                      mailruPassword: passCtrl.text,
                    ),
                  );
              Navigator.pop(ctx);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }

  void _showShomeHostDialog(
      BuildContext context, WidgetRef ref, GeoSettings settings) {
    final ctrl = TextEditingController(text: settings.shomeHost);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Shome (планшет)'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'IP адрес',
            hintText: '192.168.1.100',
          ),
          keyboardType: TextInputType.number,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              ref.read(geoSettingsProvider.notifier).update(
                    settings.copyWith(shomeHost: ctrl.text.trim()),
                  );
              Navigator.pop(ctx);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }

  void _showIntervalDialog(
      BuildContext context, WidgetRef ref, GeoSettings settings) {
    final ctrl =
        TextEditingController(text: settings.updateIntervalSec.toString());

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final interval = int.tryParse(ctrl.text) ?? 0;
          final isValid = interval >= 1 && interval <= 300;

          return AlertDialog(
            title: const Text('Интервал отправки'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  decoration: const InputDecoration(
                    labelText: 'Секунды',
                    helperText: 'от 1 до 300 секунд',
                  ),
                  keyboardType: TextInputType.number,
                  onChanged: (val) {
                    setDialogState(() {});
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: !isValid
                    ? null
                    : () async {
                        // Сохраняем настройки
                        await ref.read(geoSettingsProvider.notifier).update(
                              settings.copyWith(updateIntervalSec: interval),
                            );

                        // Перезапускаем сервис, если он запущен
                        if (await ForegroundServiceManager.isRunning()) {
                          debugPrint('🔄 Перезапуск сервиса');
                          await ForegroundServiceManager.restart(
                            intervalMs: interval * 1000,
                          );
                        }

                        if (!context.mounted) return;
                        Navigator.pop(ctx);
                      },
                child: const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
  }
  Future<void> _openPairing(BuildContext context, WidgetRef ref) async {
    final paired = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PairingQrScreen(),
      ),
    );

    if (!context.mounted || paired != true) return;

    final settings = ref.read(geoSettingsProvider);
    final isPaired = settings.phoneId.isNotEmpty &&
        await PairingCrypto().isPaired(settings.phoneId);

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isPaired
              ? 'Сопряжение сохранено для ${settings.phoneId}.'
              : 'Сопряжение не найдено.',
        ),
      ),
    );
  }
}

class _PhoneDialog extends StatefulWidget {
  const _PhoneDialog({
    required this.initialId,
    required this.initialName,
    required this.onSave,
  });

  final String initialId;
  final String initialName;
  final Future<void> Function(String phoneId, String phoneName) onSave;

  @override
  State<_PhoneDialog> createState() => _PhoneDialogState();
}

class _PhoneDialogState extends State<_PhoneDialog> {
  late final TextEditingController _idController;
  late final TextEditingController _nameController;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _idController = TextEditingController(text: widget.initialId);
    _nameController = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _idController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final phoneId = _idController.text.trim();
    final phoneName = _nameController.text.trim();

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.onSave(phoneId, phoneName);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Не удалось сохранить настройки: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Связка'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _idController,
              enabled: !_saving,
              decoration: const InputDecoration(
                labelText: 'Phone ID',
                hintText: 'phone_1',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nameController,
              enabled: !_saving,
              decoration: const InputDecoration(
                labelText: 'Название',
                hintText: 'Мой телефон',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
              : const Text('Сохранить'),
        ),
      ],
    );
  }
}
