import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/ark_app_config.dart';

void main() {
  group('Customer WordPress subdirectory routing', () {
    const store = 'https://customer.example/wp';

    test('Store API keeps the WordPress install path', () {
      final uri = ArkAppConfig.resolveFrom(
        store,
        'wp-json/wc/store/v1/products',
      );
      expect(uri.origin, 'https://customer.example');
      expect(uri.path, '/wp/wp-json/wc/store/v1/products');
    });

    test('REST fallback keeps the WordPress install path', () {
      final uri = ArkAppConfig.restRoute(
        store,
        '/ark-native/v1/customer/orders/501',
        query: const {'tenant_id': 'tenant-123'},
      );
      expect(uri.origin, 'https://customer.example');
      expect(uri.path, '/wp/');
      expect(uri.queryParameters['rest_route'], '/ark-native/v1/customer/orders/501');
      expect(uri.queryParameters['tenant_id'], 'tenant-123');
    });

    test('Designer Store API preview resolves below the customer path', () {
      final uri = ArkAppConfig.resolveFrom(
        store,
        'wp-json/wc/store/v1/products/categories',
      );
      expect(uri.path, '/wp/wp-json/wc/store/v1/products/categories');
      expect(uri.host, 'customer.example');
      expect(uri.host, isNot('pluginstore.shop'));
    });

    test('root WordPress installations remain backward compatible', () {
      final uri = ArkAppConfig.resolveFrom(
        'https://store.example',
        'wp-json/wc/store/v1/products',
      );
      expect(uri.path, '/wp-json/wc/store/v1/products');

      final fallback = ArkAppConfig.restRoute(
        'https://store.example',
        '/ark-native/v1/auth/login',
      );
      expect(fallback.path, '/');
      expect(fallback.queryParameters['rest_route'], '/ark-native/v1/auth/login');
    });
  });
}
