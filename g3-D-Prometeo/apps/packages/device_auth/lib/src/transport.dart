import 'package:http/http.dart' as http;

import 'transport_browser.dart'
    if (dart.library.io) 'transport_io.dart' as platform;

/// Native adds only the explicitly supplied CA; web uses browser trust.
http.Client createIdentityTransport() => platform.createTransport();

Uri identityOrigin([String value = const String.fromEnvironment(
  'RESTAURANT_API_URL',
  defaultValue: 'https://localhost:8443',
)]) {
  final uri = Uri.parse(value.trim());
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('INVALID_RESTAURANT_API_URL');
  }
  return uri.replace(path: '/');
}
