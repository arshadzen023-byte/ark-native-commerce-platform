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
  static const appIconUrl = String.fromEnvironment(\n    'ARK_APP_ICON_URL',\n    defaultValue: '',\n  );\n  static const tenantId = String.fromEnvironment(
    'ARK_TENANT_ID',
    defaultValue: 'pluginstore.shop',
  );
  static const firebaseEnabled = bool.fromEnvironment(
    'ARK_FIREBASE_ENABLED',
    defaultValue: true,
  );
}
