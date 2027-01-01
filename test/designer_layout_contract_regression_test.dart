import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_layout_contract.dart';

void main() {
  test('Designer and published layout keep margin, padding and dimensions exact', () {
    final spec = DesignerLayoutSpec.fromMap({
      'margin_top': 3,
      'margin_right': 7,
      'margin_bottom': 11,
      'margin_left': 13,
      'padding_top': 17,
      'padding_right': 19,
      'padding_bottom': 23,
      'padding_left': 29,
      'height': 211,
      'width': 0.82,
      'max_cross_axis_extent': 287,
      'main_axis_spacing': 9,
      'cross_axis_spacing': 15,
      'horizontal_spacing': 8,
      'border_radius': 21,
      'cross_axis_count': 3,
      'cross_aspect_ratio': 1.35,
      'elevation': 4,
      'fixed_grid_view_count': 7,
    });

    expect(spec.margin.top, 3);
    expect(spec.margin.right, 15);
    expect(spec.margin.bottom, 11);
    expect(spec.margin.left, 21);
    expect(spec.padding.top, 17);
    expect(spec.padding.right, 19);
    expect(spec.padding.bottom, 23);
    expect(spec.padding.left, 29);
    expect(spec.height, 211);
    expect(spec.widthFactor, 0.82);
    expect(spec.maxCrossAxisExtent, 287);
    expect(spec.mainAxisSpacing, 9);
    expect(spec.crossAxisSpacing, 15);
    expect(spec.horizontalSpacing, 8);
    expect(spec.margin.left, 21);
    expect(spec.margin.right, 15);
    expect(spec.borderRadius, 21);
    expect(spec.crossAxisCount, 3);
    expect(spec.crossAspectRatio, 1.35);
    expect(spec.elevation, 4);
    expect(spec.fixedGridViewCount, 7);

    final aliases = spec.canonicalAliases();
    expect(aliases['height'], aliases['height_px']);
    expect(aliases['width'], 0.82);
    expect(aliases['width_pct'], 82.0);
    expect(aliases['main_axis_spacing'], 9);
    expect(aliases['cross_axis_spacing'], 15);
    expect(aliases['item_gap'], 15);
    expect(aliases['horizontal_spacing'], 8);
    expect(aliases['border_radius'], aliases['corner_radius']);
    expect(aliases['cross_axis_count'], aliases['columns']);
  });
  test('Banner Grid card size depends on Child Aspect Ratio, not media Height/Width', () {
    final cardHeight = designerBannerGridCardExtent(
      availableWidth: 338,
      crossAxisCount: 2,
      crossAxisSpacing: 10,
      aspectRatio: 1,
    );
    expect(cardHeight, 164);
    expect(designerBannerGridCardExtent(
      availableWidth: 338,
      crossAxisCount: 2,
      crossAxisSpacing: 10,
      aspectRatio: 2,
    ), 82);

    // Height changes only the inner media height and is capped by the card.
    expect(designerBannerGridChildExtent(90, cardHeight), 90);
    expect(designerBannerGridChildExtent(150, cardHeight), 150);
    expect(designerBannerGridChildExtent(400, cardHeight), cardHeight);

    // Width changes only the inner media width, independent of media Height.
    final full = designerBannerGridChildWidth(
      availableWidth: 164,
      mediaHeight: 90,
      aspectRatio: 1,
      widthFactor: 1,
      maxCrossAxisExtent: 320,
    );
    final narrow = designerBannerGridChildWidth(
      availableWidth: 164,
      mediaHeight: 160,
      aspectRatio: 2,
      widthFactor: .72,
      maxCrossAxisExtent: 320,
    );
    expect(full, 164);
    expect(narrow, closeTo(118.08, 0.001));
    // The fixed card height calculation does not change when either media field changes.
    expect(designerBannerGridCardExtent(
      availableWidth: 338,
      crossAxisCount: 2,
      crossAxisSpacing: 10,
      aspectRatio: 1,
    ), cardHeight);
  });

  test('Banner Grid media width obeys max cross axis extent without changing card size', () {
    expect(designerBannerGridChildWidth(
      availableWidth: 320,
      mediaHeight: 180,
      aspectRatio: 1,
      widthFactor: 1,
      maxCrossAxisExtent: 140,
    ), 140);
    expect(designerBannerGridCardExtent(
      availableWidth: 320,
      crossAxisCount: 2,
      crossAxisSpacing: 8,
      aspectRatio: 1,
    ), 156);
  });

  test('normalized root layout values override stale nested legacy properties', () {
    final spec = DesignerLayoutSpec.fromMap({
      'height': 240,
      'max_cross_axis_extent': 420,
      'width': 1.0,
      'properties': {
        'height': 120,
        'max_cross_axis_extent': 220,
        'width': 0.6,
      },
    });
    expect(spec.height, 240);
    expect(spec.maxCrossAxisExtent, 420);
    expect(spec.widthFactor, 1.0);
  });

  test('Product page section alignment supports center, full-width and side placement', () {
    expect(designerSectionAlignment('center').x, 0);
    expect(designerSectionAlignment('center').y, 0);
    expect(designerSectionAlignment('left').x, -1);
    expect(designerSectionAlignment('right').x, 1);
    expect(designerSectionAlignment('stretch').x, 0);

    final spec = DesignerLayoutSpec.fromMap({
      'width': 1.0,
      'max_cross_axis_extent': 600,
      'margin_left': 10,
      'margin_right': 10,
    });
    final available = 360.0 - spec.margin.horizontal;
    expect(spec.childWidthFor(available, fallbackMaxCrossAxisExtent: 600), 340);
  });

  test('full-width media sections default to zero horizontal inset', () {
    final spec = DesignerLayoutSpec.fromMap({'width': 1.0});
    expect(spec.widthFactor, 1.0);
    expect(spec.padding.left, 0);
    expect(spec.padding.right, 0);
    expect(spec.padding.top, 12);
    expect(spec.padding.bottom, 12);
    expect(spec.childWidthFor(360), 360);
    final aliases = spec.canonicalAliases();
    expect(aliases['width_pct'], 100.0);
  });

}
