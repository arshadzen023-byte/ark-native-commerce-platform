import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/ark_app_config.dart';
import 'package:glowhit_shopping/ark_tenant_scope.dart';

void main() {
  group('ARK tenant URL scoping', () {
    test('Designer requests use the owner UUID independently of build tenant', () {
      final uri = ArkTenantScope.withDesigner(
        Uri.parse('https://shop.example/wp-json/ark-designer/v1/config?refresh=1'),
        designerId: '11111111-2222-4333-8444-555555555555',
      );
      expect(uri.queryParameters['designer_id'], '11111111-2222-4333-8444-555555555555');
      expect(uri.queryParameters['tenant_id'], isNull);
      expect(uri.queryParameters['refresh'], '1');
    });

    test('two WordPress Designer owners stay isolated in request identity', () {
      final storeA = ArkTenantScope.withDesigner(
        Uri.parse('https://store-a.example/wp-json/ark-designer/v1/config'),
        designerId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      );
      final storeB = ArkTenantScope.withDesigner(
        Uri.parse('https://store-b.example/wp-json/ark-designer/v1/config'),
        designerId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      );
      expect(storeA.queryParameters['designer_id'], isNot(storeB.queryParameters['designer_id']));
      expect(storeA.host, isNot(storeB.host));
    });

    test('legacy Designer requests fall back to the build tenant', () {
      final uri = ArkTenantScope.withDesigner(
        Uri.parse('https://shop.example/wp-json/ark-designer/v1/config'),
        designerId: '',
      );
      expect(uri.queryParameters['designer_id'], ArkAppConfig.tenantId);
    });

    test('WooCommerce and broker tenant routing remains unchanged', () {
      final uri = ArkTenantScope.withTenant(
        Uri.parse('https://shop.example/wp-json/wc/store/v1/products'),
      );
      expect(uri.queryParameters['tenant_id'], ArkAppConfig.tenantId);
      expect(uri.queryParameters['designer_id'], isNull);
    });
  });

  group('WordPress tenant store routing', () {
    test('preserves the WordPress subdirectory in REST requests', () {
      final uri = ArkAppConfig.resolveFrom('https://shop.example/wp/', 'wp-json/wc/store/v1/products');
      expect(uri.toString(), 'https://shop.example/wp/wp-json/wc/store/v1/products');
    });

    test('normalizes a tenant WordPress URL without dropping its path', () {
      expect(ArkAppConfig.normalizeStoreUrl('https://shop.example/wp/'), 'https://shop.example/wp');
    });

    test('rejects insecure tenant store URLs', () {
      expect(() => ArkAppConfig.normalizeStoreUrl('http://shop.example'), throwsArgumentError);
    });

    test('customer and Store API routes share the configured tenant origin', () {
      final account = ArkTenantScope.customerApiUri('customer/orders');
      final products = ArkTenantScope.storeUri('wp-json/wc/store/v1/products');
      expect(account.host, 'pluginstore.shop');
      expect(products.host, 'pluginstore.shop');
      expect(account.path, '/wp-json/ark-native/v1/customer/orders');
      expect(products.path, '/wp-json/wc/store/v1/products');
    });
  });
}
