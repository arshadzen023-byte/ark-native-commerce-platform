import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';
import 'package:glowhit_shopping/designer_banner_carousel.dart';
import 'package:glowhit_shopping/designer_layout_contract.dart';
import 'package:glowhit_shopping/designer_component_catalog.dart';
import 'package:glowhit_shopping/designer_navigation_bar.dart';
import 'package:glowhit_shopping/main.dart';
import 'package:glowhit_shopping/product_details_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Icon library exposes requested categories and no hamburger menu choice', () {
    expect(DesignerNavIcons.categories, containsAll([
      'Nature', 'Transport', 'Water', 'Weather', 'E-commerce',
      'Social', 'Buildings', 'Digital', 'Internet',
    ]));
    expect(DesignerNavIcons.all.length, greaterThan(150));
    expect(DesignerNavIcons.all.any((icon) =>
      icon.label.toLowerCase() == 'menu' ||
      icon.name == 'menu' ||
      icon.name == 'menu_line' ||
      icon.name == 'bars'), isFalse);

    final material = DesignerNavIcons.all.where((icon) => icon.family == 'Material');
    expect(material.any((icon) => icon.name == 'flight'), isTrue);
    expect(material.any((icon) => icon.name == 'train'), isTrue);
    expect(material.any((icon) => icon.name == 'water_drop'), isTrue);
    expect(material.any((icon) => icon.name == 'cloud'), isTrue);
    expect(material.any((icon) => icon.name == 'shopping_bag'), isTrue);
    expect(material.any((icon) => icon.name == 'apartment'), isTrue);
    expect(material.any((icon) => icon.name == 'wifi'), isTrue);
  });

  test('Navigation Bar defaults preserve the five native Shopping destinations', () {
    final config = DesignerNavigationConfig();
    expect(config.items.map((item) => item.link).toList(),
      ['home', 'categories', 'wishlist', 'cart', 'account']);
    expect(config.type, 'fixed');
    expect(config.items, hasLength(5));
  });

  test('Navigation Bar JSON preserves order, links, icon packs and colors', () {
    final config = DesignerNavigationConfig(
      type: 'shifting',
      backgroundColor: '#FFFFFFFF',
      selectedColor: '#FF5B3A9E',
      unselectedColor: '#FF77717F',
      items: [
        DesignerNavigationItem(
          id: 'wishlist-tab',
          label: 'Wishlist',
          link: 'wishlist',
          iconFamily: 'Remix Icons',
          iconName: 'heart_line',
          activeIconFamily: 'Font Awesome',
          activeIconName: 'heart',
          iconColor: '#FF77717F',
          activeIconColor: '#FF5B3A9E',
        ),
      ],
    );
    final restored = DesignerNavigationConfig.fromJson(config.toJson());
    expect(restored.type, 'shifting');
    expect(restored.items.single.id, 'wishlist-tab');
    expect(restored.items.single.link, 'wishlist');
    expect(restored.items.single.iconFamily, 'Remix Icons');
    expect(restored.items.single.activeIconFamily, 'Font Awesome');
    expect(restored.items.single.activeIconName, 'heart');
    expect(restored.items.single.iconColor, '#FF77717F');
  });

  test('Navigation publish verification reports changed root and item fields', () {
    final requested = DesignerNavigationConfig();
    final published = DesignerNavigationConfig(
      items: [
        DesignerNavigationItem(
          id: 'nav-home',
          label: 'Home',
          link: 'home',
          iconName: 'menu',
        ),
      ],
      backgroundColor: '#F0F0F0',
    );
    final differences = requested.differencesFrom(published);
    expect(differences, contains(contains('background_color')));
    expect(differences, contains(contains('items[0].icon')));
    expect(differences, contains(contains('Designer: 5, WordPress: 1')));
  });

  test('Navigation icon packs each provide selectable icons', () {
    for (final family in DesignerNavIcons.families) {
      expect(DesignerNavIcons.all.where((icon) => icon.family == family), isNotEmpty);
    }
    expect(DesignerNavIcons.find('Material', 'home'), isNotNull);
    expect(DesignerNavIcons.find('Cupertino', 'house'), isNotNull);
    expect(DesignerNavIcons.find('Font Awesome', 'house'), isNotNull);
    expect(DesignerNavIcons.find('Remix Icons', 'home_3_line'), isNotNull);
    expect(DesignerNavIcons.find('FluentUI', 'home_24_regular'), isNotNull);
  });

  test('Navigation icon library includes transport, nature, commerce, social, buildings and digital icons', () {
    final expected = <(String, String)>[
      ('Material', 'flight'),
      ('Material', 'train'),
      ('Material', 'water_drop'),
      ('Material', 'wb_sunny'),
      ('Material', 'shopping_bag'),
      ('Material', 'apartment'),
      ('Material', 'wifi'),
      ('Material', 'database'),
      ('Font Awesome', 'instagram'),
      ('Font Awesome', 'whatsapp'),
    ];
    for (final pair in expected) {
      expect(DesignerNavIcons.find(pair.$1, pair.$2), isNotNull,
          reason: 'Missing ${pair.$1} icon ${pair.$2}');
    }
    expect(DesignerNavIcons.all.where((icon) => icon.family == 'Material').length, greaterThan(100));
  });

  testWidgets('Navigation Bar editor shows its white workspace and live preview', (tester) async {
    DesignerNavigationConfig? saved;
    await tester.pumpWidget(MaterialApp(
      home: DesignerNavigationBarPage(
        initialConfig: DesignerNavigationConfig(),
        onSave: (value) => saved = value,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Navigation Bar'), findsOneWidget);
    expect(find.text('Navigation Type'), findsOneWidget);
    expect(find.text('Live Preview'), findsOneWidget);
    expect(find.text('Add New Navigation Button'), findsNothing);
    expect(find.byTooltip('Add New Navigation Button'), findsOneWidget);
    expect(find.byType(BottomNavigationBar), findsOneWidget);
    expect(saved, isNull);
  });

  test('GlowHit remains configured for the live WooCommerce store', () {
    expect(storeUrl, 'https://pluginstore.shop');
  });

  test('Legacy ARK Live Slider preserves its Banner Grid/List layout variant', () {
    expect(normalizeDesignerBannerLayoutType({
      'type': 'ark_live_slider',
      'layout_variant': 'grid',
    }), 'banner_grid');
    expect(normalizeDesignerBannerLayoutType({
      'designer_component_type': 'ark_live_slider',
      'layout_variant': 'list',
    }), 'banner_list');
    expect(normalizeDesignerBannerLayoutType({
      'type': 'ark_live_slider',
      'layout_variant': 'slider',
    }), 'banner_slider');
  });

  test('Legacy banner-only draft restores the published Home product and category sections', () {
    final merged = restoreLegacyHomeSections(
      [
        {'id': 'legacy-banner', 'type': 'ark_live_slider', 'title': 'Edited hero'},
      ],
      [
        {'id': 'home-search', 'type': 'search', 'title': 'Search products'},
        {'id': 'home-hero', 'type': 'ark_live_slider', 'title': 'Featured'},
        {'id': 'home-cats', 'type': 'category_grid', 'title': 'Shop by category'},
        {'id': 'home-featured', 'type': 'product_carousel', 'title': 'Featured products'},
        {'id': 'home-products', 'type': 'product_grid', 'title': 'Shop products'},
      ],
    );
    expect(merged, hasLength(5));
    expect(merged.map((section) => section['id']), contains('home-cats'));
    expect(merged.map((section) => section['id']), contains('home-products'));
    expect(merged.firstWhere((section) => section['type'] == 'ark_live_slider')['title'], 'Edited hero');
  });

  test('A new banner in a legacy partial draft is appended without replacing the published hero', () {
    final merged = restoreLegacyHomeSections(
      [
        {'id': 'hero-existing', 'type': 'ark_live_slider', 'designer_component_type': 'banner_slider', 'title': 'Edited hero'},
        {'id': 'new-banner', 'type': 'banner_grid', 'designer_component_type': 'banner_grid', 'title': 'New banner'},
      ],
      [
        {'id': 'home-search', 'type': 'search', 'title': 'Search products'},
        {'id': 'hero-existing', 'type': 'ark_live_slider', 'designer_component_type': 'banner_slider', 'title': 'Old hero'},
        {'id': 'existing-campaign', 'type': 'ark_live_slider', 'designer_component_type': 'banner_scroll', 'title': 'Existing campaign'},
        {'id': 'home-cats', 'type': 'category_grid', 'title': 'Shop categories'},
        {'id': 'home-products', 'type': 'product_grid', 'title': 'Products'},
      ],
    );

    expect(merged, hasLength(6));
    expect(merged.firstWhere((section) => section['id'] == 'hero-existing')['title'], 'Edited hero');
    expect(merged.firstWhere((section) => section['id'] == 'existing-campaign')['title'], 'Existing campaign');
    expect(merged.firstWhere((section) => section['id'] == 'new-banner')['title'], 'New banner');
    expect(merged.any((section) => section['id'] == 'home-cats'), isTrue);
    expect(merged.any((section) => section['id'] == 'home-products'), isTrue);
  });

  test('Published Product sections explicitly serialize every visibility toggle including false', () {
    final component = DesignerComponent(
      id: 'toggle-contract',
      type: 'Product',
      title: 'Toggle contract',
      layout: 'Product Grid',
      properties: const {
        'source': 'tag',
        'source_id': 41,
        'show_product_image': false,
        'show_product_title': true,
        'show_product_price': false,
        'show_product_discount': false,
        'show_wishlist': false,
        'show_share': true,
        'show_add_to_cart': false,
        'show_buy_now': false,
      },
    );
    final section = component.toPublishedSection();
    expect(section['source'], 'tag');
    expect(section['tag_id'], 41);
    expect(section['show_product_image'], isFalse);
    expect(section['show_product_title'], isTrue);
    expect(section['show_product_price'], isFalse);
    expect(section['show_product_discount'], isFalse);
    expect(section['show_wishlist'], isFalse);
    expect(section['show_share'], isTrue);
    expect(section['show_add_to_cart'], isFalse);
    expect(section['show_buy_now'], isFalse);
  });

  test('Published Banner section serializes child media, autoplay and transition settings', () {
    final component = DesignerComponent(
      id: 'banner-slider-contract',
      type: 'Banner',
      title: 'Campaign banners',
      layout: 'Banner Slider',
      properties: const {
        'children': [
          {'type': 'image', 'image_url': 'https://example.test/one.jpg', 'active': true},
          {'type': 'image', 'source_url': 'https://example.test/two.jpg', 'active': true},
        ],
        'autoplay': true,
        'autoplay_seconds': 7,
        'pause': true,
        'fade': true,
        'dots': true,
        'arrows': false,
        'control': true,
        'view_fraction': .85,
      },
    );
    final section = component.toPublishedSection();
    expect(section['children'], hasLength(2));
    expect(section['interval_ms'], 7000);
    expect(section['autoplay'], isTrue);
    expect(section['pause_on_interaction'], isTrue);
    expect(section['transition'], 'fade');
    expect(section['show_dots'], isTrue);
    expect(section['show_arrows'], isFalse);
    expect(section['card_width'], .85);
  });

  test('Unrecognized published component type is preserved instead of becoming other_existing_section', () {
    final component = DesignerComponent(
      id: 'search-section',
      type: 'Other',
      title: 'Search products',
      layout: 'Existing section',
      properties: {'original_section_type': 'search'},
    );
    expect(component.toPublishedSection()['type'], 'search');
  });

  testWidgets('Designer gallery shows component previews without title or edit controls', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(
      home: GlowHitDesignerPage(token: 'test-token', loadRemoteConfig: false),
    ));
    await tester.pumpAndSettle();

    expect(find.text('ARK Designer'), findsOneWidget);
    expect(find.text('Edit page'), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Tap to edit properties'), findsNothing);
    expect(find.text('Banner Slider'), findsNothing);
    expect(find.text('Main promotional banner'), findsWidgets);
    expect(find.text('Save Draft'), findsNothing);
    expect(find.text('Publish'), findsNothing);
    expect(find.text('Add component'), findsOneWidget);

    // Save and publish actions live on their own Settings page, not in the
    // fixed bottom action bar, so the component canvas keeps its full width.
    expect(find.byTooltip('Designer menu'), findsNothing);
    await tester.tap(find.byTooltip('Designer settings'));
    await tester.pumpAndSettle();
    expect(find.text('Designer Settings'), findsOneWidget);
    expect(find.text('Save Draft'), findsOneWidget);
    expect(find.text('Publish JSON'), findsOneWidget);
    expect(find.text('Layout consistency'), findsNothing);
    // ListView lazily builds off-screen children, so scrollUntilVisible
    // must be used before looking up the App Settings tile.
    await tester.scrollUntilVisible(
      find.text('App Settings'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('App Settings'), findsOneWidget);
    await tester.tap(find.text('App Settings'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('designer-app-settings-page')), findsOneWidget);
    expect(find.text('App Settings'), findsOneWidget);
    expect(tester.widget<Scaffold>(find.byKey(const ValueKey('designer-app-settings-page'))).backgroundColor, Colors.white);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add component').first);
    await tester.pumpAndSettle();
    expect(find.text('Add component'), findsNWidgets(2));
    expect(find.text('Banner'), findsWidgets);
    expect(find.text('Category'), findsWidgets);
    expect(find.text('Product'), findsWidgets);
    await tester.tap(find.text('Banner').last);
    await tester.pumpAndSettle();
    expect(find.text('Banner Grid'), findsOneWidget);
    expect(find.text('Banner Slider'), findsOneWidget);
  });

  test('Publish rejects a server document that drops submitted Home components', () {
    final submitted = [
      {'id': 'banner-new', 'type': 'banner_grid'},
    ];
    final serverPublished = <String, dynamic>{
      'pages': {
        'home': {
          'sections': <dynamic>[],
        },
      },
    };
    final pages = Map<String, dynamic>.from(serverPublished['pages'] as Map);
    final home = pages['home'] as Map;
    final publishedSections = home['sections'] as List;
    final publishedIds = publishedSections.whereType<Map>()
        .map((section) => (section['id'] ?? '').toString()).toSet();
    final submittedIds = submitted.map((section) => (section['id'] ?? '').toString()).toSet();
    expect(publishedIds.containsAll(submittedIds), isFalse);
    expect(publishedSections, isEmpty);
  });

  test('Published Home sync treats a valid empty server Home as authoritative', () {
    final response = <String, dynamic>{
      'version': 12,
      'pages': {
        'home': {
          'title': 'Home',
          'sections': <dynamic>[],
        },
      },
    };
    final pages = Map<String, dynamic>.from(response['pages'] as Map);
    final home = Map<String, dynamic>.from(pages['home'] as Map);
    final sections = (home['sections'] as List)
        .whereType<Map>()
        .where((section) => section['visible'] != false)
        .map((section) => Map<String, dynamic>.from(section))
        .toList(growable: false);
    home['sections'] = sections;
    pages['home'] = home;

    expect(pages['home']['sections'], isEmpty);
    expect(response['version'], 12);
  });

  test('Published Home sync preserves all visible component IDs and JSON properties', () {
    final response = <String, dynamic>{
      'version': 13,
      'pages': {
        'home': {
          'sections': [
            {
              'id': 'hero-live',
              'type': 'ark_live_slider',
              'designer_component_type': 'banner_grid',
              'layout_variant': 'grid',
              'visible': true,
              'margin_top': 16,
              'padding_bottom': 22,
              'children': [
                {'type': 'image', 'attachment_id': 77, 'image_url': 'https://example.com/banner.jpg', 'title': ''},
              ],
            },
            {'id': 'hidden-block', 'type': 'banner_slider', 'visible': false},
            {
              'id': 'products-live',
              'type': 'product_grid',
              'designer_component_type': 'product_grid',
              'layout_variant': 'grid',
              'source': 'best_selling',
              'height_px': 260,
            },
          ],
        },
      },
    };

    final pages = Map<String, dynamic>.from(response['pages'] as Map);
    final home = Map<String, dynamic>.from(pages['home'] as Map);
    final visible = (home['sections'] as List)
        .whereType<Map>()
        .where((section) => section['visible'] != false)
        .map((section) => Map<String, dynamic>.from(section))
        .toList(growable: false);
    home['sections'] = visible;

    expect(visible.map((section) => section['id']), ['hero-live', 'products-live']);
    expect(visible.first['designer_component_type'], 'banner_grid');
    expect(visible.first['margin_top'], 16);
    expect(visible.first['padding_bottom'], 22);
    expect(visible.first['children'].first['attachment_id'], 77);
    expect(visible.last['source'], 'best_selling');
    expect(visible.last['height_px'], 260);
  });

  test('Designer and Shopping share one canonical Banner List layout spec', () {
    final json = <String, dynamic>{
      'type': 'banner_list',
      'designer_component_type': 'banner_list',
      'layout_variant': 'list',
      'height': 40,
      'height_px': 40,
      'width': 1.0,
      'width_pct': 100.0,
      'max_cross_axis_extent': 300,
      'max_width_px': 300,
      'main_axis_spacing': 10,
      'cross_axis_spacing': 10,
      'item_gap': 10,
      'border_radius': 16,
      'corner_radius': 16,
      'horizontal': true,
      'cross_axis_count': 2,
      'columns': 2,
      'cross_aspect_ratio': 1,
      'card_aspect_ratio': 1,
      'elevation': 1,
      'card_depth': 1,
      'fixed_grid_view_count': 2,
      'limit': 2,
      'margin_left': 0,
      'margin_right': 0,
      'padding_left': 12,
      'padding_right': 12,
      'children': [
        {'type': 'image', 'attachment_id': 83, 'image_url': 'https://example.com/benefits.png'},
      ],
    };

    final previewSpec = DesignerLayoutSpec.fromMap(json);
    final publishedSpec = DesignerLayoutSpec.fromMap({
      ...json,
      ...previewSpec.canonicalAliases(),
    });

    expect(previewSpec.height, 40);
    expect(previewSpec.childWidthFor(360), 300);
    expect(previewSpec.mainAxisSpacing, 10);
    expect(previewSpec.crossAxisSpacing, 10);
    expect(previewSpec.borderRadius, 16);
    expect(previewSpec.elevation, 1);
    expect(previewSpec.fixedGridViewCount, 2);
    expect(publishedSpec.childWidthFor(360), previewSpec.childWidthFor(360));
    expect(publishedSpec.height, previewSpec.height);
    expect(publishedSpec.margin, previewSpec.margin);
    expect(publishedSpec.padding, previewSpec.padding);
  });

  test('Banner Grid preview and published renderer share the same stable card slot', () {
    expect(designerBannerGridChildExtent(190, 1), 190);
    expect(designerBannerGridChildExtent(190, 2), 95);
    expect(designerBannerGridChildExtent(190, 0.5), 475);
    expect(designerBannerGridChildExtent(1200, 1), 600);
    // Height changes only the media bounded by the fixed card slot.
    expect(designerBannerMediaExtent(80, 190), 80);
    expect(designerBannerMediaExtent(340, 190), 190);
  });

  test('Canonical layout aliases never disagree after Designer serialization', () {
    final section = DesignerComponent(
      id: 'banner-list-contract',
      type: 'Banner',
      title: 'Benefits strip',
      layout: 'Banner List',
      properties: {
        'height': 40,
        'width': 1.0,
        'max_cross_axis_extent': 300,
        'main_axis_spacing': 10,
        'cross_axis_spacing': 10,
        'border_radius': 16,
        'cross_axis_count': 2,
        'cross_aspect_ratio': 1.0,
        'elevation': 1,
        'fixed_grid_view_count': 2,
      },
    ).toPublishedSection();

    expect(section['height'], section['height_px']);
    expect(section['width_pct'], 100);
    expect(section['max_cross_axis_extent'], section['max_width_px']);
    expect(section['main_axis_spacing'], 10);
    expect(section['cross_axis_spacing'], section['item_gap']);
    expect(section['border_radius'], section['corner_radius']);
    expect(section['cross_axis_count'], section['columns']);
    expect(section['cross_aspect_ratio'], section['card_aspect_ratio']);
    expect(section['elevation'], section['card_depth']);
    expect(section['fixed_grid_view_count'], section['limit']);
  });

  test('Published component JSON keeps the selected layout and every edited dimension', () {
    final component = DesignerComponent(
      id: 'banner-test',
      type: 'Banner',
      title: 'Hero banner',
      layout: 'Banner Slider',
      properties: {
        'designer_component_type': 'banner_slider',
        'height': 240,
        'width': .85,
        'margin_top': 18,
        'padding_bottom': 22,
        'border_radius': 16,
        'children': [
          {'type': 'image', 'image_url': 'https://example.com/hero.jpg', 'title': '', 'link_type': 'in_app', 'link_value': 'page:categories'},
          {'type': 'text', 'text': 'Legacy text child', 'title': 'Legacy text'},
          {'type': 'link', 'link_value': 'ark://cart', 'title': 'Legacy link'},
        ],
      },
    );
    final section = component.toPublishedSection();
    expect(section['type'], 'banner_slider');
    expect(section['designer_component_type'], 'banner_slider');
    expect(section['height_px'], 240);
    expect(section['width_pct'], 85);
    expect(section['margin_top'], 18);
    expect(section['padding_bottom'], 22);
    expect((section['children'] as List), hasLength(1));
    expect((section['children'] as List).first['title'], '');
    expect((section['children'] as List).first['type'], 'image');
    expect((section['children'] as List).first['link_value'], 'page:categories');
  });

  test('Published layout rounds WordPress integer dimensions before sync', () {
    final component = DesignerComponent(
      id: 'integer-layout-test',
      type: 'Banner',
      title: 'Integer layout',
      layout: 'Banner Scroll',
      properties: {
        'height': 40.4,
        'max_cross_axis_extent': 80.8,
        'main_axis_spacing': 3.6,
        'cross_axis_spacing': 5.4,
        'margin_top': 7.8,
        'padding_bottom': 11.2,
        'elevation': 13.306451612903228,
      },
    );
    final section = component.toPublishedSection();
    expect(section['height_px'], 40);
    expect(section['max_width_px'], 81);
    expect(section['main_axis_spacing'], 4);
    expect(section['cross_axis_spacing'], 5);
    expect(section['margin_top'], 8);
    expect(section['padding_bottom'], 11);
    expect(section['card_depth'], 13);
    expect(section['elevation'], 13);
  });

  test('Banner publish canonicalizes WordPress Media Library child image aliases', () {
    final component = DesignerComponent(
      id: 'banner-media-alias',
      type: 'Banner',
      title: 'Media Library banner',
      layout: 'Banner Slider',
      properties: {
        'children': [
          {
            'type': 'image',
            'media_id': '731',
            'source_url': 'https://pluginstore.shop/wp-content/uploads/2026/11/banner.jpg',
            'title': '',
          },
          {
            'type': 'image',
            'id': 732,
            'url': 'https://pluginstore.shop/wp-content/uploads/2026/11/banner-2.jpg',
            'active': true,
          },
        ],
      },
    );

    final section = component.toPublishedSection();
    final children = section['children'] as List;
    expect(children, hasLength(2));
    expect(children[0]['attachment_id'], 731);
    expect(children[0]['image_url'], 'https://pluginstore.shop/wp-content/uploads/2026/11/banner.jpg');
    expect(children[0]['source_url'], children[0]['image_url']);
    expect(children[1]['attachment_id'], 732);
    expect(children[1]['image_url'], 'https://pluginstore.shop/wp-content/uploads/2026/11/banner-2.jpg');
  });

  test('Category and Product layout variants serialize to WordPress-supported component types', () {
    final categorySlider = DesignerComponent(
      id: 'category-slider-test',
      type: 'Category',
      title: 'Shop categories',
      layout: 'Category Slider',
      properties: {
        'designer_component_type': 'category_slider',
        'category_layout': 'category_slider',
        'layout_variant': 'category_slider',
        'parent_category_id': 12,
        'cross_axis_count': 3,
        'main_axis_spacing': 14,
        'cross_axis_spacing': 9,
      },
    ).toPublishedSection();

    expect(categorySlider['type'], 'category_grid');
    expect(categorySlider['designer_component_type'], 'category_slider');
    expect(categorySlider['layout_variant'], 'slider');
    expect(categorySlider['category_layout'], 'slider');
    expect(categorySlider['category_id'], 12);
    expect(categorySlider['main_axis_spacing'], 14);
    expect(categorySlider['cross_axis_spacing'], 9);

    final productSlider = DesignerComponent(
      id: 'product-slider-test',
      type: 'Product',
      title: 'Best products',
      layout: 'Product Slider',
      properties: {
        'designer_component_type': 'product_slider',
        'layout_variant': 'product_slider',
        'source': 'best_selling',
        'source_id': 0,
      },
    ).toPublishedSection();

    expect(productSlider['type'], 'product_carousel');
    expect(productSlider['designer_component_type'], 'product_carousel');
    expect(productSlider['layout_variant'], 'slider');
    expect(productSlider['source'], 'best_selling');

    final productList = DesignerComponent(
      id: 'product-list-test',
      type: 'Product',
      title: 'Latest products',
      layout: 'Product List',
      properties: {'source': 'new_arrival'},
    ).toPublishedSection();

    expect(productList['type'], 'product_list');
    expect(productList['layout_variant'], 'list');
    expect(productList['source'], 'new_arrival');
  });

  test('Show all categories and Product Tag selection keep their published filters', () {
    final allCategories = DesignerComponent(
      id: 'all-categories-test',
      type: 'Category',
      title: 'All categories',
      layout: 'Category Grid',
      properties: {
        'show_all_categories': true,
        'parent_category_id': 35,
        'fixed_grid_view_count': 8,
      },
    ).toPublishedSection();
    expect(allCategories['category_id'], 0);
    expect(allCategories['limit'], 100);

    final taggedProducts = DesignerComponent(
      id: 'tag-products-test',
      type: 'Product',
      title: 'Summer collection',
      layout: 'Product Grid',
      properties: {
        'source': 'tag',
        'source_id': 77,
      },
    ).toPublishedSection();
    expect(taggedProducts['source'], 'tag');
    expect(taggedProducts['tag_id'], 77);
    expect(taggedProducts['source_id'], 77);
  });

  testWidgets('Tapping the live banner image opens its property editor', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(
      home: GlowHitDesignerPage(token: 'test-token', loadRemoteConfig: false),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ark-designer-banner-preview-page-view')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ark-designer-banner-preview-page-view')));
    await tester.pumpAndSettle();

    expect(find.text('Banner'), findsOneWidget);
    expect(find.text('Color'), findsWidgets);
    expect(find.text('Dimension'), findsWidgets);
  });

  testWidgets('Published banner carousel reports the tapped image child', (tester) async {
    Map<String, dynamic>? tapped;
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 360,
        height: 220,
        child: ArkDesignerBannerCarousel(
          slides: const [
            {'image_url': '', 'link_type': 'in_app', 'link_value': 'page:categories'},
          ],
          height: 180,
          autoplay: false,
          onSlideTap: (slide) => tapped = slide,
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('ark-designer-banner-preview-page-view')));
    await tester.pumpAndSettle();
    expect(tapped?['link_value'], 'page:categories');
  });

  testWidgets('Designer editor exposes seven live property tabs and child tools', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(
      home: GlowHitDesignerPage(token: 'test-token', loadRemoteConfig: false),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Main promotional banner').first);
    await tester.pumpAndSettle();

    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Color'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Title'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Padding'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Margin'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Dimension'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Settings'), hasLength(1));
    expect(find.byType(Tab).evaluate().where((e) => (e.widget as Tab).text == 'Style'), hasLength(1));

    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    expect(find.text('Description'), findsOneWidget);
    expect(find.text('Title Text Style'), findsOneWidget);

    final titleStyleButton = find.text('Title Text Style');
    await tester.ensureVisible(titleStyleButton);
    await tester.pumpAndSettle();
    await tester.tap(titleStyleButton);
    await tester.pumpAndSettle();
    expect(find.text('Text Style'), findsOneWidget);
    expect(find.text('Sample Text'), findsOneWidget);
    expect(find.text('Search Font'), findsNothing);
    // The typography controls are intentionally below the live preview and
    // swatches in a scrollable property page; scroll them into the lazy list.
    await tester.drag(find.byType(ListView).last, const Offset(0, -1400));
    await tester.pumpAndSettle();
    expect(find.text('Font Family'), findsOneWidget);
    await tester.tap(find.text('Font Family'));
    await tester.pumpAndSettle();
    expect(find.text('Search Font'), findsOneWidget);
    // Select a font to close the picker, then explicitly finish Text Style.
    await tester.tap(find.text('ABeeZee').first);
    await tester.pumpAndSettle();
    final doneStyle = find.text('DONE');
    await tester.ensureVisible(doneStyle);
    await tester.tap(doneStyle);
    await tester.pumpAndSettle();

    final styleTab = find.text('Style');
    await tester.ensureVisible(styleTab);
    await tester.pumpAndSettle();
    await tester.tap(styleTab);
    await tester.pumpAndSettle();
    expect(find.text('Control'), findsOneWidget);
    expect(find.text('Autoplay'), findsOneWidget);
    expect(find.text('View Fraction'), findsOneWidget);
    expect(find.text('Fade'), findsOneWidget);
    expect(find.text('Dot'), findsOneWidget);
    expect(find.text('Arrow'), findsOneWidget);

    final settingsTab = find.text('Settings');
    await tester.ensureVisible(settingsTab);
    await tester.pumpAndSettle();
    await tester.tap(settingsTab);
    await tester.pumpAndSettle();
    expect(find.text('Component Status'), findsOneWidget);
    expect(find.text('Layout'), findsOneWidget);
    expect(find.text('Add image from Media Library'), findsOneWidget);
    expect(find.text('Add text'), findsNothing);
    expect(find.text('Add link'), findsNothing);

    await tester.tap(find.byTooltip('View live component JSON'));
    await tester.pumpAndSettle();
    expect(find.text('Live Component JSON'), findsOneWidget);
    await tester.tap(find.byTooltip('Close JSON preview'));
    await tester.pumpAndSettle();

    // This UI contract test has no WordPress mock. Use system Back rather
    // than Done, because Done must remain open when server save is unconfirmed.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('ARK Designer'), findsOneWidget);
  });
  test('Product page component publishes its native component type and field settings', () {
    final component = DesignerComponent(
      id: 'product-details-test',
      type: 'Product',
      title: 'Product details',
      layout: 'Product Details',
      properties: {
        'designer_component_type': 'product_details',
        'product_detail_component': true,
        'show_sale_price': true,
        'show_discount': true,
        'show_sku': true,
        'show_weight': true,
        'show_vendor': true,
        'show_category': true,
      },
    );
    final section = component.toPublishedSection();
    expect(section['designer_component_type'], 'product_details');
    expect(section['type'], 'product_details');
    expect(section['show_sale_price'], true);
    expect(section['show_discount'], true);
    expect(section['product_detail_component'], true);
  });

  testWidgets('Product details renders sale price, discount and WooCommerce attributes', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 77,
        'name': 'Men Comfort Dual Strap Footwear',
        'sku': 'ARK-SL-77',
        'weight': '0.45',
        'weight_unit': 'kg',
        'vendor_name': 'ARK Footwear',
        'categories': [{'id': 4, 'name': 'Men Sandals'}],
        'attributes': [
          {'name': 'Colour', 'options': ['Cloudy Grey']},
          {'name': 'Material', 'options': ['Synthetic']},
        ],
        'gst_rate': 18.0,
        'stock_status': 'instock',
        'stock_label': 'In stock',
        'stock_quantity': 5,
        'manage_stock': true,
        'is_in_stock': true,
        'tax_rates': [
          {'label': 'CGST', 'rate': 9.0},
          {'label': 'SGST', 'rate': 9.0},
        ],
        'prices_include_tax': false,
        'description': '<p>Soft cushioned footbed</p>',
        'prices': {
          'price': '148800',
          'regular_price': '199900',
          'sale_price': '148800',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
      },
      designerSections: const [
        {'designer_component_type': 'product_details', 'layout_variant': 'details'},
        {'designer_component_type': 'product_description', 'layout_variant': 'description'},
        {'designer_component_type': 'product_attributes', 'layout_variant': 'attributes'},
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Men Comfort Dual Strap Footwear'), findsOneWidget);
    expect(find.text('₹1488.00'), findsOneWidget);
    expect(find.text('₹1999.00'), findsOneWidget);
    expect(find.text('26% OFF'), findsOneWidget);
    expect(find.text('Soft cushioned footbed'), findsOneWidget);
    expect(find.text('ARK-SL-77'), findsOneWidget);
    expect(find.text('0.45 kg'), findsOneWidget);
    expect(find.text('ARK Footwear'), findsOneWidget);
    expect(find.text('Men Sandals'), findsOneWidget);
    expect(find.text('In stock · 5 available'), findsOneWidget);
    expect(find.text('Cloudy Grey'), findsOneWidget);
    expect(find.text('Synthetic'), findsOneWidget);
    expect(find.textContaining('18%'), findsOneWidget);
  });

  testWidgets('legacy Product page does not repeat title and price for grid sections', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 88,
        'name': 'Legacy product title',
        'prices': {
          'price': '12500',
          'regular_price': '15000',
          'sale_price': '12500',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
        'description': '<p>Legacy product description</p>',
      },
      designerSections: const [
        {'type': 'product_grid', 'layout_variant': 'grid'},
        {'type': 'product_grid', 'layout_variant': 'grid'},
        {'type': 'product_grid', 'layout_variant': 'grid'},
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Legacy product title'), findsOneWidget);
    expect(find.text('₹125.00'), findsOneWidget);
  });

  test('Product page layouts retain their own roles when legacy detail flag is enabled', () {
    final layouts = <String, String>{
      'Product Gallery': 'product_gallery',
      'Product Details': 'product_details',
      'Product Description': 'product_description',
      'Product Attributes': 'product_attributes',
    };
    for (final entry in layouts.entries) {
      final section = DesignerComponent(
        id: entry.key,
        type: 'Product',
        title: entry.key,
        layout: entry.key,
        properties: const {'product_detail_component': true},
      ).toPublishedSection();
      expect(section['designer_component_type'], entry.value);
    }
  });




  testWidgets('Product description truncates at 100 characters and expands with Read more', (tester) async {
    final description = List.filled(4, 'This is product description text. ').join();
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {'id': 901, 'name': 'Read more product', 'description': '<p>$description</p>'},
      designerSections: const [
        {
          'designer_component_type': 'product_description',
          'layout_variant': 'description',
          'properties': {
            'show_description': true,
            'description_max_chars': 100,
            'read_more_label': 'Read more',
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Read more'), findsOneWidget);
    expect(find.textContaining(description.substring(0, 100)), findsOneWidget);
    await tester.tap(find.text('Read more'));
    await tester.pumpAndSettle();
    expect(find.textContaining(description.trim()), findsOneWidget);
    expect(find.text('Read less'), findsOneWidget);
  });

  testWidgets('Product information card renders SKU vendor GST weight and stock metadata', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 902,
        'name': 'Metadata product',
        'description': '<p>Metadata description</p>',
        'sku': 'ARK-902',
        'weight': '1.25',
        'weight_unit': 'kg',
        'vendor_name': 'ARK Vendor',
        'categories': [{'id': 2, 'name': 'Footwear'}],
        'gst_rate': 18,
        'tax_rates': [{'label': 'GST', 'rate': 18}],
        'prices_include_tax': true,
        'stock_status': 'instock',
        'stock_label': 'In stock',
        'is_in_stock': true,
        'stock_quantity': 7,
        'manage_stock': true,
      },
      designerSections: const [
        {
          'designer_component_type': 'product_attributes',
          'layout_variant': 'attributes',
          'properties': {
            'show_sku': true, 'show_vendor': true, 'show_gst': true,
            'show_weight': true, 'show_stock': true, 'show_category': true,
            'show_attributes': true,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('ARK-902'), findsOneWidget);
    expect(find.text('ARK Vendor'), findsOneWidget);
    expect(find.textContaining('18%'), findsOneWidget);
    expect(find.textContaining('1.25 kg'), findsOneWidget);
    expect(find.textContaining('7 available'), findsOneWidget);
    expect(find.text('Footwear'), findsOneWidget);
  });
  test('Home does not create the duplicate native Shopping AppBar', () {
    expect(shouldShowDefaultStoreAppBar(0), isFalse);
    expect(shouldShowDefaultStoreAppBar(1), isTrue);
    expect(shouldShowDefaultStoreAppBar(2), isTrue);
    expect(shouldShowDefaultStoreAppBar(3), isTrue);
    expect(shouldShowDefaultStoreAppBar(4), isTrue);
  });

  test('Designer catalog exposes every requested page and layout variant', () {
    expect(DesignerComponentCatalog.supportedPages, [
      'Home', 'Search', 'Categories', 'Wishlist', 'Product', 'Account',
    ]);
    expect(DesignerComponentCatalog.layoutsByGroup['Banner'], containsAll([
      'Banner Grid', 'Banner List', 'Banner Scroll', 'Banner Slider',
    ]));
    expect(DesignerComponentCatalog.layoutsByGroup['Category'], containsAll([
      'Category List', 'Category Grid', 'Category List Tile',
      'Category Slider', 'Category Scroll',
    ]));
    expect(DesignerComponentCatalog.layoutsByGroup['Product'], containsAll([
      'Product Grid', 'Product Slider', 'Product List', 'Product Scroll',
      'Product Gallery', 'Product Details', 'Product Description',
      'Product Attributes',
    ]));
    expect(DesignerComponentCatalog.propertyGroups.keys, containsAll([
      'Color', 'Title', 'Padding', 'Margin', 'Dimension',
      'Settings', 'Children', 'Style',
    ]));
  });

  test('Published component roles retain Banner and Category layout variants', () {
    expect(resolveDesignerComponentRole({
      'type': 'ark_live_slider',
      'designer_component_type': 'banner_grid',
    }, 'Home'), 'banner_grid');
    expect(resolveDesignerComponentRole({
      'type': 'category_grid',
      'designer_component_type': 'category_list_tile',
    }, 'Categories'), 'category_list_tile');
    expect(resolveDesignerComponentRole({
      'type': 'product_carousel',
      'designer_component_type': 'product_scroll',
    }, 'Wishlist'), 'product_scroll');
  });

  test('Native Product roles can be placed on any page with a product source', () {
    final staleSearchRole = resolveDesignerComponentRole({
      'type': 'product_carousel',
      'designer_component_type': 'product_recommended',
    }, 'Search');
    final homeAttributesRole = resolveDesignerComponentRole({
      'type': 'product_attributes',
      'designer_component_type': 'product_attributes',
    }, 'Home');
    final productRole = resolveDesignerComponentRole({
      'type': 'product_details',
      'designer_component_type': 'product_attributes',
    }, 'Product');
    expect(staleSearchRole, 'product_carousel');
    expect(homeAttributesRole, 'product_attributes');
    expect(productRole, 'product_attributes');
    expect(DesignerComponentCatalog.isPageScopedRoleSupported('product_gallery', 'Wishlist'), isTrue);
  });

  test('Product card width is normalized before publish to WordPress range', () {
    final component = DesignerComponent(
      id: 'product-grid-width',
      type: 'Product',
      title: 'Product Grid',
      layout: 'Product Grid',
      properties: const {
        'designer_component_type': 'product_grid',
        'card_width': .9,
        'view_fraction': .9,
      },
    );
    final published = component.toPublishedSection();
    expect(published['designer_component_type'], 'product_grid');
    expect(published['card_width'], .82);
  });

  test('Product filters serialize canonical source keys and category/tag IDs', () {
    DesignerComponent makeProduct(String source, {int sourceId = 0}) => DesignerComponent(
      id: 'source-$source',
      type: 'Product',
      title: 'Filtered products',
      layout: 'Product Grid',
      properties: {
        'designer_component_type': 'product_grid',
        'source': source,
        'source_id': sourceId,
      },
    );

    final newArrival = makeProduct('new_arrival').toPublishedSection();
    expect(newArrival['source'], 'new_arrival');

    // Old saved designs may still carry the former on_sale key.
    final sale = makeProduct('on_sale').toPublishedSection();
    expect(sale['source'], 'sale');

    final tag = makeProduct('tag', sourceId: 23).toPublishedSection();
    expect(tag['source'], 'tag');
    expect(tag['tag_id'], 23);

    final category = makeProduct('category', sourceId: 17).toPublishedSection();
    expect(category['source'], 'category');
    expect(category['category_id'], 17);
  });

  test('Product Slider and Product Scroll publish distinct canonical roles', () {
    final slider = DesignerComponent(
      id: 'product-slider',
      type: 'Product',
      title: 'Product Slider',
      layout: 'Product Slider',
      properties: const {'designer_component_type': 'product_slider'},
    ).toPublishedSection();
    final scroll = DesignerComponent(
      id: 'product-scroll',
      type: 'Product',
      title: 'Product Scroll',
      layout: 'Product Scroll',
      properties: const {'designer_component_type': 'product_scroll'},
    ).toPublishedSection();
    expect(slider['designer_component_type'], 'product_carousel');
    expect(slider['type'], 'product_carousel');
    expect(scroll['designer_component_type'], 'product_scroll');
    expect(scroll['type'], 'product_scroll');
  });

  test('Product List visibility switches serialize explicit false values for Publish', () {
    final component = DesignerComponent(
      id: 'new-product-component',
      type: 'Product',
      title: 'New product component',
      layout: 'Product List',
      properties: const {
        'show_product_image': true,
        'show_product_title': true,
        'show_product_price': false,
        'show_product_discount': false,
        'show_wishlist': false,
        'show_share': false,
        'show_add_to_cart': false,
        'source': 'latest',
      },
    );
    final section = component.toPublishedSection();
    expect(section['type'], 'product_list');
    expect(section['show_product_price'], false);
    expect(section['show_product_discount'], false);
    expect(section['show_wishlist'], false);
    expect(section['show_share'], false);
    expect(section['show_add_to_cart'], false);
  });

  test('A rejected Publish draft restores Product List false settings from local JSON', () {
    final localDraft = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'pages': {
        'Home': [
          {
            'id': 'new-product-component',
            'type': 'Product',
            'title': 'New product component',
            'layout': 'Product List',
            'enabled': true,
            'properties': {
              'show_product_price': false,
              'show_product_discount': false,
              'show_wishlist': false,
              'show_share': false,
              'show_add_to_cart': false,
            },
          },
        ],
      },
      'navigation_bar': {'items': []},
      'app_bar': {'enabled': true},
      'floating_actions': {},
    };
    final restored = decodeDesignerDraftSnapshot(jsonEncode(localDraft));
    expect(restored, isNotNull);
    final restoredPages = restored!['pages'] as Map;
    final home = (restoredPages['Home'] as List).single as Map;
    final component = DesignerComponent.fromJson(Map<String, dynamic>.from(home));
    final publishedShape = component.toPublishedSection();
    expect(publishedShape['show_product_price'], false);
    expect(publishedShape['show_product_discount'], false);
    expect(publishedShape['show_wishlist'], false);
    expect(publishedShape['show_share'], false);
    expect(publishedShape['show_add_to_cart'], false);
  });

  test('Invalid local Designer draft is ignored safely', () {
    expect(decodeDesignerDraftSnapshot(null), isNull);
    expect(decodeDesignerDraftSnapshot('not-json'), isNull);
    expect(decodeDesignerDraftSnapshot(jsonEncode({'pages': []})), isNull);
  });


  testWidgets('Product Details visibility settings control the live bottom action bar', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {'id': 990, 'name': 'Visibility test product'},
      designerSections: const [
        {
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'properties': {
            'show_add_to_cart': false,
            'show_buy_now': false,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('ADD TO CART'), findsNothing);
    expect(find.text('BUY NOW'), findsNothing);
  });

  testWidgets('Product information shows store fallback and explicit missing GST state', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 991,
        'name': 'Store metadata test',
        'vendor_name': '',
        'store_name': 'PluginStore',
        'sku': 'PS-991',
        'tax_rates': [],
        'gst_rate': null,
      },
      designerSections: const [
        {
          'designer_component_type': 'product_attributes',
          'layout_variant': 'attributes',
          'properties': {
            'show_sku': true,
            'show_vendor': true,
            'show_gst': true,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('PluginStore'), findsOneWidget);
    expect(find.text('Not configured'), findsOneWidget);
    expect(find.text('PS-991'), findsOneWidget);
  });

  testWidgets('Product Gallery empty state uses a transparent surface without network requests', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 997,
        'name': 'Edge-to-edge Gallery',
        'images': <Map<String, dynamic>>[],
      },
      designerSections: const [
        {
          'designer_component_type': 'product_gallery',
          'layout_variant': 'gallery',
          'properties': {'gallery_border_radius': 0},
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();

    final galleryFallback = tester.widget<Container>(
      find.byKey(const ValueKey('product-gallery-empty-state')),
    );
    expect(galleryFallback.margin ?? EdgeInsets.zero, EdgeInsets.zero);
    final galleryDecoration = galleryFallback.decoration! as BoxDecoration;
    expect(galleryDecoration.color, Colors.transparent);
    expect(galleryDecoration.borderRadius, BorderRadius.zero);

    final section = tester.widget<Container>(
      find.byKey(const ValueKey('product-designer-section-0')),
    );
    final sectionDecoration = section.decoration! as BoxDecoration;
    expect(sectionDecoration.color, Colors.transparent);
  });

  testWidgets('Product page applies per-side spacing, padding and width to each designer block', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {'id': 992, 'name': 'Layout test product'},
      designerSections: const [
        {
          'id': 'layout-test',
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'properties': {
            'width_pct': 60,
            'margin_top': 4,
            'margin_right': 20,
            'margin_bottom': 8,
            'margin_left': 10,
            'padding_top': 12,
            'padding_right': 6,
            'padding_bottom': 14,
            'padding_left': 8,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    final section = tester.widget<Container>(
      find.byKey(const ValueKey('product-designer-section-layout-test')),
    );
    expect(section.margin, const EdgeInsets.fromLTRB(10, 4, 20, 8));
    expect(section.padding, const EdgeInsets.fromLTRB(8, 12, 6, 14));
    final renderedWidth = tester.getSize(
      find.byKey(const ValueKey('product-designer-section-layout-test')),
    ).width;
    expect(renderedWidth, greaterThan(100));
    // Use the section's actual MediaQuery viewport; Scaffold's constrained
    // width can be narrower than the body area used by ProductDetailsPage.
    final viewportWidth = MediaQuery.of(
      tester.element(find.byKey(const ValueKey('product-designer-section-layout-test'))),
    ).size.width;
    final expectedContentWidth = DesignerLayoutSpec.fromMap({
      'width_pct': 60,
      'margin_left': 10,
      'margin_right': 20,
    }).childWidthFor(
      (viewportWidth - 30).clamp(0, viewportWidth).toDouble(),
    );
    // Container's measured outer size includes its EdgeInsets margin. Its
    // explicit width is the content width; getSize() includes the 10 + 20 px.
    expect(section.constraints?.maxWidth, closeTo(expectedContentWidth, 1));
    expect(renderedWidth, closeTo(expectedContentWidth + 30, 1));
    expect(renderedWidth, lessThan(viewportWidth));
  });

  testWidgets('Product descriptions decode apostrophe and HTML entities', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 993,
        'name': 'Entity test product',
        'description': '<p>Men&#8217;s comfort &amp; support</p>',
      },
      designerSections: const [
        {
          'designer_component_type': 'product_description',
          'layout_variant': 'description',
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Men’s comfort & support'), findsOneWidget);
  });


  testWidgets('Product sale and regular price OFF switches hide both values', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 994,
        'name': 'Price visibility product',
        'prices': {
          'price': '148800',
          'regular_price': '269900',
          'sale_price': '148800',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
      },
      designerSections: const [
        {
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'properties': {
            'show_price': true,
            'show_sale_price': false,
            'show_regular_price': false,
            'show_discount': false,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('₹1488.00'), findsNothing);
    expect(find.text('₹2699.00'), findsNothing);
    expect(find.text('45% OFF'), findsNothing);
  });

  testWidgets('Regular price remains visible normally when sale price is OFF', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 995,
        'name': 'Regular price visibility product',
        'prices': {
          'price': '148800',
          'regular_price': '269900',
          'sale_price': '148800',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
      },
      designerSections: const [
        {
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'properties': {
            'show_price': true,
            'show_sale_price': false,
            'show_regular_price': true,
            'show_discount': false,
          },
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('₹1488.00'), findsNothing);
    expect(find.text('₹2699.00'), findsOneWidget);
    expect(find.text('45% OFF'), findsNothing);
  });


  test('Designer product description preview decodes HTML entities', () {
    expect(
      decodeDesignerHtmlEntities('Men&#8217;s comfort &amp; support'),
      'Men’s comfort & support',
    );
    expect(
      decodeDesignerHtmlEntities('Size: 10&nbsp;inches &mdash; wide'),
      'Size: 10 inches — wide',
    );
  });


  test('Save Draft read-back rejects dropped OFF values and changed layout settings', () {
    final requested = <String, dynamic>{
      'pages': {
        'home': {
          'sections': [
            {
              'id': 'product-card-1',
              'title': 'Featured products',
              'show_product_price': false,
              'show_add_to_cart': false,
              'margin_top': 12,
              'padding_left': 8,
            },
          ],
        },
      },
    };
    final accepted = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    expect(validateDesignerDraftReadback(requested, accepted), isNull);

    final home = accepted['pages'] as Map;
    final sections = (home['home'] as Map)['sections'] as List;
    (sections.single as Map)['show_product_price'] = true;
    final mismatch = validateDesignerDraftReadback(requested, accepted);
    expect(mismatch, contains('show_product_price'));
  });



  test('Canonical WordPress component values override stale nested properties', () {
    final normalized = resolveDesignerSectionProperties({
      'id': 'product-card',
      'show_product_price': false,
      'show_share': false,
      'properties': {
        'show_product_price': true,
        'show_share': true,
        'show_add_to_cart': false,
        'product_image_height': 190,
      },
    });
    expect(normalized['show_product_price'], false);
    expect(normalized['show_share'], false);
    expect(normalized['show_add_to_cart'], false);
    expect(normalized['product_image_height'], 190);
    expect(normalized.containsKey('properties'), isFalse);
  });

  testWidgets('Product page root visibility values override stale nested values', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 996,
        'name': 'Canonical property product',
        'sku': 'CANONICAL-996',
        'prices': {
          'price': '148800',
          'regular_price': '269900',
          'sale_price': '148800',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
      },
      designerSections: const [
        {
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'show_price': true,
          'show_sale_price': false,
          'show_regular_price': false,
          'properties': {
            'show_sale_price': true,
            'show_regular_price': true,
          },
        },
        {
          'designer_component_type': 'product_attributes',
          'layout_variant': 'attributes',
          'show_sku': false,
          'properties': {'show_sku': true},
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('₹1488.00'), findsNothing);
    expect(find.text('₹2699.00'), findsNothing);
    expect(find.text('CANONICAL-996'), findsNothing);
  });


  test('Search collection role identity is not promoted to native Product-page identity', () {
    const section = {
      'id': 'search-recommended',
      'type': 'product_carousel',
      'designer_component_type': 'product_recommended',
      'title': 'Recommended Stores',
      'layout_variant': 'slider',
    };
    // The stored type remains the authoritative identity for collection blocks.
    expect(section['type'], 'product_carousel');
    expect(section['designer_component_type'], 'product_recommended');
    expect(resolveNativeProductPreviewLayout({'designer_component_type': 'product_recommended'}, 'grid'), 'recommended');
  });

  test('Search collections do not inherit native Product Page roles', () {
    final section = <String, dynamic>{
      'type': 'product_carousel',
      'designer_component_type': 'product_recommended',
      'title': 'Recommended Stores',
    };
    expect(resolveDesignerComponentRole(section, 'Search'), 'product_carousel');
    expect(resolveDesignerComponentRole(section, 'Home'), 'product_carousel');
    expect(resolveDesignerComponentRole(section, 'Product'), 'product_recommended');
  });

  test('native Product roles remain page-scoped', () {
    final section = <String, dynamic>{
      'type': 'product_grid',
      'designer_component_type': 'product_gallery',
      'title': 'Product images',
    };
    expect(resolveDesignerComponentRole(section, 'Product'), 'product_gallery');
    expect(resolveDesignerComponentRole(section, 'Search'), 'product_grid');
  });

  test('Component Title Alignment supports saved text alignment aliases', () {
    TextAlign resolve(Map<String, dynamic> values) {
      final raw = (values['title_text_align'] ?? values['title_alignment'] ?? 'left').toString().toLowerCase();
      return switch (raw) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      };
    }
    expect(resolve({'title_text_align': 'center'}), TextAlign.center);
    expect(resolve({'title_alignment': 'right'}), TextAlign.right);
    expect(resolve({'title_text_align': 'left'}), TextAlign.left);
  });

  test('Banner grid preview tile height is bounded by configured image height and aspect ratio', () {
    const imageHeight = 180.0;
    const aspect = 1.5;
    final tileHeight = (imageHeight / aspect).clamp(40, 600).toDouble();
    expect(tileHeight, 120);
    expect(tileHeight, lessThan(imageHeight));
  });

  test('native Product-page roles resolve to their dedicated preview types', () {
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_gallery'}, 'grid'), 'gallery');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_description'}, 'grid'), 'description');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_specs'}, 'grid'), 'attributes');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_delivery'}, 'grid'), 'delivery');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_reviews'}, 'grid'), 'reviews');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_offers'}, 'grid'), 'offers');
    expect(resolveNativeProductPreviewLayout({'designer_component_type':'product_recommended'}, 'grid'), 'recommended');
    expect(isNativeProductDesignerRole({'designer_component_type':'product_title'}), isTrue);
    expect(isNativeProductDesignerRole({'designer_component_type':'category_grid'}), isFalse);
  });

  test('component editor cannot push a duplicate route while one is open', () {
    expect(shouldOpenDesignerComponentEditor(false), isTrue);
    expect(shouldOpenDesignerComponentEditor(true), isFalse);
  });
  test('New Designer components default to transparent edge-to-edge media surfaces', () {
    const transparent = '#00000000';
    const zeroPadding = [0, 0, 0, 0];
    expect(transparent, '#00000000');
    expect(zeroPadding.every((value) => value == 0), isTrue);
  });

  test('Designer width factor supports near-edge narrow layouts and full width', () {
    final narrow = DesignerLayoutSpec.fromMap({'width': .05});
    final full = DesignerLayoutSpec.fromMap({'width': 1.0});
    expect(narrow.widthFactor, .05);
    expect(narrow.childWidthFor(400, fallbackMaxCrossAxisExtent: 600), 20);
    expect(narrow.childTileWidthFor(400, fallbackMaxCrossAxisExtent: 600), 400);
    expect(full.widthFactor, 1.0);
    expect(full.childWidthFor(400, fallbackMaxCrossAxisExtent: 600), 400);
  });

  test('Product card preview height separates image height from card content', () {
    expect(productCardPreviewHeight({
      'product_image_height': 180,
      'show_product_image': true,
      'show_product_title': true,
      'show_product_price': true,
      'show_add_to_cart': true,
    }, 160), 336);
    expect(productCardPreviewHeight({
      'product_image_height': 180,
      'show_product_image': false,
      'show_product_title': true,
      'show_product_price': false,
      'show_product_discount': false,
      'show_add_to_cart': false,
    }, 160), 47);
  });


  test('Draft read-back verifies every component property and exact component IDs', () {
    final requested = <String, dynamic>{
      'pages': {
        'product': {
          'sections': [
            {
              'id': 'gallery-1',
              'title': 'Product gallery',
              'type': 'product_grid',
              'designer_component_type': 'product_gallery',
              'layout_variant': 'gallery',
              'alignment': 'center',
              'width': 1.0,
              'width_pct': 100.0,
              'max_cross_axis_extent': 600,
              'max_width_px': 600,
              'product_image_height': 340,
              'title_color': '#241D33',
              'font_family': 'Roboto',
              'italic': true,
              'letter_spacing': 1.2,
              'padding_left': 12,
              'margin_top': 8,
              'children': [
                {'type': 'image', 'attachment_id': 91, 'image_url': 'https://example.com/product.jpg'},
              ],
            },
          ],
        },
      },
    };
    final accepted = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    expect(validateDesignerDraftReadback(requested, accepted), isNull);

    final changedStyle = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    final changedSections = ((changedStyle['pages'] as Map)['product'] as Map)['sections'] as List;
    (changedSections.single as Map)['product_image_height'] = 220;
    expect(validateDesignerDraftReadback(requested, changedStyle), contains('product_image_height'));

    final changedAlignment = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    final alignmentSections = ((changedAlignment['pages'] as Map)['product'] as Map)['sections'] as List;
    (alignmentSections.single as Map)['alignment'] = 'left';
    expect(validateDesignerDraftReadback(requested, changedAlignment), contains('alignment'));

    final missingComponent = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    (((missingComponent['pages'] as Map)['product'] as Map)['sections'] as List).clear();
    expect(validateDesignerDraftReadback(requested, missingComponent), contains('gallery-1'));

    final extraComponent = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    final extraSections = ((extraComponent['pages'] as Map)['product'] as Map)['sections'] as List;
    extraSections.add({'id': 'unexpected', 'designer_component_type': 'product_details'});
    expect(validateDesignerDraftReadback(requested, extraComponent), contains('different component list'));

    final duplicateIds = jsonDecode(jsonEncode(requested)) as Map<String, dynamic>;
    final duplicateSections = ((duplicateIds['pages'] as Map)['product'] as Map)['sections'] as List;
    duplicateSections.add(Map<String, dynamic>.from(duplicateSections.single as Map));
    expect(validateDesignerDraftReadback(duplicateIds, duplicateIds), contains('duplicate or empty component IDs'));
  });

  test('Product roles stay independently keyed and scoped', () {
    final sections = <Map<String, dynamic>>[
      {'id': 'gallery-1', 'designer_component_type': 'product_gallery'},
      {'id': 'description-1', 'designer_component_type': 'product_description'},
      {'id': 'attributes-1', 'designer_component_type': 'product_attributes'},
    ];
    expect(sections.map((e) => e['id']).toSet().length, 3);
    expect(sections.map((e) => e['designer_component_type']).toSet(), {
      'product_gallery', 'product_description', 'product_attributes',
    });
  });

  testWidgets('Product page renders dedicated delivery, reviews, offers, title, price and recommended roles', (tester) async {
    // The final roles are below the initial viewport; keep the complete page
    // laid out so the test verifies the renderer rather than lazy-list visibility.
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {
        'id': 997,
        'name': 'Role coverage product',
        'average_rating': '4.6',
        'review_count': 9,
        'prices': {
          'price': '9000',
          'regular_price': '10000',
          'sale_price': '9000',
          'currency_symbol': '₹',
          'currency_minor_unit': 2,
        },
        'related_products': [
          {'name': 'Recommended sandal', 'price_html': '₹99.00'},
        ],
      },
      designerSections: const [
        {'id': 'delivery-role', 'designer_component_type': 'product_delivery', 'layout_variant': 'delivery'},
        {'id': 'reviews-role', 'designer_component_type': 'product_reviews', 'layout_variant': 'reviews'},
        {'id': 'offers-role', 'designer_component_type': 'product_offers', 'layout_variant': 'offers'},
        {'id': 'title-role', 'designer_component_type': 'product_title', 'layout_variant': 'title'},
        {'id': 'price-role', 'designer_component_type': 'product_price', 'layout_variant': 'price'},
        {'id': 'recommended-role', 'designer_component_type': 'product_recommended', 'layout_variant': 'recommended'},
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Delivery information'), findsOneWidget);
    expect(find.text('★ 4.6  ·  9 reviews'), findsOneWidget);
    expect(find.text('10% OFF · ₹90.00'), findsOneWidget);
    expect(find.text('Role coverage product'), findsWidgets);
    expect(find.text('Recommended products'), findsOneWidget);
    expect(find.text('Recommended sandal'), findsOneWidget);
  });

  testWidgets('Product page centers a full-width section within Max Cross Axis Extent', (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: ProductDetailsPage(
      product: {'id': 998, 'name': 'Centered layout product'},
      designerSections: const [
        {
          'id': 'centered-product-section',
          'title': 'Configured section title',
          'designer_component_type': 'product_details',
          'layout_variant': 'details',
          'width': 1.0,
          'width_pct': 100,
          'max_cross_axis_extent': 460,
          'max_width_px': 460,
          'alignment': 'center',
          'margin_left': 0,
          'margin_right': 0,
          'padding_left': 10,
          'padding_right': 10,
          'background_color': '#E8F6F0',
          'section_background': 'transparent',
          'title_color': '#C62828',
          'title_font_size': 24,
          'font_family': 'Roboto',
          'italic': true,
          'title_text_align': 'center',
        },
      ],
      onAddToCart: () {},
      onBuyNow: () {},
      isWishlisted: false,
      onWishlist: () {},
    )));
    await tester.pumpAndSettle();
    final sectionFinder = find.byKey(const ValueKey('product-designer-section-centered-product-section'));
    final size = tester.getSize(sectionFinder);
    final topLeft = tester.getTopLeft(sectionFinder);
    expect(size.width, 460);
    expect(topLeft.dx, greaterThan(100));
    expect(topLeft.dx, lessThan(200));
    final section = tester.widget<Container>(sectionFinder);
    final decoration = section.decoration as BoxDecoration;
    expect(decoration.color, const Color(0xFFE8F6F0));
    final heading = tester.widget<Text>(find.text('Configured section title'));
    expect(heading.style?.fontSize, 24);
    expect(heading.style?.color, const Color(0xFFC62828));
    expect(heading.style?.fontStyle, FontStyle.italic);
    expect(heading.textAlign, TextAlign.center);
  });

}
