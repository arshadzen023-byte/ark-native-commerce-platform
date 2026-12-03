import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../lib/wordpress_content_api.dart';

void main() {
  test('published posts are requested from the configured WordPress tenant', () async {
    Uri? requested;
    final client = MockClient((request) async {
      requested = request.url;
      return http.Response(
        jsonEncode([{'id': 7, 'type': 'post', 'title': 'News'}]),
        200,
        headers: {'x-wp-total': '21', 'x-wp-totalpages': '2'},
      );
    });
    final api = WordPressContentApi(baseUrl: 'https://shop.example', client: client);
    final result = await api.posts(page: 2, perPage: 12, search: 'news');
    expect(requested!.path, '/wp-json/ark-native/v1/content/posts');
    expect(requested!.queryParameters['page'], '2');
    expect(requested!.queryParameters['per_page'], '12');
    expect(requested!.queryParameters['tenant_id'], isNotEmpty);
    expect(requested!.queryParameters['search'], 'news');
    expect(result.total, 21);
    expect(result.totalPages, 2);
    expect(result.items.single['id'], 7);
    api.close();
  });

  test('Media Library requires an administrator token before network access', () async {
    var requested = false;
    final api = WordPressContentApi(
      baseUrl: 'https://shop.example',
      client: MockClient((request) async {
        requested = true;
        return http.Response('[]', 200);
      }),
    );
    await expectLater(api.media(), throwsA(isA<StateError>()));
    expect(requested, isFalse);
    api.close();
  });

  test('Media Library request carries the administrator bearer token', () async {
    String? authorization;
    final api = WordPressContentApi(
      baseUrl: 'https://shop.example',
      adminToken: 'admin-jwt',
      client: MockClient((request) async {
        authorization = request.headers['Authorization'];
        return http.Response(jsonEncode([{'id': 3, 'url': 'https://shop.example/image.jpg'}]), 200);
      }),
    );
    final result = await api.media();
    expect(authorization, 'Bearer admin-jwt');
    expect(result.items.single['id'], 3);
    api.close();
  });
}
