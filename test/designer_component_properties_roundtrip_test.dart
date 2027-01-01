import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_component_catalog.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';

void main() {
  test('every visible property group is part of the canonical publish contract', () {
    const expectedGroups = <String>{
      'Color', 'Title', 'Padding', 'Margin', 'Dimension', 'Settings', 'Children', 'Style',
    };
    expect(DesignerComponentCatalog.propertyGroups.keys.toSet(), expectedGroups);
    expect(DesignerComponentCatalog.allPropertyKeys, containsAll(
      DesignerComponentCatalog.propertyGroups.values.expand((keys) => keys),
    ));
    expect(DesignerComponentCatalog.allPropertyKeys, containsAll(<String>{
      'background_color', 'title_color', 'description', 'show_title',
      'title_text_align', 'countdown_enabled', 'countdown_time',
      'padding_top', 'padding_right', 'padding_bottom', 'padding_left',
      'margin_top', 'margin_right', 'margin_bottom', 'margin_left',
      'height', 'width', 'max_cross_axis_extent', 'main_axis_spacing',
      'cross_axis_spacing', 'border_radius', 'horizontal', 'cross_axis_count',
      'cross_aspect_ratio', 'elevation', 'fixed_grid_view_count',
      'children', 'font_family', 'title_font_weight', 'letter_spacing',
      'word_spacing', 'italic',
    }));
  });

  test('flat published JSON preserves Color, Title, spacing, Dimensions and Style', () {
    final authored = <String, dynamic>{
      'designer_component_type': 'banner_grid',
      'background_color': '#F4B000',
      'title_color': '#241D33',
      'text_color': '#1E293B',
      'description': 'New arrivals and best deals',
      'show_title': false,
      'title_text_align': 'center',
      'title_font_size': 27,
      'title_font_weight': 'bold',
      'title_max_lines': 2,
      'title_bottom_spacing': 7,
      'countdown_enabled': true,
      'countdown_time': '2027-02-01T10:30:00.000',
      'countdown_size': 22,
      'countdown_alignment': 'right',
      'countdown_background_color': '#7650B8',
      'countdown_text_color': '#FFFFFF',
      'countdown_label_color': '#EDE7F8',
      'countdown_auto_hide': false,
      'padding_top': 0,
      'padding_right': 12,
      'padding_bottom': 4,
      'padding_left': 16,
      'margin_top': 3,
      'margin_right': 0,
      'margin_bottom': 5,
      'margin_left': 8,
      'height': 230,
      'width': 0.82,
      'max_cross_axis_extent': 320,
      'main_axis_spacing': 9,
      'cross_axis_spacing': 13,
      'horizontal_spacing': 0,
      'border_radius': 21,
      'horizontal': false,
      'cross_axis_count': 3,
      'cross_aspect_ratio': 1.35,
      'elevation': 0,
      'fixed_grid_view_count': 6,
      'visible': false,
      'font_family': 'Poppins',
      'italic': true,
      'letter_spacing': 0.5,
      'word_spacing': 1.25,
      'text_style': 'headline',
      'title_background_color': '#FFF0E6',
      'card_background': '#FFFFFF',
      'ads_style': 'premium',
      'ad_label': 'Sponsored',
      'campaign_ids': <int>[12, 24],
      'show_product_image': false,
      'show_product_title': false,
      'show_product_price': false,
      'show_product_discount': false,
      'show_wishlist': false,
      'show_share': false,
      'show_add_to_cart': false,
      'show_dots': false,
      'show_arrows': false,
      'children': <dynamic>[],
    };
    final component = DesignerComponent(
      id: 'component-01',
      type: 'Banner',
      title: 'New arrivals and best deals',
      layout: 'Banner Grid',
      properties: authored,
    );
    final published = component.toPublishedSection();

    for (final key in <String>[
      'background_color', 'title_color', 'text_color', 'description',
      'show_title', 'title_text_align', 'title_font_size', 'title_font_weight',
      'title_max_lines', 'title_bottom_spacing', 'countdown_enabled',
      'countdown_time', 'countdown_size', 'countdown_alignment',
      'countdown_background_color', 'countdown_text_color',
      'countdown_label_color', 'countdown_auto_hide',
      'padding_top', 'padding_right', 'padding_bottom', 'padding_left',
      'margin_top', 'margin_right', 'margin_bottom', 'margin_left',
      'height', 'max_cross_axis_extent', 'main_axis_spacing',
      'cross_axis_spacing', 'horizontal_spacing', 'border_radius',
      'horizontal', 'cross_axis_count', 'cross_aspect_ratio', 'elevation',
      'fixed_grid_view_count', 'visible', 'font_family', 'italic',
      'letter_spacing', 'word_spacing', 'text_style', 'title_background_color',
      'card_background', 'ads_style', 'ad_label', 'campaign_ids',
      'show_product_image', 'show_product_title', 'show_product_price',
      'show_product_discount', 'show_wishlist', 'show_share',
      'show_add_to_cart', 'show_dots', 'show_arrows',
    ]) {
      expect(published, contains(key), reason: 'missing authored key: $key');
      expect(published[key], authored[key], reason: 'changed authored key: $key');
    }
    expect(published['visible'], isFalse);
    expect(published['show_title'], isFalse);
    expect(published['padding_top'], 0);
    expect(published['margin_right'], 0);
    expect(published['elevation'], 0);
    expect(published['width'], 0.82);
    expect(published['width_pct'], 82.0);
    expect(published['height'], 230);
    expect(published['height_px'], 230);
    expect(published['max_width_px'], 320);
    expect(published['max_cross_axis_extent'], 320);
    expect(published['columns'], 3);
    expect(published['cross_axis_count'], 3);
    expect(published['card_depth'], 0);
    expect(published['fixed_grid_view_count'], 6);
    expect(published['limit'], 6);
    expect(published['section_background'], '#F4B000');
  });

  test('children JSON retains order, media identity, active state and destination', () {
    final component = DesignerComponent(
      id: 'banner-children',
      type: 'Banner',
      title: 'Collection',
      layout: 'Banner Slider',
      properties: {
        'designer_component_type': 'banner_slider',
        'children': <dynamic>[
          {
            'type': 'image',
            'attachment_id': 341,
            'image_url': 'https://store.example/uploads/first.jpg',
            'source_url': 'https://store.example/uploads/first.jpg',
            'title': 'First card',
            'active': false,
            'link_type': 'in_app',
            'link_value': 'page:custom_offers',
            'alt_text': 'First image',
          },
          {
            'type': 'video',
            'attachment_id': 0,
            'video_url': 'https://store.example/uploads/second.mp4',
            'source_url': 'https://store.example/uploads/second.mp4',
            'title': 'Second card',
            'active': true,
            'link_type': 'chrome',
            'link_value': 'https://store.example/landing',
          },
        ],
      },
    );
    final children = component.toPublishedSection()['children'] as List;
    expect(children, hasLength(2));
    expect(children[0]['attachment_id'], 341);
    expect(children[0]['title'], 'First card');
    expect(children[0]['active'], isFalse);
    expect(children[0]['link_value'], 'page:custom_offers');
    expect(children[1]['type'], 'video');
    expect(children[1]['title'], 'Second card');
    expect(children[1]['active'], isTrue);
    expect(children[1]['link_value'], 'https://store.example/landing');
  });

  test('all component families retain their selected Designer role', () {
    final components = <DesignerComponent>[
      DesignerComponent(id:'b', type:'Banner', title:'B', layout:'Banner Slider',
        properties:{'children': <dynamic>[], 'show_title': false}),
      DesignerComponent(id:'c', type:'Category', title:'C', layout:'Category List Tile',
        properties:{'designer_component_type':'category_list_tile', 'show_title': false}),
      DesignerComponent(id:'p', type:'Product', title:'P', layout:'Product Gallery',
        properties:{'designer_component_type':'product_gallery', 'show_gallery': false}),
      DesignerComponent(id:'m', type:'More', title:'M', layout:'Ads Sliders',
        properties:{'designer_component_type':'ads_slider', 'campaign_ids': <int>[9]}),
    ];
    final roles = components.map((component) =>
      component.toPublishedSection()['designer_component_type']).toList();
    expect(roles, ['banner_slider', 'category_list_tile', 'product_gallery', 'ads_slider']);
    expect(components[0].toPublishedSection()['show_title'], isFalse);
    expect(components[1].toPublishedSection()['show_title'], isFalse);
    expect(components[2].toPublishedSection()['show_gallery'], isFalse);
    expect(components[3].toPublishedSection()['campaign_ids'], [9]);
  });
}
