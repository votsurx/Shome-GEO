import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'data/services/foreground_service.dart';
import 'data/services/secure_credentials.dart';
import 'presentation/screens/home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Читаем интервал из настроек
  final storedInterval = await SecureCredentials.read(
    SecureCredentials.updateIntervalKey,
  );
  final intervalSec =
      int.tryParse(storedInterval ?? '') ?? 60;
  final safeInterval = intervalSec.clamp(1, 300).toInt();

  await ForegroundServiceManager.init(
    intervalMs: safeInterval * 1000,
  );

  // Инициализируем сервис с интервалом
  await ForegroundServiceManager.init(intervalMs: safeInterval * 1000);

  FlutterForegroundTask.addTaskDataCallback((data) {
    debugPrint('📩 Из сервиса: $data');
    // Здесь можно обновить состояние
  });

  runApp(const ProviderScope(child: SHomeGeoApp()));
}

class SHomeGeoApp extends StatelessWidget {
  const SHomeGeoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SHome-GEO',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}