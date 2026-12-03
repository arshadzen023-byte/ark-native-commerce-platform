import 'package:flutter_test/flutter_test.dart';
import 'package:ark_native_commerce/ark_app_config.dart';
import 'package:ark_native_commerce/ark_tenant_scope.dart';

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
}
