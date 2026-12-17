# ARK Designer component contract (one-minute map)

This document is the maintenance map for component registration, editing, JSON serialization, WordPress persistence and native rendering. Keep it updated whenever a component or property is added.

## 1. Runtime path

```text
DesignerComponentCatalog.layoutsByGroup
        │
        ▼
GlowHitDesignerPage._showComponentPicker / _layoutPickerList
        │  selects group + layout
        ▼
_addComponent()
        │  creates stable id + canonical designer_component_type
        ▼
_componentVisual()
        │  immediate editor preview; property widgets update component.properties
        ▼
DesignerLayoutSpec.fromMap()
        │  shared dimensions, spacing, margin and padding aliases
        ▼
DesignerComponent.toPublishedSection()
        │  canonical role + explicit false toggles + stable JSON values
        ▼
_persist(publish: true)
        │  POST designer/config, then validateDesignerDraftReadback()
        ▼
WordPress ARK App Designer sanitize_config()
        │  retains designer_component_type and applies server bounds
        ▼
Published /wp-json/ark-designer/v1/config
        │
        ├── Home / Search / Categories / Wishlist / Account
        │      lib/main.dart: _buildDesignerSection / component render branches
        │
        └── Product detail screen
               lib/product_details_page.dart: ProductDetailsPage native role sections
```

## 2. Supported pages

`Home`, `Search`, `Categories`, `Wishlist`, `Product`, `Account`.

Banner, Category and WooCommerce Product collection components may be placed on any of these pages. Native Product detail roles (Gallery, Details, Description and Attributes) can be placed on any configured page. On Product, they use the current product context; on Home/Search/Categories/Wishlist/Account, they resolve the first product matching that component's configured source/filter.

## 3. Component registry and published roles

| Group | Designer layout | Published `designer_component_type` | Native renderer |
|---|---|---|---|
| Banner | Banner Grid | `banner_grid` | `main.dart` banner grid |
| Banner | Banner List | `banner_list` | `main.dart` banner list |
| Banner | Banner Scroll | `banner_scroll` | `main.dart` banner rail |
| Banner | Banner Slider | `banner_slider` | `ark_live_slider` carousel |
| Category | Category List | `category_list` | `main.dart` category list |
| Category | Category Grid | `category_grid` | `main.dart` category grid |
| Category | Category List Tile | `category_list_tile` | `main.dart` category tiles |
| Category | Category Slider | `category_slider` | `main.dart` category carousel |
| Category | Category Scroll | `category_scroll` | `main.dart` category rail |
| Product | Product Grid | `product_grid` | `main.dart` Product Grid |
| Product | Product Slider | `product_carousel` | `main.dart` Product carousel |
| Product | Product List | `product_list` | `main.dart` Product List |
| Product | Product Scroll | `product_scroll` | `main.dart` Product rail |
| Product | Product Gallery | `product_gallery` | `ProductDetailsPage` Gallery |
| Product | Product Details | `product_details` | `ProductDetailsPage` Details |
| Product | Product Description | `product_description` | `ProductDetailsPage` Description |
| Product | Product Attributes | `product_attributes` | `ProductDetailsPage` Information |

`product_slider` is accepted as a legacy input alias and is written back as `product_carousel`. `product_specs` is the legacy alias for `product_attributes`.

## 4. Property groups

The canonical group/key index lives in `lib/designer_component_catalog.dart`. The shared dimension parser lives in `lib/designer_layout_contract.dart`.

| Editor group | Core JSON keys |
|---|---|
| Color | `background_color`, `title_color`, `text_color`, `card_background` |
| Title | `title`, `description`, `show_title`, `countdown_enabled`, `countdown_time`, `title_text_align`, `title_font_size`, `title_font_weight`, `title_bottom_spacing` |
| Padding | `padding_top`, `padding_bottom`, `padding_left`, `padding_right` |
| Margin | `margin_top`, `margin_bottom`, `margin_left`, `margin_right` |
| Dimension | `height`, `width`, `max_cross_axis_extent`, `main_axis_spacing`, `cross_axis_spacing`, `border_radius`, `horizontal`, `cross_axis_count`, `cross_aspect_ratio`, `elevation`, `fixed_grid_view_count` |
| Settings | `visible`, `show_product_image`, `show_product_title`, `show_product_price`, `show_product_discount`, `show_wishlist`, `show_share`, `show_add_to_cart`, product source keys |
| Children | `children[]`, `attachment_id`, `image_url`, `link`, `text` |
| Style | `title_background_color`, `italic`, `letter_spacing`, `word_spacing`, `font_family`, `card_design`, `card_radius`, `card_depth`, animations |

