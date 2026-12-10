import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/product_details_page.dart';

void main() {
  testWidgets('Product page keeps native cards visible with a partial legacy Designer document',
      (tester) async {
    tester.view.physicalSize = const Size(430, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: ProductDetailsPage(
        product: {
          'id': 501,
          'name': 'ARK Test Product',
          'sku': 'ARK-501',
          'weight': '0.45',
          'weight_unit': 'kg',
          'vendor_name': 'ARK Store',
          'stock_status': 'instock',
          'categories': [{'id': 7, 'name': 'Accessories'}],
          'description': '<p>Full product description.</p><img src="https://example.com/detail.jpg" />',
          'short_description': 'Short product summary.',
          'gst_rate': 18.0,
          'tax_rates': [
            {'label': 'CGST', 'rate': 9.0},
            {'label': 'SGST', 'rate': 9.0},
          ],
          'prices_include_tax': true,
          'prices': {
            'price': '149900',
            'regular_price': '199900',
            'sale_price': '149900',
            'currency_symbol': '₹',
            'currency_minor_unit': 2,
          },
        },
        // A partial/legacy Product config must not make the native page blank.
        designerSections: const [
          {'type': 'legacy_product_component', 'visible': true},
        ],
        onAddToCart: () {},
        onBuyNow: () {},
        isWishlisted: false,
        onWishlist: () {},
      ),
    ));

    await tester.pumpAndSettle();

    expect(find.text('Product image unavailable'), findsOneWidget);
    expect(find.text('ARK Test Product'), findsOneWidget);
    expect(find.text('₹1499.00'), findsOneWidget);
    expect(find.text('Short product summary.'), findsOneWidget);
    expect(find.text('Description'), findsOneWidget);
    expect(find.text('Full product description.'), findsOneWidget);
    expect(find.text('Product information'), findsOneWidget);
    expect(find.text('ARK-501'), findsOneWidget);
    expect(find.text('Accessories'), findsOneWidget);
    expect(find.text('ARK Store'), findsOneWidget);
    expect(find.text('0.45 kg'), findsOneWidget);
    expect(find.textContaining('18%'), findsOneWidget);
    expect(find.text('In stock'), findsWidgets);
    expect(find.text('ADD TO CART'), findsOneWidget);
    expect(find.text('BUY NOW'), findsOneWidget);
  });
}
