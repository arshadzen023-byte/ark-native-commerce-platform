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
  static Uri resolve(String path) => resolveFrom(storeUrl, path);

  static Uri resolveFrom(String baseUrl, String path) {
    final normalized = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return Uri.parse(normalized).resolve(path);
  }

  static const firebaseEnabled = bool.fromEnvironment(
    'ARK_FIREBASE_ENABLED',
    defaultValue: true,
  );
}
