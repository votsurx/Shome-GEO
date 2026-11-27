import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/geo_settings.dart';

final geoSettingsProvider =
NotifierProvider<GeoSettingsNotifier, GeoSettings>(() {
  return GeoSettingsNotifier();
});

class GeoSettingsNotifier extends Notifier<GeoSettings> {
  @override
  GeoSettings build() {
    _load();
    return GeoSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = GeoSettings(
      shomeHost: prefs.getString('shome_host') ?? '172.50.0.100',
      phoneId: prefs.getString('phone_id') ?? '',
      phoneName: prefs.getString('phone_name') ?? '',
      mailruLogin: prefs.getString('mailru_login') ?? '',
      mailruPassword: prefs.getString('mailru_password') ?? '',
      updateIntervalSec: prefs.getInt('update_interval') ?? 60,
      enabled: prefs.getBool('enabled') ?? false,
    );
  }

  Future<void> update(GeoSettings settings) async {
    state = settings;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('shome_host', settings.shomeHost);
    await prefs.setString('phone_id', settings.phoneId);
    await prefs.setString('phone_name', settings.phoneName);
    await prefs.setString('mailru_login', settings.mailruLogin);
    await prefs.setString('mailru_password', settings.mailruPassword);
    await prefs.setInt('update_interval', settings.updateIntervalSec);
    await prefs.setBool('enabled', settings.enabled);
  }
}