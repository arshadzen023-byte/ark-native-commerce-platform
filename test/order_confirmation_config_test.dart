import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';
import 'package:glowhit_shopping/order_confirmation_page.dart';

void main() {
  group('Order Confirmation animation visibility', () {
    test('does not render the legacy animation when published URL is empty', () {
      expect(shouldRenderOrderConfirmationAnimation({
        'enabled': true,
        'animation_url': '',
      }), isFalse);
    });

    test('does not render any animation when the animation setting is OFF', () {
      expect(shouldRenderOrderConfirmationAnimation({
        'enabled': false,
        'animation_url': 'https://store.example/order.json',
      }), isFalse);
    });

    test('renders only the published tenant animation URL', () {
      expect(shouldRenderOrderConfirmationAnimation({
        'enabled': true,
        'animation_url': 'https://store.example/custom-order.gif',
      }), isTrue);
    });
  });


  group('Order Confirmation Designer persistence contract', () {
    final requested = <String, dynamic>{
      'schema_version': 3,
      'pages': <String, dynamic>{},
      'order_confirmation': <String, dynamic>{
        'enabled': false,
        'design': 'custom',
        'animation_type': 'lottie',
        'animation_url': 'https://store.example/uploads/ark-order-animations/tenant/order.json',
        'animation_mime_type': 'application/json',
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

    test('accepts WordPress-generated timestamp and tenant binding', () {
      final requestedOrder = <String, dynamic>{
        ...(requested['order_confirmation'] as Map<String, dynamic>),
        'animation_tenant_id': '',
        'updated_at': 'old-client-value',
      };
      final savedOrder = <String, dynamic>{
        ...requestedOrder,
        'animation_tenant_id': '550e8400-e29b-41d4-a716-446655440000',
        'updated_at': '2026-12-23T10:00:00Z',
      };
      final request = <String, dynamic>{...requested, 'order_confirmation': requestedOrder};
      final saved = <String, dynamic>{...requested, 'order_confirmation': savedOrder};
      expect(validateDesignerDraftReadback(request, saved), isNull);
    });

    test('accepts WordPress canonical Media Library URL for a selected attachment', () {
      final requestedOrder = <String, dynamic>{
        ...(requested['order_confirmation'] as Map<String, dynamic>),
        'animation_type': 'image',
        'animation_attachment_id': 321,
        'animation_url': 'https://store.example/wp-content/uploads/photo-original.gif',
      };
      final savedOrder = <String, dynamic>{
        ...requestedOrder,
        'animation_url': 'https://store.example/wp-content/uploads/photo-large.gif',
        'updated_at': '2026-12-23T10:00:00Z',
      };
      final request = <String, dynamic>{...requested, 'order_confirmation': requestedOrder};
      final saved = <String, dynamic>{...requested, 'order_confirmation': savedOrder};
      expect(validateDesignerDraftReadback(request, saved), isNull);
    });

    test('allows clearing a previously uploaded animation and attachment reference', () {
      final requestedOrder = <String, dynamic>{
        ...(requested['order_confirmation'] as Map<String, dynamic>),
        'animation_url': '',
        'animation_attachment_id': 0,
        'animation_mime_type': '',
        'animation_type': 'lottie',
        'animation_repeat': false,
      };
      requestedOrder['animation_tenant_id'] = '';
      final savedOrder = <String, dynamic>{
        ...requestedOrder,
        'animation_tenant_id': '550e8400-e29b-41d4-a716-446655440000',
        'updated_at': '2026-12-23T10:30:00Z',
      };
      final request = <String, dynamic>{...requested, 'order_confirmation': requestedOrder};
      final saved = <String, dynamic>{...requested, 'order_confirmation': savedOrder};
      expect(validateDesignerDraftReadback(request, saved), isNull);
    });

    test('still rejects a server changing a visibility OFF toggle', () {
      final requestedOrder = <String, dynamic>{
        ...(requested['order_confirmation'] as Map<String, dynamic>),
        'show_shipping_address': false,
      };
      final savedOrder = <String, dynamic>{
        ...requestedOrder,
        'show_shipping_address': true,
      };
      final request = <String, dynamic>{...requested, 'order_confirmation': requestedOrder};
      final saved = <String, dynamic>{...requested, 'order_confirmation': savedOrder};
      expect(validateDesignerDraftReadback(request, saved), contains('show_shipping_address'));
    });
  });
}
