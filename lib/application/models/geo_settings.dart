class GeoSettings {
  final String shomeHost;
  final String phoneId;
  final String phoneName;
  final String homeSsid;
  final String mailruLogin;
  final String mailruPassword;
  final int updateIntervalSec;
  final bool enabled;

  GeoSettings({
    this.shomeHost = '192.168.1.100',
    this.phoneId = '',
    this.phoneName = '',
    this.homeSsid = '',
    this.mailruLogin = '',
    this.mailruPassword = '',
    this.updateIntervalSec = 30,
    this.enabled = true,
  });

  bool get isConfigured => phoneId.isNotEmpty;

  GeoSettings copyWith({
    String? shomeHost,
    String? phoneId,
    String? phoneName,
    String? homeSsid,
    String? mailruLogin,
    String? mailruPassword,
    int? updateIntervalSec,
    bool? enabled,
  }) {
    return GeoSettings(
      shomeHost: shomeHost ?? this.shomeHost,
      phoneId: phoneId ?? this.phoneId,
      phoneName: phoneName ?? this.phoneName,
      homeSsid: homeSsid ?? this.homeSsid,
      mailruLogin: mailruLogin ?? this.mailruLogin,
      mailruPassword: mailruPassword ?? this.mailruPassword,
      updateIntervalSec: updateIntervalSec ?? this.updateIntervalSec,
      enabled: enabled ?? this.enabled,
    );
  }
}
