import 'package:flutter/foundation.dart';

enum AppEnvironment { development, staging, production }

enum DataSourceMode { fake, api }

/// Public build configuration. Never put secrets in dart-defines.
final class AppConfig {
  const AppConfig._(this.environment, this.dataSourceMode, this.apiBaseUri);

  final AppEnvironment environment;
  final DataSourceMode dataSourceMode;
  final Uri? apiBaseUri;

  factory AppConfig.fromEnvironment() => AppConfig.parse(
    appEnv: const String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'development',
    ),
    dataSourceMode: const String.fromEnvironment(
      'DATA_SOURCE_MODE',
      defaultValue: 'fake',
    ),
    apiBaseUri: const String.fromEnvironment('API_BASE_URI'),
    allowLocalHttp:
        kDebugMode && const bool.fromEnvironment('LOCAL_HTTP_DEBUG'),
  );

  factory AppConfig.parse({
    String appEnv = 'development',
    String dataSourceMode = 'fake',
    String apiBaseUri = '',
    bool allowLocalHttp = false,
  }) {
    final environment = switch (appEnv) {
      'development' => AppEnvironment.development,
      'staging' => AppEnvironment.staging,
      'production' => AppEnvironment.production,
      _ => throw const FormatException('Invalid APP_ENV'),
    };
    final mode = switch (dataSourceMode) {
      'fake' => DataSourceMode.fake,
      'api' => DataSourceMode.api,
      _ => throw const FormatException('Invalid DATA_SOURCE_MODE'),
    };
    if (mode == DataSourceMode.fake) {
      if (apiBaseUri.isNotEmpty) {
        throw const FormatException('API_BASE_URI must be empty in fake mode');
      }
      return AppConfig._(environment, mode, null);
    }
    final uri = Uri.tryParse(apiBaseUri);
    final host = uri?.host.toLowerCase() ?? '';
    // The API mode is intended for a real remote service, so require HTTPS and
    // reject sample/reserved hosts up front. This catches an unfinished build
    // configuration before the app starts making requests to a placeholder.
    final placeholder =
        host == 'localhost' ||
        host == 'example.com' ||
        host.endsWith('.example.com') ||
        host == 'example.org' ||
        host.endsWith('.example.org') ||
        host == 'example.net' ||
        host.endsWith('.example.net') ||
        host.endsWith('.example') ||
        host.endsWith('.invalid') ||
        host.endsWith('.test');
    // Keep this validation strict: credentials, query parameters and fragments
    // do not belong in a public base URL, and surrounding whitespace or angle
    // brackets usually indicate a copied placeholder that was never replaced.
    final localHttp =
        allowLocalHttp &&
        environment == AppEnvironment.development &&
        uri?.scheme == 'http' &&
        _isLocalDevelopmentHost(host);
    if (uri == null ||
        (uri.scheme != 'https' && !localHttp) ||
        host.isEmpty ||
        host.endsWith('.') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        apiBaseUri.trim() != apiBaseUri ||
        (placeholder && !localHttp) ||
        apiBaseUri.contains('<') ||
        apiBaseUri.contains('>')) {
      throw const FormatException('Invalid API_BASE_URI');
    }
    return AppConfig._(environment, mode, uri);
  }

  static bool _isLocalDevelopmentHost(String host) {
    if (host == 'localhost' || host == '10.0.2.2') return true;
    final octets = host.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.any((octet) => octet == null)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    final validIpv4 = octets.every(
      (octet) => octet != null && octet >= 0 && octet <= 255,
    );
    if (!validIpv4) return false;

    return first == 127 ||
        first == 10 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }
}
