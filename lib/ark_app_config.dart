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

  /// Normalize the exact WordPress site URL used by this APK, including
  /// WordPress subdirectory installations such as /wp/.
  static String get normalizedStoreUrl => normalizeStoreUrl(storeUrl);

  static String normalizeStoreUrl(String value) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
      throw ArgumentError.value(value, 'storeUrl', 'A valid HTTPS WordPress URL is required.');
    }
    final segments = parsed.pathSegments.where((part) => part.isNotEmpty).toList();
    final path = segments.isEmpty ? '' : '/${segments.join('/')}';
    return parsed.replace(path: path, query: null, fragment: null).toString().replaceFirst(RegExp(r'/$'), '');
  }

  static Uri resolveFrom(String baseUrl, String path) {
    final base = Uri.parse('${normalizeStoreUrl(baseUrl)}/');
    return base.resolve(path.replaceFirst(RegExp(r'^/+'), ''));
  }

  static const firebaseEnabled = bool.fromEnvironment(
    'ARK_FIREBASE_ENABLED',
    defaultValue: true,
  );
}
