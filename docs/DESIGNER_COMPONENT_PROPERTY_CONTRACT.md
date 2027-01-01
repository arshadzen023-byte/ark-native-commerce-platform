# ARK Designer Component Preview and Publish Contract

## Purpose

The component Properties editor must render the same component model that is serialized to WordPress and used by the native storefront. Do not introduce a separate “media-only” preview for ordinary component editing: it intentionally hides authored layers and makes the preview lie about the final design.

## Data flow

```text
Add Component picker
  -> DesignerComponentCatalog (families, layouts, property groups)
  -> DesignerComponent (id, type, title, layout, properties)
  -> _DesignerComponentEditor
       -> _change(key, value) updates the component model
       -> _componentVisual(component) renders the full live canvas
       -> Done saves a draft and requires WordPress read-back confirmation
  -> DesignerComponent.toPublishedSection()
       -> flat root fields + canonical layout aliases + normalized Children
  -> POST /studio/publish
  -> WordPress sanitize_config()
       -> clean_value() retains bounded property maps/lists
       -> component role and layout aliases are normalized
       -> published_config is returned
  -> Flutter compares every catalogued property by component ID
  -> Only after exact read-back succeeds is local pending-sync cleared
  -> Native storefront renderer consumes the same published fields
```

## Property groups

| Group | Wire fields |
|---|---|
| Color | background_color, title_color, text_color and card/promo/product colors |
| Title | title, description, show_title, alignment, title font settings and countdown fields |
| Padding | padding_top, padding_right, padding_bottom, padding_left |
| Margin | margin_top, margin_right, margin_bottom, margin_left |
| Dimension | height, width, max_cross_axis_extent, main_axis_spacing, cross_axis_spacing, border_radius, horizontal, cross_axis_count, cross_aspect_ratio, elevation, fixed_grid_view_count |
| Settings | visible/status, data source, visibility toggles, campaign/product filters |
| Children | ordered media/text children, attachment IDs, URLs, active flags and links |
| Style | font family, weight, italic, tracking, card design, colors and animations |

The executable key catalogue is `DesignerComponentCatalog.propertyGroups`. The publish read-back gate derives its set from that catalogue using `DesignerComponentCatalog.allPropertyKeys`, plus the legacy compatibility keys.

## Canonical aliases

The component serializer emits compatibility aliases for older plugin/app versions. Keep the following pairs consistent; update the serializer, preview layout contract, WordPress sanitizer and tests together:

- `background_color` → `section_background`
- `title_color` → `text_color` only when no explicit text color is authored
- `height` ↔ `height_px`
- `width` ↔ `width_pct` (fraction vs percent)
- `max_cross_axis_extent` ↔ `max_width_px`
- `cross_axis_count` ↔ `columns`
- `cross_aspect_ratio` ↔ `card_aspect_ratio`
- `border_radius` ↔ `corner_radius`
- `elevation` ↔ `card_depth`
- `fixed_grid_view_count` ↔ `limit`
- `cross_axis_spacing` ↔ legacy `item_gap`

Do not overwrite an explicitly supplied canonical field with a stale alias. A derived alias may differ only where the contract explicitly documents a unit conversion (for example width fraction to percentage).

## Adding a property

1. Add the key to the correct `DesignerComponentCatalog.propertyGroups` group.
2. Bind the Flutter control to that exact key through `_change(key, value)`; do not keep a widget-local value that is not copied back into `DesignerComponent.properties`.
3. If an old field name must remain supported, add the mapping in the single component update/serialization path and document the unit/precedence rule.
4. Render from `component.properties` in `_componentVisual`. The editing canvas must call the full renderer, not `mediaOnly: true`.
5. Confirm `toPublishedSection()` preserves false, zero, empty strings, empty lists, and nested maps intentionally.
6. Confirm WordPress `sanitize_config()` and `clean_value()` preserve the field and return it in `published_config`.
7. The generic publish parity gate must detect a missing or changed value. Do not silently allow a new key by adding it to a “skip” list.
8. Add a unit test with a non-default value and a second assertion for a false/zero value.

## Adding a component family/layout

1. Register the layout and role in `DesignerComponentCatalog.layoutsByGroup` and `roleByLayout`.
2. Define default component properties and map its role in `DesignerComponent.toPublishedSection()`.
3. Implement the preview in `_componentVisual` using `DesignerLayoutSpec` for dimensions and spacing.
4. Implement the same role in the storefront renderer in `main.dart`.
5. Ensure WordPress `component_catalog()` accepts the role and `sanitize_config()` retains every authored field.
6. Test preview, serialization, publish read-back, and final storefront output for the role.

## Required regression tests

- Full canvas preview: title, description, countdown, background, child labels, card chrome, padding and margin are visible when enabled.
- All property groups and all catalogued keys appear in the published flat section.
- False booleans and zero dimensions survive; no truthy fallback may overwrite them.
- Layout aliases match their canonical source values.
- Children retain array order, attachment ID, URL, title, active state and link destination.
- Banner, Category, Product and Ads Sliders preserve their selected Designer roles.
- A WordPress read-back mismatch blocks the success state and keeps the local recoverable draft.

Run `flutter analyze`, `flutter test`, and the Android release build before merging. A green serializer unit test does not replace a two-way WordPress publish/read-back staging test.
