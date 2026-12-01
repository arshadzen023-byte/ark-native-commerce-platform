import 'dart:convert';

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

  static Uri withTenant(Uri uri) => uri.replace(
    queryParameters: <String, String>{
      ...uri.queryParameters,
      'tenant_id': ArkAppConfig.tenantId,
    },
  );
}