Banner Slider style controls include `control`, `autoplay`, `autoplay_seconds`, `view_fraction`, `fade`, `pause`, `dots` and `arrows`.

Category source controls include `parent_category_id` and `show_all_categories`. Product collection source values include `latest`, `featured`, `sale`, `category`, `tag`, `wishlist`, `top_rated`, `best_selling` and `recent` where the Store API query supports them.

For Product collections, `width` / `width_pct` controls the section shell. `card_width` controls each product tile and is normalized to the WordPress range **0.32–0.82** before Publish. Do not use one key for both purposes.

## 5. Publish contract

1. Every section has a unique stable `id`.
2. `designer_component_type` is the component identity; `type` may be a shared storage/render type.
3. Nested `properties` may exist for legacy clients; explicit flat root values win.
4. Explicit `false` toggles must remain false after sanitization.
5. Layout values use the same aliases from `DesignerLayoutSpec.canonicalAliases()`.
6. Publish is successful only after WordPress returns the saved configuration and `validateDesignerDraftReadback()` confirms page, component ID, role and property parity.
7. Never suppress a read-back mismatch to show a false success message. Correct the serializer or server sanitizer instead.

## 6. Tests and CI

Flutter:
- `test/widget_test.dart`: page/role mapping, toggle serialization, component catalog and Product card width contract.
- `test/designer_layout_contract_regression_test.dart`: dimension, margin, padding and alias parity.
- Required CI: Flutter Analyze, widget/unit tests, release APK build and artifact upload.

WordPress:
- `wp-content/plugins/ark-app-designer/tests/component-publish-contract-test.php`: server catalog, role identity, false toggles and card-width sanitizer.
- Required CI: PHP syntax, JavaScript syntax and Designer persistence regression checks.

A successful CI run proves analysis/tests/build packaging; it does not replace a real Test WordPress Save Draft/Publish/read-back check or a device screenshot comparison.


## Product source filter values (Flutter ↔ WordPress contract)

Product collection components publish one canonical `source` value:
`latest`, `new_arrival`, `featured`, `category`, `tag`, `sale`, `top_rated`,
`best_selling`, `wishlist`, or `recent`. `category_id` and `tag_id` identify
the selected taxonomy term. The old `on_sale` value remains input-compatible
and is written back as `sale`; `new_arrival` must remain distinct from `latest`
so the renderer can sort by WooCommerce `date_created` without collapsing the
user's explicit filter. The selected filter and IDs are part of the published
component JSON and must pass publish/read-back equality.


## Edge-to-edge media preview and section width

Banner, Category and Product Designer previews render media without a default
white Card surface or elevation. The image itself is clipped only by the
configured radius. Product and category previews keep their content labels but
do not add a decorative Card shell. New components default to zero padding and
zero margin so uploaded media can reach the app viewport edges; users can add
spacing explicitly in Padding/Margin.

The shared `width` factor now supports 5%–100% and applies to the entire
component section on every page, not only Product. Section Alignment (Left,
Center, Right) is applied consistently in preview. `max_cross_axis_extent`
continues to constrain individual child tiles, independently of section width.
The same width factor is consumed by the published native section renderer.


### Width Publish minimum

The Designer Width slider supports 5%–100%. WordPress publish sanitization must
preserve the full 5–100 range rather than silently raising values below 10% to
10%; the app's preview and published renderers both consume the same
`width_pct` value. Section alignment (Left/Center/Right) applies to Banner,
Category and Product collection sections, including the dedicated Product page.
