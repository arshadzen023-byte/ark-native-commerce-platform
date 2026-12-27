import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glowhit_shopping/ads_slider_component.dart';

void main() {
  const campaignProduct = <String, dynamic>{
    'id': 421,
    'name': 'Men Comfort Dual Strap Footwear',
    'image': '',
    'price': '149.00',
    'sale_price': '149.00',
    'regular_price': '199.00',
    'currency_symbol': '₹',
    'discount_percent': 25,
  };

  testWidgets('Ads Slider renders medium horizontal campaign card and prices', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdsSliderComponent(
          config: const <String, dynamic>{
            'ads_enabled': true,
            'promo_autoplay': false,
            'promo_card_width': 320,
            'promo_card_height': 132,
            'show_title': true,
            'title': 'Ads Sliders',
            'show_campaign_heading': true,
            'show_ad_badge': true,
            'show_product_image': true,
            'show_product_title': true,
            'show_product_price': true,
            'show_discount': true,
            'show_original_price': true,
          },
          campaigns: const <Map<String, dynamic>>[
            <String, dynamic>{
              'campaign_id': 55,
              'heading': 'Recommended offers',
              'products': <Map<String, dynamic>>[campaignProduct],
            },
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('Ads Sliders'), findsOneWidget);
    expect(find.text('Recommended offers'), findsOneWidget);
    expect(find.text('Men Comfort Dual Strap Footwear'), findsOneWidget);
    expect(find.text('₹149.00'), findsOneWidget);
    expect(find.text('₹199.00'), findsOneWidget);
    expect(find.text('25% OFF'), findsOneWidget);
    expect(find.text('AD'), findsOneWidget);
    expect(find.byType(Row), findsWidgets);
    final card = find.byKey(const ValueKey('ads-slider-product-card-421-sponsored'));
    expect(card, findsOneWidget);
    expect(tester.getSize(card).height, 132);
    expect(tester.getSize(card).width, greaterThan(240));
  });

  testWidgets('Ads visibility toggles hide image title price discount and badge', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdsSliderComponent(
          config: const <String, dynamic>{
            'ads_enabled': true,
            'promo_autoplay': false,
            'show_title': false,
            'show_campaign_heading': false,
            'show_ad_badge': false,
            'show_product_image': false,
            'show_product_title': false,
            'show_product_price': false,
            'show_discount': false,
            'show_original_price': false,
          },
          campaigns: const <Map<String, dynamic>>[
            <String, dynamic>{
              'campaign_id': 55,
              'heading': 'Hidden campaign heading',
              'products': <Map<String, dynamic>>[campaignProduct],
            },
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('Hidden campaign heading'), findsNothing);
    expect(find.text('Men Comfort Dual Strap Footwear'), findsNothing);
    expect(find.text('₹149.00'), findsNothing);
    expect(find.text('₹199.00'), findsNothing);
    expect(find.text('25% OFF'), findsNothing);
    expect(find.text('AD'), findsNothing);
    expect(find.byIcon(Icons.shopping_bag_outlined), findsNothing);
    expect(find.byType(PageView), findsOneWidget);
  });

  testWidgets('manual, trending and random products get distinct badges', (tester) async {
    Map<String, dynamic> item(int id, String name) => <String, dynamic>{
      'id': id, 'name': name, 'price': '99.00', 'regular_price': '99.00',
      'sale_price': '99.00', 'image': '',
    };

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdsSliderComponent(
          config: const <String, dynamic>{
            'ads_enabled': true,
            'promo_autoplay': false,
            'show_title': false,
            'show_custom_products': true,
            'show_trending_items': true,
            'include_random_products': true,
          },
          customProducts: [item(1, 'Admin Pick')],
          trendingProducts: [item(2, 'Trending Pick')],
          randomProducts: [item(3, 'Random Pick')],
        ),
      ),
    ));
    await tester.pump();

    // Only the active PageView item is visible at once. Swipe through the
    // carousel and verify each source's own badge and product title.
    expect(find.text('PICKED'), findsOneWidget);
    expect(find.text('Admin Pick'), findsOneWidget);
    // The horizontal viewport intentionally peeks the next card, so its badge
    // may already be visible before the first swipe.

    await tester.drag(find.byType(PageView), const Offset(-640, 0));
    await tester.pumpAndSettle();
    expect(find.text('TRENDING'), findsOneWidget);
    expect(find.text('Trending Pick'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-640, 0));
    await tester.pumpAndSettle();
    expect(find.text('MORE'), findsOneWidget);
    expect(find.text('Random Pick'), findsOneWidget);
  });
}
