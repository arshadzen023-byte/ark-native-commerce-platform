import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'ark_app_config.dart';

/// Namespaces all device-persisted state by the immutable app tenant.
/// Account-owned caches additionally include the WordPress user ID decoded
/// from the signed session token, so signing into another account cannot
/// reveal the previous account's local addresses or notification state.
class ArkTenantScope {
  static String get tenantId {
    final raw = ArkAppConfig.tenantId.trim().toLowerCase();
    final safe = raw.replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
    return safe.isEmpty ? 'default' : safe;
  }

  static String key(String name) => 'ark_tenant_${tenantId}_${name.trim()}';

  static String accountId(String? token) {
    if (token == null || token.trim().isEmpty) return 'guest';
    final parts = token.trim().split('.');
    if (parts.length != 3) return 'guest';
    try {
      final payload = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final decoded = jsonDecode(payload);
      if (decoded is Map && decoded['sub'] != null) {
        final id = decoded['sub'].toString().trim();
        if (RegExp(r'^[0-9]+$').hasMatch(id)) return id;
      }
    } catch (_) {}
    return 'guest';
  }

  static String accountKey(String name, String? token) =>
      key('account_${accountId(token)}_${name.trim()}');

  /// One-time migration from the original single-tenant GlowHit preference
  /// keys. This keeps existing sessions and Designer work after the upgrade.
  static Future<void> migrateLegacy(SharedPreferences prefs) async {
    // Only the original GlowHit installation is allowed to import legacy
    // unscoped keys. A newly provisioned tenant must never inherit another
    // tenant's pre-existing device cache.
    if (!const ['pluginstore-main', 'pluginstore.shop'].contains(ArkAppConfig.tenantId)) return;
    final token = prefs.getString('glowhit_customer_session');
    Future<void> moveString(String legacy, String target) async {
      if (!prefs.containsKey(target)) {
        final value = prefs.getString(legacy);
        if (value != null) await prefs.setString(target, value);
      }
      await prefs.remove(legacy);
    }
    await moveString('glowhit_customer_session', key('customer_session'));
    await moveString('glowhit_published_splash_config', key('published_splash_config'));
    await moveString('glowhit_published_splash_image_path', key('published_splash_image_path'));
    await moveString('glowhit_published_designer_config', key('published_designer_config'));
    await moveString('glowhit_designer_draft_v1', key('designer_draft_v1'));
    await moveString('glowhit_designer_splash_config', key('designer_splash_config'));
    await moveString('glowhit_designer_last_server_sync', key('designer_last_server_sync'));
    await moveString('ark_push_installation_id', key('push_installation_id'));

    await moveString('glowhit_selected_delivery_address', accountKey('selected_delivery_address', token));
    await moveString('glowhit_saved_delivery_addresses', accountKey('saved_delivery_addresses', token));
    await moveString('glowhit_wc_cart_token', accountKey('wc_cart_token', token));

    final oldSearches = prefs.getStringList('glowhit_recent_searches');
    final newSearchKey = accountKey('recent_searches', token);
    if (!prefs.containsKey(newSearchKey) && oldSearches != null) {
      await prefs.setStringList(newSearchKey, oldSearches);
    }
    await prefs.remove('glowhit_recent_searches');
    final oldViewed = prefs.getStringList('glowhit_recent_viewed');
    final viewedKey = accountKey('recent_viewed', token);
    if (!prefs.containsKey(viewedKey) && oldViewed != null) {
      await prefs.setStringList(viewedKey, oldViewed);
    }
    await prefs.remove('glowhit_recent_viewed');
    final oldSeen = prefs.getInt('glowhit_notifications_seen_through_id');
    final seenKey = accountKey('notifications_seen_through_id', token);
    if (!prefs.containsKey(seenKey) && oldSeen != null) {
      await prefs.setInt(seenKey, oldSeen);
    }
    await prefs.remove('glowhit_notifications_seen_through_id');
  }

  static Uri withTenant(Uri uri) => uri.replace(
    queryParameters: <String, String>{
      ...uri.queryParameters,
      'tenant_id': ArkAppConfig.tenantId,
    },
  );

  static Uri storeUri(String path, {Map<String, String>? query}) {
    final uri = ArkAppConfig.resolve(path);
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  static Uri customerApiUri(String path, {Map<String, String>? query}) =>
      ArkAppConfig.resolve('wp-json/ark-native/v1/$path').replace(
        queryParameters: <String, String>{
          'tenant_id': ArkAppConfig.tenantId,
          ...?query,
        },
      );

  /// Public Designer config and SQL sliders are keyed by the app-owner UUID,
  /// not the central build broker's site-level tenant UUID. The fallback keeps
  /// legacy single-tenant builds working until they are rebuilt with this ID.
  static Uri withDesigner(Uri uri, {String? designerId}) {
    final selected = (designerId ?? ArkAppConfig.designerId).trim();
    return uri.replace(queryParameters: <String, String>{
      ...uri.queryParameters,
      'designer_id': selected.isNotEmpty ? selected : ArkAppConfig.tenantId,
    });
  }
}
