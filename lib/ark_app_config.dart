/// Build-time identity for each ARK SaaS customer app.
/// Values are injected by the controlled GitHub build workflow; defaults keep
/// the existing GlowHit single-store installation backward compatible.
class ArkAppConfig {
  static const storeUrl = String.fromEnvironment(
    'ARK_STORE_URL',
    defaultValue: 'https://pluginstore.shop',
  );
  static const appName = String.fromEnvironment(
    'ARK_APP_NAME',
    defaultValue: 'GlowHit',
  );
  static const packageName = String.fromEnvironment(
    'ARK_PACKAGE_NAME',
    defaultValue: 'com.ark.glowhit',
  );
  static const appIconUrl = String.fromEnvironment(
    'ARK_APP_ICON_URL',
    defaultValue: '',
  );
  static const tenantId = String.fromEnvironment(
    'ARK_TENANT_ID',
    defaultValue: 'pluginstore.shop',
  );
  // Designer identity is a per-WordPress-app-owner UUID, distinct from the
  // site-level build broker tenant used for immutable app/cache isolation.
  static const designerId = String.fromEnvironment(
    'ARK_DESIGNER_ID',
    defaultValue: '',
  );
  static Uri resolve(String path) => resolveFrom(storeUrl, path);

  static Uri resolveFrom(String baseUrl, String path) {
    final normalized = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return Uri.parse(normalized).resolve(path);
  }

  /// Creates WordPress' canonical REST query URL without escaping a
  /// subdirectory installation (for example https://shop.example/wp/).
  /// Never replace the path with '/', because that would silently route a
  /// customer app from /wp/ to a different WordPress site at the domain root.
  static Uri restRoute(
    String baseUrl,
    String route, {
    Map<String, String>? query,
  }) {
    final normalized = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final base = Uri.parse(normalized);
    final normalizedRoute = route.startsWith('/') ? route : '/$route';
    return base.replace(queryParameters: <String, String>{
      ...base.queryParameters,
      'rest_route': normalizedRoute,
      ...?query,
    });
  }

  static const firebaseEnabled = bool.fromEnvironment(
    'ARK_FIREBASE_ENABLED',
    defaultValue: true,
  );
}
