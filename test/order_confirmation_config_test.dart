import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';

void main() {
  group('Order Confirmation Designer persistence contract', () {
    final requested = <String, dynamic>{
      'schema_version': 3,
      'pages': <String, dynamic>{},
      'order_confirmation': <String, dynamic>{
        'enabled': false,
        'design': 'custom',
        'animation_type': 'lottie',
        'animation_url': 'https://store.example/uploads/ark-order-animations/tenant/order.json',
        'animation_tenant_id': 'tenant-uuid',
        'animation_repeat': false,
        'animation_height': 220,
        'title': 'Order received',
        'description': 'We have received your order.',
        'show_title': false,
        'show_description': true,
        'show_order_id': true,
        'show_amount': false,
        'show_payment_status': true,
        'show_order_status': true,
        'show_payment_method': true,
        'show_customer_name': true,
        'show_order_date': true,
        'show_items': true,
        'show_shipping_address': false,
        'show_recommended_products': false,
        'background_color': '#F5F7FB',
        'surface_color': '#FFFFFF',
        'primary_color': '#51408F',
        'accent_color': '#16A05A',
        'text_color': '#202733',
        'muted_color': '#727985',
      },
    };

    test('accepts exact WordPress Order Confirmation read-back', () {
      expect(validateDesignerDraftReadback(requested, requested), isNull);
    });

    test('rejects a missing Order Confirmation object from WordPress', () {
      final saved = Map<String, dynamic>.from(requested)..remove('order_confirmation');
      expect(validateDesignerDraftReadback(requested, saved), isNotNull);
    });

    test('rejects server changes to explicit OFF values and animation URL', () {
      final saved = Map<String, dynamic>.from(requested);
      saved['order_confirmation'] = <String, dynamic>{
        ...(requested['order_confirmation'] as Map<String, dynamic>),
        'show_title': true,
        'animation_url': '',
      };
      expect(validateDesignerDraftReadback(requested, saved), isNotNull);
    });
  });
}
