import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ark_app_config.dart';

/// Read-only WordPress content client for the tenant's own WordPress site.
///
/// Products, categories, cart and checkout remain on WooCommerce Store API.
/// Customer authentication and orders remain on the unified ARK Native API.
/// The complete Media Library is deliberately restricted to an administrator
/// session and is never fetched with a customer-only token.
class WordPressContentApi {
  WordPressContentApi({
    String? baseUrl,
    String? adminToken,
    http.Client? client,
  })  : baseUrl = baseUrl ?? ArkAppConfig.storeUrl,
        adminToken = adminToken,
        _client = client ?? http.Client();

  final String baseUrl;
  final String? adminToken;
  final http.Client _client;

  Uri _endpoint(String resource, {int page = 1, int perPage = 20, String search = ''}) {
    final normalized = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final uri = Uri.parse(normalized).resolve('wp-json/ark-native/v1/content/$resource');
    return uri.replace(queryParameters: <String, String>{
      'page': page.toString(),
      'per_page': perPage.clamp(1, 100).toString(),
      'tenant_id': ArkAppConfig.tenantId,
      if (search.trim().isNotEmpty) 'search': search.trim(),
    });
  }

  Future<WordPressContentPage> posts({int page = 1, int perPage = 20, String search = ''}) =>
      _get('posts', page: page, perPage: perPage, search: search);

  Future<WordPressContentPage> pages({int page = 1, int perPage = 20, String search = ''}) =>
      _get('pages', page: page, perPage: perPage, search: search);

  /// Administrator-only endpoint. The server checks the JWT and manage_options.
  Future<WordPressContentPage> media({int page = 1, int perPage = 30, String search = ''}) async {
    final token = adminToken?.trim() ?? '';
    if (token.isEmpty) {
      throw StateError('Sign in with the WordPress administrator account to access Media Library.');
    }
    return await _get('media', page: page, perPage: perPage, search: search, token: token);
  }

  Future<WordPressContentPage> _get(
    String resource, {
    required int page,
    required int perPage,
    required String search,
    String? token,
  }) async {
    final uri = _endpoint(resource, page: page, perPage: perPage, search: search);
    final headers = <String, String>{'Accept': 'application/json'};
    if (token != null) headers['Authorization'] = 'Bearer $token';

    http.Response response = await _client.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    if (response.statusCode == 404 || response.statusCode == 405) {
      // Hosts with disabled pretty REST rewrites can still serve rest_route.
      final fallback = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/').replace(
        path: '/',
        queryParameters: <String, String>{
          'rest_route': '/ark-native/v1/content/$resource',
          'page': page.toString(),
          'per_page': perPage.clamp(1, 100).toString(),
          'tenant_id': ArkAppConfig.tenantId,
          if (search.trim().isNotEmpty) 'search': search.trim(),
        },
      );
      response = await _client.get(fallback, headers: headers).timeout(const Duration(seconds: 20));
    }

    dynamic decoded;
    try {
      decoded = response.body.isEmpty ? <dynamic>[] : jsonDecode(response.body);
    } catch (_) {
      throw FormatException('WordPress $resource API returned non-JSON data (HTTP ${response.statusCode}).');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map ? decoded['message'] : null;
      throw Exception(message?.toString() ?? 'WordPress $resource request failed (HTTP ${response.statusCode}).');
    }
    if (decoded is! List) throw const FormatException('Unexpected WordPress content response.');
    final items = decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
    return WordPressContentPage(
      items: items,
      total: int.tryParse(response.headers['x-wp-total'] ?? '') ?? items.length,
      totalPages: int.tryParse(response.headers['x-wp-totalpages'] ?? '') ?? 1,
      page: page,
    );
  }

  void close() => _client.close();
}

class WordPressContentPage {
  const WordPressContentPage({
    required this.items,
    required this.total,
    required this.totalPages,
    required this.page,
  });

  final List<Map<String, dynamic>> items;
  final int total;
  final int totalPages;
  final int page;
}
