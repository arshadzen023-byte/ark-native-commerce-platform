/// Canonical, discoverable contract for every native ARK Designer component.
///
/// Wiring map:
/// picker -> DesignerComponentCatalog -> DesignerComponent.toPublishedSection
/// -> WordPress designer_component_type -> native section renderer.
///
/// Keep labels and wire roles here so picker, tests and documentation share
/// one source of truth. Property groups are intentionally data-only metadata;
/// the editor's live property widgets continue to bind directly to component
/// properties and call _updateSelectedProperty.
class DesignerComponentCatalog {
  DesignerComponentCatalog._();

  static const supportedPages = <String>[
    'Home', 'Search', 'Categories', 'Wishlist', 'Product', 'Account',
  ];

  static const layoutsByGroup = <String, List<String>>{
    'Banner': <String>[
      'Banner Grid', 'Banner List', 'Banner Scroll', 'Banner Slider',
    ],
    'Category': <String>[
      'Category List', 'Category Grid', 'Category List Tile',
      'Category Slider', 'Category Scroll',
    ],
    'Product': <String>[
      'Product Grid', 'Product Slider', 'Product List', 'Product Scroll',
      'Product Gallery', 'Product Details', 'Product Description',
      'Product Attributes',
    ],
    'More': <String>['Ads Sliders'],
    'Other': <String>['Existing section'],
  };

  static const propertyGroups = <String, List<String>>{
    'Color': <String>['background_color', 'title_color', 'text_color', 'card_background', 'promo_card_background', 'promo_badge_background', 'promo_badge_text', 'promo_price_color', 'campaign_heading_color', 'product_title_color', 'image_background_color', 'discount_background_color', 'discount_text_color'],
    'Title': <String>[
      'title', 'description', 'show_title', 'countdown_enabled',
      'countdown_time', 'title_text_align', 'title_font_size',
      'title_font_weight', 'title_max_lines', 'title_bottom_spacing',
    ],
    'Padding': <String>['padding_top', 'padding_bottom', 'padding_left', 'padding_right'],
    'Margin': <String>['margin_top', 'margin_bottom', 'margin_left', 'margin_right'],
    'Dimension': <String>[
      'height', 'width', 'max_cross_axis_extent', 'promo_card_width', 'promo_card_height', 'promo_image_size', 'promo_image_fit', 'main_axis_spacing',
      'cross_axis_spacing', 'border_radius', 'horizontal', 'cross_axis_count',
      'cross_aspect_ratio', 'elevation', 'fixed_grid_view_count',
    ],
    'Settings': <String>[
      'visible', 'ads_enabled', 'show_product_image', 'show_product_title',
      'show_product_price', 'show_product_discount', 'show_ad_badge',
      'show_original_price', 'show_campaign_heading', 'show_trending_items',
      'show_custom_products', 'include_random_products', 'promo_autoplay', 'use_campaign_speed',
      'campaign_ids', 'custom_product_ids', 'trending_source', 'trending_limit',
      'random_product_count', 'show_arrows', 'show_dots', 'show_wishlist',
      'show_share', 'show_add_to_cart', 'source', 'category_id', 'tag_id',
      'parent_category_id', 'show_all_categories',
    ],
    'Children': <String>['children', 'attachment_id', 'image_url', 'link', 'text'],
    'Style': <String>[
      'title_background_color', 'italic', 'letter_spacing', 'ads_style', 'ad_label', 'card_padding_horizontal', 'card_padding_vertical',
      'word_spacing', 'font_family', 'product_title_font_size', 'price_font_size', 'card_design', 'card_radius',
      'card_depth', 'entrance_animation', 'card_animation',
    ],
  };

  /// Canonical set of persisted property keys used by the editor and publish
  /// read-back validator. Add every new property to [propertyGroups] so it is
  /// covered by the same parity gate and regression tests.
  static Set<String> get allPropertyKeys => propertyGroups.values
      .expand((keys) => keys)
      .toSet();

  static const roleByLayout = <String, String>{
    'Banner Grid': 'banner_grid',
    'Banner List': 'banner_list',
    'Banner Scroll': 'banner_scroll',
    'Banner Slider': 'banner_slider',
    'Category List': 'category_list',
    'Category Grid': 'category_grid',
    'Category List Tile': 'category_list_tile',
    'Category Slider': 'category_slider',
    'Category Scroll': 'category_scroll',
    'Product Grid': 'product_grid',
    'Product Slider': 'product_carousel',
    'Product List': 'product_list',
    'Product Scroll': 'product_scroll',
    'Product Gallery': 'product_gallery',
    'Product Details': 'product_details',
    'Product Description': 'product_description',
    'Product Attributes': 'product_attributes',
    'Ads Sliders': 'ads_slider',
  };

  static String roleForLayout(String layout) =>
      roleByLayout[layout] ?? 'other_section';

  static bool isProductCollectionRole(String role) => const <String>{
    'product_grid', 'product_carousel', 'product_slider',
    'product_list', 'product_scroll',
  }.contains(role.toLowerCase());

  static bool isAdsSliderRole(String role) => role.toLowerCase() == 'ads_slider';

  static bool isNativeProductRole(String role) => const <String>{
    'product_gallery', 'product_details', 'product_description',
    'product_attributes', 'product_title', 'product_price',
    'product_delivery', 'product_specs', 'product_reviews',
    'product_offers', 'product_recommended',
  }.contains(role.toLowerCase());

  static bool isPageScopedRoleSupported(String role, String page) {
    // Every catalogued component can be placed on every built-in page. Native
    // Product roles resolve their product from the page's configured source
    // when there is no current ProductDetailsPage context.
    if (!supportedPages.contains(page)) return false;
    return isNativeProductRole(role) ||
        layoutsByGroup.values.expand((items) => items)
            .any((layout) => roleForLayout(layout) == role);
  }
}
