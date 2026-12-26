/// Single source of truth for client application version metadata.
///
/// Release builds inject `APP_VERSION` and `APP_BUILD` directly from
/// `apps/client/pubspec.yaml` via `--dart-define` / `-dDartDefines`.
class AppInfo {
  AppInfo._();

  static const String appName = 'Easy Ledger';

  static const String version = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.4.13',
  );

  static const String buildNumber = String.fromEnvironment(
    'APP_BUILD',
    defaultValue: '23',
  );

  /// e.g. `v0.1.1`
  static String get displayVersion => 'v$version';

  /// e.g. `v0.1.1+2`
  static String get fullVersion => 'v$version+$buildNumber';
}
