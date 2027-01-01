import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lottie/lottie.dart';

import 'customer_account_page.dart';
import 'designer_banner_carousel.dart';
import 'designer_banner_media.dart';
import 'ads_slider_component.dart';
import 'designer_layout_contract.dart';
import 'designer_component_catalog.dart';
import 'designer_countdown.dart';
import 'designer_navigation_bar.dart';
import 'designer_floating_action.dart';
import 'designer_app_bar.dart';

import 'ark_app_config.dart';
import 'ark_tenant_scope.dart';
const Map<String, dynamic> _defaultOrderConfirmationConfig = <String, dynamic>{
  'enabled': true,
  'design': 'premium',
  'animation_type': 'lottie',
  'animation_url': '',
  'animation_attachment_id': 0,
  'animation_tenant_id': '',
  'animation_repeat': true,
  'animation_height': 190,
  'title': 'Order placed successfully!',
  'description': 'Thank you! Your order has been sent to the store.',
  'show_title': true,
  'show_description': true,
  'show_order_id': true,
  'show_amount': true,
  'show_payment_status': true,
  'show_order_status': true,
  'show_payment_method': true,
  'show_customer_name': true,
  'show_order_date': true,
  'show_items': true,
  'show_shipping_address': true,
  'show_recommended_products': true,
  'background_color': '#F5F7FB',
  'surface_color': '#FFFFFF',
  'primary_color': '#51408F',
  'accent_color': '#16A05A',
  'text_color': '#202733',
  'muted_color': '#727985',
};

/// Recursively removes a deleted custom-page key from all persisted Designer
/// surfaces. Link targets are redirected to Home so menu/FAB/child controls do
/// not retain dead native destinations after the page is deleted.
dynamic cleanDeletedDesignerPageReferences(dynamic value, String pageKey) {
  if (value is List) {
    return value
        .map((entry) => cleanDeletedDesignerPageReferences(entry, pageKey))
        .toList();
  }
  if (value is! Map) return value;
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = entry.key.toString();
    final nested = entry.value;
    if (key == 'visible_pages') {
      if (nested is Map) {
        final visibility = Map<String, dynamic>.from(nested);
        visibility.remove(pageKey);
        result[key] = visibility;
        continue;
      }
      if (nested is List) {
        result[key] = nested.where((item) => item.toString() != pageKey).toList();
        continue;
      }
    }
    if (key == 'link_value' || key == 'target_page' || key == 'destination') {
      final target = (nested ?? '').toString();
      if (target == pageKey) {
        result[key] = 'home';
        continue;
      }
      if (target == 'page:$pageKey') {
        result[key] = 'page:home';
        continue;
      }
    }
    result[key] = cleanDeletedDesignerPageReferences(nested, pageKey);
  }
  return result;
}

/// Shared tenant-owned destinations for page links and navigation actions.
const List<String> _builtInDesignerPages = <String>[
  'Home', 'Search', 'Categories', 'Wishlist', 'Product', 'Account',
];

List<Map<String, dynamic>> designerPageDestinations(Map<String, dynamic> config) {
  final result = <Map<String, dynamic>>[
    {'key':'home','title':'Home','built_in':true},
    {'key':'search','title':'Search','built_in':true},
    {'key':'categories','title':'Categories','built_in':true},
    {'key':'wishlist','title':'Wishlist','built_in':true},
    {'key':'product','title':'Product','built_in':true},
    {'key':'account','title':'Account','built_in':true},
    {'key':'cart','title':'Cart','built_in':true},
    {'key':'orders','title':'Orders','built_in':true},
    {'key':'notifications','title':'Notifications','built_in':true},
  ];
  final rawPages = config['pages'];
  if (rawPages is Map) {
    final custom = rawPages.entries
        .where((entry) => entry.key.toString().startsWith('custom_') &&
            entry.value is Map && entry.value['enabled'] != false)
        .toList()
      ..sort((a, b) {
        final left = a.value is Map ? (a.value['position_index'] as num?)?.toInt() ?? 999999 : 999999;
        final right = b.value is Map ? (b.value['position_index'] as num?)?.toInt() ?? 999999 : 999999;
        return left.compareTo(right);
      });
    for (final entry in custom) {
      final key = entry.key.toString();
      final value = entry.value as Map;
      result.add({'key':key,'title':(value['title'] ?? key).toString(),'built_in':false});
    }
  }
  return result;
}

Map<String, dynamic> resolveDesignerSectionProperties(Map<String, dynamic> section) {
  final nested = section['properties'] is Map
      ? Map<String, dynamic>.from(section['properties'] as Map)
      : <String, dynamic>{};
  // WordPress returns normalized root fields and may retain a nested legacy
  // properties map. The normalized root is canonical; nested values only fill
  // fields that are absent at the root.
  return <String, dynamic>{...nested, ...section}..remove('properties');
}

String resolveDesignerComponentRole(Map<String, dynamic> section, String page) {
  final normalized = resolveDesignerSectionProperties(section);
  final storedType = (normalized['type'] ?? '').toString().toLowerCase();
  var requestedRole = (normalized['designer_component_type'] ?? '').toString().toLowerCase();
  if (requestedRole == 'product_slider') requestedRole = 'product_carousel';
  if (requestedRole == 'product_specs') requestedRole = 'product_attributes';
  if (requestedRole.startsWith('banner_') ||
      requestedRole.startsWith('category_') ||
      DesignerComponentCatalog.isProductCollectionRole(requestedRole)) {
    return requestedRole;
  }
  // Native Product detail roles need a product context and must not leak into
  // Home/Search collection rails through stale legacy metadata.
  if (page == 'Product' && DesignerComponentCatalog.isNativeProductRole(requestedRole)) {
    return requestedRole;
  }
  return storedType.isNotEmpty ? storedType : requestedRole;
}


String decodeDesignerHtmlEntities(String value) {
  return value.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos|nbsp|rsquo|lsquo|ldquo|rdquo|ndash|mdash);', caseSensitive: false),
    (match) {
      final entity = (match.group(1) ?? '').toLowerCase();
      const named = <String, String>{
        'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'",
        'nbsp': ' ', 'rsquo': '’', 'lsquo': '‘', 'ldquo': '“',
        'rdquo': '”', 'ndash': '–', 'mdash': '—',
      };
      if (named.containsKey(entity)) return named[entity]!;
      final hexadecimal = entity.startsWith('#x');
      final digits = entity.substring(hexadecimal ? 2 : 1);
      final codePoint = int.tryParse(digits, radix: hexadecimal ? 16 : 10);
      if (codePoint == null || codePoint < 0 || codePoint > 0x10FFFF) {
        return match.group(0) ?? '';
      }
      return String.fromCharCode(codePoint);
    },
  );
}

// Decode the tenant-scoped local Designer snapshot used to recover edits when
// WordPress rejects a draft/publish round-trip. Keep explicit false values intact.
Map<String, dynamic>? decodeDesignerDraftSnapshot(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['pages'] is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  } catch (_) {
    return null;
  }
}


/// Compare a Save Draft response with the exact Designer snapshot sent to
/// WordPress. A successful HTTP response alone is not enough: sanitizers can
/// silently drop explicit OFF values or component layout properties.
bool _designerJsonValuesEqual(dynamic before, dynamic after) {
  if (before is num && after is num) {
    return (before.toDouble() - after.toDouble()).abs() < 0.01;
  }
  if (before is List && after is List) {
    if (before.length != after.length) return false;
    for (var index = 0; index < before.length; index++) {
      if (!_designerJsonValuesEqual(before[index], after[index])) return false;
    }
    return true;
  }
  if (before is Map && after is Map) {
    if (before.length != after.length) return false;
    for (final entry in before.entries) {
      if (!after.containsKey(entry.key) ||
          !_designerJsonValuesEqual(entry.value, after[entry.key])) {
        return false;
      }
    }
    return true;
  }
  return before == after;
}

/// Verify the complete component round-trip, not only a short list of
/// visibility flags. This catches dropped dimensions, alignment, colors,
/// typography, per-side spacing, style values, IDs and child/media data.
String? validateDesignerDraftReadback(
  Map<String, dynamic> requestedConfig,
  Map<String, dynamic> savedConfig,
) {
  final requestedPages = requestedConfig['pages'] is Map
      ? Map<String, dynamic>.from(requestedConfig['pages'] as Map)
      : <String, dynamic>{};
  final savedPages = savedConfig['pages'] is Map
      ? Map<String, dynamic>.from(savedConfig['pages'] as Map)
      : <String, dynamic>{};

  for (final pageEntry in requestedPages.entries) {
    final requestedPage = pageEntry.value;
    if (requestedPage is! Map) continue;
    final requestedSections = requestedPage['sections'] is List
        ? (requestedPage['sections'] as List).whereType<Map>().toList()
        : <Map>[];
    final savedPage = savedPages[pageEntry.key];
    if (savedPage is! Map || savedPage['sections'] is! List) {
      if (requestedSections.isNotEmpty) {
        return 'WordPress did not return the saved components for page "${pageEntry.key}".';
      }
      continue;
    }
    final savedSections = (savedPage['sections'] as List)
        .whereType<Map>().toList();
    final savedById = <String, Map<String, dynamic>>{};
    for (final raw in savedSections) {
      final section = Map<String, dynamic>.from(raw);
      final id = (section['id'] ?? '').toString();
      if (id.isNotEmpty) savedById[id] = section;
    }

    final requestedIds = requestedSections
        .map((section) => (section['id'] ?? '').toString())
        .where((id) => id.isNotEmpty).toSet();
    if (requestedIds.length != requestedSections.length) {
      return 'The Designer sent duplicate or empty component IDs on page "${pageEntry.key}".';
    }
    if (savedById.length != savedSections.length) {
      return 'WordPress returned duplicate or empty component IDs on page "${pageEntry.key}".';
    }
    final savedIds = savedById.keys.toSet();
    for (final id in requestedIds) {
      if (!savedIds.contains(id)) {
        return 'WordPress did not preserve component "$id" on page "${pageEntry.key}" while saving the configuration.';
      }
    }
    final extraIds = savedIds.difference(requestedIds);
    if (extraIds.isNotEmpty || savedById.length != requestedIds.length ||
        savedSections.length != requestedSections.length) {
      return 'WordPress returned a different component list for page "${pageEntry.key}".';
    }

    for (final raw in requestedSections) {
      final requested = Map<String, dynamic>.from(raw);
      final id = (requested['id'] ?? '').toString();
      final saved = savedById[id];
      if (saved == null) continue;
      final requestedProperties = requested['properties'] is Map
          ? Map<String, dynamic>.from(requested['properties'] as Map)
          : <String, dynamic>{};
      final savedProperties = saved['properties'] is Map
          ? Map<String, dynamic>.from(saved['properties'] as Map)
          : <String, dynamic>{};
      final beforeValues = <String, dynamic>{...requestedProperties, ...requested}
        ..remove('properties');
      final afterValues = <String, dynamic>{...savedProperties, ...saved}
        ..remove('properties');

      // WooCommerce's legacy "type" is deliberately normalized by the
      // WordPress sanitizer (for example banner_slider -> ark_live_slider).
      // The stable designer_component_type and layout_variant are checked
      // below as ordinary properties and must not change.
      beforeValues.remove('type');
      for (final entry in beforeValues.entries) {
        final key = entry.key;
        if (!afterValues.containsKey(key)) {
          return 'WordPress dropped "$key" for component "${requested['title'] ?? id}" on page "${pageEntry.key}" while saving the configuration.';
        }
        if (!_designerJsonValuesEqual(entry.value, afterValues[key])) {
          return 'WordPress changed "$key" for component "${requested['title'] ?? id}" on page "${pageEntry.key}" while saving the configuration.';
        }
      }
    }
  }

  if (requestedConfig.containsKey('order_confirmation')) {
    final requestedOrder = requestedConfig['order_confirmation'];
    final savedOrder = savedConfig['order_confirmation'];
    if (requestedOrder is! Map || savedOrder is! Map ||
        !_designerJsonValuesEqual(requestedOrder, savedOrder)) {
      return 'WordPress did not preserve the Order Confirmation settings. Check the active ARK App Designer and Native API Bridge versions.';
    }
  }

  return null;
}

// Resolve Product-page component roles from their stable JSON identity rather
// than relying only on display/layout labels (which can vary across versions).
bool isNativeProductDesignerRole(Map<String, dynamic> properties) {
  const roles = <String>{
    'product_gallery', 'product_details', 'product_description',
    'product_attributes', 'product_title', 'product_price',
    'product_delivery', 'product_specs', 'product_reviews',
    'product_offers', 'product_recommended',
  };
  return roles.contains((properties['designer_component_type'] ?? '').toString().toLowerCase());
}

String resolveNativeProductPreviewLayout(
  Map<String, dynamic> properties,
  String fallbackLayout,
) {
  switch ((properties['designer_component_type'] ?? '').toString().toLowerCase()) {
    case 'product_gallery': return 'gallery';
    case 'product_description': return 'description';
    case 'product_attributes':
    case 'product_specs': return 'attributes';
    case 'product_delivery': return 'delivery';
    case 'product_reviews': return 'reviews';
    case 'product_offers': return 'offers';
    case 'product_recommended': return 'recommended';
    case 'product_title': return 'title';
    case 'product_price': return 'price';
    case 'product_details': return 'details';
    default: return fallbackLayout;
  }
}

// A fast second tap must never push another component editor route.
bool shouldOpenDesignerComponentEditor(bool editorAlreadyOpen) => !editorAlreadyOpen;

// Match the dark, purple-accented native Designer reference supplied by the user.
const _designerPurple = Color(0xFF7650B8);
const _designerBackground = Color(0xFFF7F7FA);
const _designerSurface = Color(0xFFFFFFFF);
const _designerText = Color(0xFF24212B);
const _designerField = Color(0xFFF1EFF5);
const _designerMuted = Color(0xFF77717F);
const _designerBorder = Color(0xFFE4E0EA);

Alignment _designerBackgroundAlignment(dynamic value) {
  switch ((value ?? 'center').toString().toLowerCase()) {
    case 'top_left': return Alignment.topLeft;
    case 'top_center': return Alignment.topCenter;
    case 'top_right': return Alignment.topRight;
    case 'center_left': return Alignment.centerLeft;
    case 'center_right': return Alignment.centerRight;
    case 'bottom_left': return Alignment.bottomLeft;
    case 'bottom_center': return Alignment.bottomCenter;
    case 'bottom_right': return Alignment.bottomRight;
    default: return Alignment.center;
  }
}
BoxFit _designerBackgroundFit(dynamic value) {
  switch ((value ?? 'cover').toString().toLowerCase()) {
    case 'contain': return BoxFit.contain;
    case 'fill': return BoxFit.fill;
    case 'fit_width': return BoxFit.fitWidth;
    case 'fit_height': return BoxFit.fitHeight;
    default: return BoxFit.cover;
  }
}
String _friendlyDesignerError(Object error) {
  final raw = error.toString().replaceFirst(RegExp(r'^(Exception|StateError):\s*'), '').trim();
  final message = raw.toLowerCase();
  if (message.contains('socketexception') || message.contains('failed host lookup') || message.contains('no route to host')) return 'Cannot connect to ${Uri.parse(ArkAppConfig.storeUrl).host}. Check your internet and hosting connection.';
  if (message.contains('timeout') || message.contains('timed out')) return 'The server took too long to respond. Please try again.';
  if (message.contains('401') || message.contains('unauthorized')) return 'Designer session expired. Sign in again with the WordPress administrator account.';
  if (message.contains('403') || message.contains('forbidden')) return 'This WordPress account does not have permission to use Designer or upload media.';
  if (message.contains('404') || message.contains('405') || message.contains('no route was found')) return 'Designer API route not found. Confirm ARK Native Commerce Bridge 2.2.4 or newer is active.';
  if (message.contains('413') || message.contains('15 mb')) return 'Image is too large. Choose an image smaller than 15 MB.';
  return raw.isEmpty ? 'Something went wrong. Please try again.' : raw;
}
TextStyle _designerFontStyle(String family, TextStyle base) {
  try {
    return GoogleFonts.getFont(family, textStyle: base);
  } catch (_) {
    return base.copyWith(fontFamily: family);
  }
}

/// Restores published Home components when a legacy native draft contains
/// only a banner. The edited banner replaces the matching live banner, while
/// category and product sections remain visible in Designer.
List<Map<String, dynamic>> restoreLegacyHomeSections(
  List<dynamic> draftSections,
  List<dynamic> publishedSections,
) {
  final draft = draftSections.whereType<Map>()
      .map((value) => Map<String, dynamic>.from(value)).toList();
  final published = publishedSections.whereType<Map>()
      .map((value) => Map<String, dynamic>.from(value)).toList();
  final bannerOnlyDraft = draft.isNotEmpty &&
      draft.length <= 2 &&
      draft.every((section) {
        final type = (section['designer_component_type'] ??
            section['type'] ?? '').toString().toLowerCase();
        return type.startsWith('banner') || type == 'ark_live_slider';
      });
  if (!bannerOnlyDraft || published.length <= draft.length) return draft;

  final merged = List<Map<String, dynamic>>.from(published);
  for (final edited in draft) {
    final id = (edited['id'] ?? '').toString();
    var index = id.isEmpty ? -1 : merged.indexWhere(
      (section) => (section['id'] ?? '').toString() == id,
    );

    // A non-matching component ID normally means this is a new component.
    // Only an old one-component draft with exactly one same-type published
    // candidate is safe to interpret as a legacy edit.
    if (index < 0 && draft.length == 1) {
      final editedType = (edited['designer_component_type'] ??
          edited['type'] ?? '').toString().toLowerCase();
      final candidates = merged.asMap().entries.where((entry) {
        final existingType = (entry.value['designer_component_type'] ??
            entry.value['type'] ?? '').toString().toLowerCase();
        if (editedType.startsWith('banner')) {
          return existingType.startsWith('banner') || existingType == 'ark_live_slider';
        }
        return editedType == existingType;
      }).toList();
      if (candidates.length == 1) index = candidates.single.key;
    }

    if (index >= 0) {
      merged[index] = edited;
    } else {
      // Never overwrite another existing component merely because the types
      // match. New IDs are appended and preserve all other published sections.
      merged.add(edited);
    }
  }
  return merged;
}

double productCardPreviewHeight(Map<String, dynamic> properties, double fallbackImageHeight) {
  final imageHeight = (properties['product_image_height'] as num?)?.toDouble() ?? fallbackImageHeight;
  final image = properties['show_product_image'] != false
      ? imageHeight.clamp(72, 360).toDouble()
      : 0.0;
  final title = properties['show_product_title'] == false ? 0.0 : 39.0;
  final price = properties['show_product_price'] == false ? 0.0 : 28.0;
  final discount = properties['show_product_discount'] == false ? 0.0 : 22.0;
  final cart = properties['show_add_to_cart'] == false ? 0.0 : 44.0;
  final spacing = (title > 0 ? 8.0 : 0.0) +
      (price > 0 ? 5.0 : 0.0) +
      (discount > 0 ? 4.0 : 0.0) +
      (cart > 0 ? 6.0 : 0.0);
  return image + title + price + discount + cart + spacing;
}

class DesignerComponent {
  DesignerComponent({
    required this.id,
    required this.type,
    required this.title,
    required this.layout,
    Map<String, dynamic>? properties,
    this.enabled = true,
  }) : properties = properties ?? <String, dynamic>{};

  final String id;
  final String type;
  String title;
  String layout;
  bool enabled;
  final Map<String, dynamic> properties;

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'title': title,
    'layout': layout,
    'enabled': enabled,
    'properties': properties,
  };

  Map<String, dynamic> toPublishedSection() {
    final values = Map<String, dynamic>.from(properties);
    // Resolve all Dimension aliases once, then emit one canonical value for
    // every legacy key consumed by the WordPress sanitizer and older APKs.
    // This prevents Designer Preview / Published Home from reading different
    // values when a component contains both canonical and compatibility keys.
    final layoutSpec = DesignerLayoutSpec.fromMap(values);
    values.addAll(layoutSpec.canonicalAliases());
    const integerLayoutKeys = <String>[
      'padding_top', 'padding_bottom', 'padding_left', 'padding_right',
      'margin_top', 'margin_bottom', 'margin_left', 'margin_right',
      'title_bottom_spacing',
    ];
    for (final key in integerLayoutKeys) {
      final value = values[key];
      if (value is num) values[key] = value.round();
    }
    final prefix = type.toLowerCase();
    final variant = layout.toLowerCase()
        .replaceFirst('$prefix ', '')
        .replaceAll(' ', '_');
    var designerType = (values['designer_component_type'] ?? '${prefix}_${variant}').toString();
    var storedType = designerType;
    var storedVariant = variant;

    // Keep the native Designer selection aligned with the exact component
    // names and layout keys accepted by ARK App Designer's publish sanitizer.
    if (type == 'Banner') {
      designerType = 'banner_${variant}';
      storedType = designerType; // WordPress converts it to ark_live_slider.
    } else if (type == 'Category') {
      designerType = 'category_${variant}';
      storedType = 'category_grid';
      storedVariant = variant;
    } else if (type == 'More' && (values['designer_component_type'] ?? '') == 'ads_slider') {
      designerType = 'ads_slider';
      storedType = 'ads_slider';
      storedVariant = 'slider';
    } else if (type == 'Product') {
      final roleValue = (values['designer_component_type'] ?? '').toString().toLowerCase();
      final normalizedRole = roleValue == 'product_slider'
          ? 'product_carousel'
          : roleValue == 'product_specs'
              ? 'product_attributes'
              : roleValue;
      const collectionTypes = <String>{
        'product_grid', 'product_carousel', 'product_list', 'product_scroll',
      };
      const nativeRoles = <String>{
        'product_gallery', 'product_details', 'product_description',
        'product_attributes', 'product_title', 'product_price',
        'product_delivery', 'product_reviews', 'product_offers',
        'product_recommended',
      };
      if (collectionTypes.contains(normalizedRole)) {
        designerType = normalizedRole;
        storedType = normalizedRole;
        storedVariant = switch (normalizedRole) {
          'product_carousel' => 'slider',
          'product_list' => 'list',
          'product_scroll' => 'scroll',
          _ => 'grid',
        };
      } else if (nativeRoles.contains(normalizedRole)) {
        designerType = normalizedRole;
        storedType = normalizedRole;
        storedVariant = normalizedRole.replaceFirst('product_', '');
      } else if (variant == 'details' ||
          (values['product_detail_component'] == true &&
              !const ['gallery', 'description', 'attributes'].contains(variant))) {
        designerType = 'product_details';
        storedType = 'product_details';
        storedVariant = 'details';
      } else {
        designerType = DesignerComponentCatalog.roleForLayout(layout);
        if (!collectionTypes.contains(designerType) && !nativeRoles.contains(designerType)) {
          designerType = 'product_grid';
        }
        storedType = designerType;
        storedVariant = switch (designerType) {
          'product_carousel' => 'slider',
          'product_list' => 'list',
          'product_scroll' => 'scroll',
          'product_gallery' => 'gallery',
          'product_details' => 'details',
          'product_description' => 'description',
          'product_attributes' => 'attributes',
          _ => 'grid',
        };
      }
    } else {
      storedType = (values['original_section_type'] ?? values['type'] ?? designerType).toString();
    }

    final width = layoutSpec.widthFactor;
    final showAllCategories = values['show_all_categories'] == true;
    final rawSource = (values['source'] ?? 'latest').toString();
    // `new_arrival` is a first-class WordPress/native filter. Keep it distinct
    // from `latest`; only the historical `on_sale` input is normalized to `sale`.
    final publishedSource = switch (rawSource) {
      'on_sale' => 'sale',
      _ => rawSource,
    };
    final sourceId = (values['source_id'] as num?)?.toInt() ??
        (type == 'Category'
            ? (values['parent_category_id'] as num?)?.toInt()
            : rawSource == 'tag'
                ? (values['tag_id'] as num?)?.toInt()
                : (values['category_id'] as num?)?.toInt()) ?? 0;

    final children = values['children'] is List
        ? (values['children'] as List).whereType<Map>().map((rawChild) {
            final child = Map<String, dynamic>.from(rawChild);
            final kind = (child['type'] ?? 'image').toString().toLowerCase();
            final nestedMedia = child['media'] ?? child['attachment'] ?? child['image'];
            final mediaMap = nestedMedia is Map
                ? Map<String, dynamic>.from(nestedMedia)
                : <String, dynamic>{};
            final rawId = child['attachment_id'] ??
                child['media_id'] ??
                mediaMap['attachment_id'] ??
                mediaMap['media_id'] ??
                mediaMap['id'] ??
                child['id'];
            final attachmentId = rawId is num
                ? rawId.toInt()
                : int.tryParse((rawId ?? '').toString()) ?? 0;
            dynamic rawImage = child['media_url'] ??
                child['video_url'] ??
                child['image_url'] ??
                child['source_url'] ??
                child['url'] ??
                child['src'] ??
                mediaMap['media_url'] ??
                mediaMap['video_url'] ??
                mediaMap['image_url'] ??
                mediaMap['source_url'] ??
                mediaMap['url'] ??
                mediaMap['src'] ??
                (nestedMedia is String ? nestedMedia : '');
            if (rawImage is Map) {
              rawImage = rawImage['media_url'] ??
                  rawImage['video_url'] ??
                  rawImage['image_url'] ??
                  rawImage['source_url'] ??
                  rawImage['url'] ??
                  rawImage['src'] ??
                  '';
            }
            final imageUrl = rawImage.toString().trim();
            final supported = kind == 'image' || kind == 'video';
            if (!supported || (attachmentId < 1 && imageUrl.isEmpty)) return null;
            return <String, dynamic>{
              ...child,
              'type': kind,
              'media_type': kind,
              'attachment_id': attachmentId,
              // WordPress SQL slider persistence expects image_url for images;
              // video children keep video_url/media_url and source_url separately.
              'image_url': kind == 'image' ? imageUrl : '',
              'video_url': kind == 'video' ? imageUrl : '',
              'media_url': imageUrl,
              'source_url': imageUrl,
              'title': (child['title'] ?? '').toString().trim(),
              'active': child['active'] != false,
            };
          }).whereType<Map<String, dynamic>>().toList()
        : <dynamic>[];

    return <String, dynamic>{
      ...values,
      'id': id,
      'type': storedType,
      'designer_component_type': designerType,
      'layout_variant': storedVariant,
      'title': title.trim(),
      'visible': enabled && values['visible'] != false,
      'section_background': values['background_color'] ?? values['section_background'] ?? '#00000000',
      'text_color': values['text_color'] ?? values['title_color'] ?? '#24212B',
      ...layoutSpec.canonicalAliases(),
      'width': width,
      'width_pct': width * 100,
      'limit': type == 'Category' && showAllCategories
          ? 100
          : (values['fixed_grid_view_count'] ?? values['limit'] ?? 8),
      'show_arrows': values['control'] == false ? false : (values['arrows'] ?? values['show_arrows'] ?? false),
      'show_dots': values['control'] == false ? false : (values['dots'] ?? values['show_dots'] ?? true),
      'pause_on_interaction': values['pause'] ?? values['pause_on_interaction'] ?? true,
      'transition': values['fade'] == true ? 'fade' : (values['transition'] ?? 'slide'),
      if (type == 'Product' && DesignerComponentCatalog.isProductCollectionRole(designerType))
        'card_width': ((values['card_width'] ?? values['view_fraction'] ?? .46) as num)
            .toDouble().clamp(.32, .82)
      else
        'card_width': values['view_fraction'] ?? values['card_width'] ?? .9,
      'interval_ms': values['interval_ms'] ??
          ((((values['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round()),
      'category_id': type == 'Category'
          ? (showAllCategories ? 0 : (values['parent_category_id'] ?? values['category_id'] ?? 0))
          : (publishedSource == 'category' ? sourceId : (values['category_id'] ?? 0)),
      'category_layout': type == 'Category' ? storedVariant : (values['category_layout'] ?? ''),
      'tag_id': publishedSource == 'tag' ? sourceId : (values['tag_id'] ?? 0),
      'source': publishedSource,
      'source_id': sourceId,
      // Publish the same effective values consumed by the native Home renderer.
      // Keep every visibility toggle explicit (including false) at the section root.
      'show_product_image': values['show_product_image'] != false,
      'show_product_title': values['show_product_title'] != false,
      'show_product_price': values['show_product_price'] != false,
      'show_product_discount': values['show_product_discount'] != false,
      'show_wishlist': values['show_wishlist'] != false,
      'show_share': values['show_share'] != false,
      'show_add_to_cart': values['show_add_to_cart'] != false,
      'show_buy_now': values['show_buy_now'] != false,
      'show_title': values['show_title'] != false,
      'show_price': values['show_price'] != false,
      'show_sale_price': values['show_sale_price'] != false,
      'show_regular_price': values['show_regular_price'] != false,
      'show_discount': values['show_discount'] != false,
      'show_description': values['show_description'] != false,
      'show_description_images': values['show_description_images'] != false,
      'show_sku': values['show_sku'] != false,
      'show_weight': values['show_weight'] != false,
      'show_vendor': values['show_vendor'] != false,
      'show_category': values['show_category'] != false,
      'show_gst': values['show_gst'] != false,
      'show_stock': values['show_stock'] != false,
      'show_attributes': values['show_attributes'] != false,
      'show_gallery': values['show_gallery'] != false,
      'gallery_autoplay': values['gallery_autoplay'] != false,
      'auto_slide': (values['auto_slide'] ?? values['gallery_autoplay']) != false,
      'auto_slide_interval_ms': values['auto_slide_interval_ms'] ??
          ((((values['gallery_interval_seconds'] as num?)?.toDouble() ?? 3) * 1000).round()),
      'children': children,
    };
  }

  factory DesignerComponent.fromJson(Map<String, dynamic> json) => DesignerComponent(
    id: (json['id'] ?? DateTime.now().microsecondsSinceEpoch).toString(),
    type: (json['type'] ?? 'banner').toString(),
    title: (json['title'] ?? 'New component').toString(),
    layout: (json['layout'] ?? 'Grid').toString(),
    enabled: json['enabled'] != false,
    properties: json['properties'] is Map
      ? Map<String, dynamic>.from(json['properties'] as Map)
      : <String, dynamic>{},
  );
}

class GlowHitDesignerPage extends StatefulWidget {
  const GlowHitDesignerPage({super.key, required this.token, this.loadRemoteConfig = true});
  final String token;
  final bool loadRemoteConfig;

  @override
  State<GlowHitDesignerPage> createState() => _GlowHitDesignerPageState();
}

class _GlowHitDesignerPageState extends State<GlowHitDesignerPage> {
  static String get _storageKey => ArkTenantScope.key('designer_draft_v1');
  // A server-rejected publish must not cause _loadDraft to discard the local edits.
  static String get _pendingSyncKey => ArkTenantScope.key('designer_pending_server_sync_v1');
  static const _builtInPages = _builtInDesignerPages;
  final List<String> _customPages = <String>[];
  List<String> get _pages => <String>[..._builtInPages, ..._customPages];
  static const _layoutTypes = DesignerComponentCatalog.layoutsByGroup;
  static const _defaultComponents = <String, List<Map<String, dynamic>>>{
    'Home': [
      {'type': 'Banner', 'title': 'Main promotional banner', 'layout': 'Banner Slider'},
      {'type': 'Category', 'title': 'Shop by category', 'layout': 'Category Grid'},
      {'type': 'Product', 'title': 'Featured products', 'layout': 'Product Grid'},
      {'type': 'Product', 'title': 'Best sellers', 'layout': 'Product Slider'},
    ],
    'Search': [],
    'Wishlist': [],
    'Product': [
      {'type': 'Product', 'title': 'Product image gallery', 'layout': 'Product Gallery'},
      {'type': 'Product', 'title': 'Product title and pricing', 'layout': 'Product Details'},
      {'type': 'Product', 'title': 'Product description', 'layout': 'Product Description'},
      {'type': 'Product', 'title': 'Product specifications', 'layout': 'Product Attributes'},
    ],
    'Categories': [
      {'type': 'Category', 'title': 'All categories', 'layout': 'Category Grid'},
      {'type': 'Product', 'title': 'Category products', 'layout': 'Product Grid'},
    ],
    'Account': [
      {'type': 'Banner', 'title': 'Account welcome card', 'layout': 'Banner List'},
    ],
  };

  String selectedPage = 'Home';
  String? selectedId;
  bool loading = true;
  bool saving = false;
  bool publishing = false;
  List<Map<String, dynamic>> previewProducts = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> previewCategories = <Map<String, dynamic>>[];
  Map<String, dynamic> previewProductMetadata = <String, dynamic>{};
  bool previewCatalogLoading = false;
  String? previewCatalogError;
  String? error;
  Map<String, List<DesignerComponent>> pages = {};
  Map<String, dynamic> templates = {};
  Map<String, dynamic> wordpressConfig = <String, dynamic>{};
  DesignerNavigationConfig navigationConfig = DesignerNavigationConfig();
  DesignerAppBarConfig appBarConfig = DesignerAppBarConfig();
  Map<String, dynamic> floatingActions = <String, dynamic>{};
  final Map<int, Offset> _componentPointerDown = <int, Offset>{};
  late final TextEditingController _titleController = TextEditingController();
  late final TextEditingController _descriptionController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadDraft();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  String _id() => DateTime.now().microsecondsSinceEpoch.toString();

  Map<String, dynamic> _currentOrderConfirmationConfig() {
    final raw = wordpressConfig['order_confirmation'];
    return <String, dynamic>{
      ..._defaultOrderConfirmationConfig,
      if (raw is Map) ...Map<String, dynamic>.from(raw),
    };
  }

  String _wordpressPageKey(String page) {
    if (_builtInPages.contains(page)) {
      return switch (page) {
        'Home' => 'home',
        'Search' => 'search',
        'Categories' => 'categories',
        'Wishlist' => 'wishlist',
        'Product' => 'product',
        'Account' => 'account',
        _ => page.toLowerCase(),
      };
    }
    final configured = wordpressConfig['pages'];
    if (configured is Map) {
      for (final entry in configured.entries) {
        if (entry.key.toString().startsWith('custom_') &&
            entry.value is Map &&
            (entry.value['title'] ?? '').toString() == page) {
          return entry.key.toString();
        }
      }
    }
    return page.toLowerCase();
  }

  Future<void> _addCustomPage() async {
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add New Page'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: titleController, autofocus: true,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Page title', hintText: 'e.g. Offers, About us, Support')),
          const SizedBox(height: 10),
          TextField(controller: descriptionController, maxLines: 2,
            decoration: const InputDecoration(labelText: 'Description')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel')),
          FilledButton(onPressed: () {
            final value = titleController.text.trim();
            if (value.isNotEmpty) Navigator.pop(dialogContext, value);
          }, child: const Text('Create page')),
        ],
      ),
    );
    final description = descriptionController.text.trim();
    titleController.dispose();
    descriptionController.dispose();
    if (!mounted || title == null || title.trim().isEmpty) return;
    final configPages = Map<String, dynamic>.from(
      wordpressConfig['pages'] is Map ? wordpressConfig['pages'] as Map : const {},
    );
    final normalized = title.trim().toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    // Keep the WordPress custom_<slug> contract valid for Hindi and other
    // non-Latin titles too; the title remains the user-visible label.
    final slug = normalized.isEmpty
        ? 'page_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}'
        : normalized.substring(0, normalized.length.clamp(1, 32));
    var pageKey = 'custom_$slug';
    var suffix = 2;
    while (configPages.containsKey(pageKey)) {
      pageKey = 'custom_${slug}_${suffix++}';
    }
    final pageTitle = title.trim();
    final defaultHeading = wordpressConfig['default_heading'] is Map
        ? Map<String, dynamic>.from(wordpressConfig['default_heading'] as Map)
        : <String, dynamic>{};
    final heading = jsonDecode(jsonEncode(defaultHeading)) as Map<String, dynamic>;
    // Custom pages are stored in the page registry and are not built-in App
    // Bar visibility keys. Adding custom_<slug> here makes WordPress's
    // built-in visible_pages sanitizer remove it and reject an otherwise valid
    // publish read-back. Keep this list limited to built-in navigation keys.
    heading['position_index'] = -1;
    configPages[pageKey] = <String, dynamic>{
      'title': pageTitle,
      'custom_page': true,
      'description': description,
      'heading_settings': heading,
      'theme': <String, dynamic>{},
      'app_bar': <String, dynamic>{},
      'floating_actions': <String, dynamic>{},
      'actions': <dynamic>[],
      'background_image_url': '',
      'background_video_url': '',
      'sections': <dynamic>[],
    };
    setState(() {
      wordpressConfig['pages'] = configPages;
      _customPages.add(pageTitle);
      pages[pageTitle] = <DesignerComponent>[];
      selectedPage = pageTitle;
      selectedId = null;
    });
    await _persist();
  }

  String? _customPageKeyForTitle(String title) {
    final raw = wordpressConfig['pages'];
    if (raw is! Map) return null;
    for (final entry in raw.entries) {
      if (entry.key.toString().startsWith('custom_') && entry.value is Map &&
          (entry.value['title'] ?? '').toString() == title) return entry.key.toString();
    }
    return null;
  }

  Future<void> _duplicateCustomPage(String title) async {
    final sourceKey = _customPageKeyForTitle(title);
    if (sourceKey == null) return;
    final configPages = Map<String, dynamic>.from(wordpressConfig['pages'] as Map);
    final source = jsonDecode(jsonEncode(configPages[sourceKey])) as Map<String, dynamic>;
    final copyTitle = '$title (Copy)';
    final slug = 'copy_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
    final copyKey = 'custom_$slug';
    source['title'] = copyTitle;
    source['custom_page'] = true;
    source['sections'] = (source['sections'] is List ? source['sections'] as List : const [])
        .map((section) {
          if (section is! Map) return section;
          final cloned = Map<String, dynamic>.from(section);
          cloned['id'] = _id();
          return cloned;
        }).toList();
    configPages[copyKey] = source;
    final sourceComponents = pages[title] ?? <DesignerComponent>[];
    setState(() {
      wordpressConfig['pages'] = configPages;
      _customPages.add(copyTitle);
      pages[copyTitle] = sourceComponents.map((component) => DesignerComponent(
        id: _id(), type: component.type, title: component.title,
        layout: component.layout,
        properties: jsonDecode(jsonEncode(component.properties)) as Map<String, dynamic>,
        enabled: component.enabled,
      )).toList();
      selectedPage = copyTitle;
      selectedId = null;
    });
    await _persist();
  }

  Future<void> _deleteCustomPage(String title) async {
    final pageKey = _customPageKeyForTitle(title);
    if (pageKey == null) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Delete page?'),
      content: Text('Delete "$title" and its components? Existing links to this page will need updating.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    final currentPages = wordpressConfig['pages'] is Map
        ? Map<String, dynamic>.from(wordpressConfig['pages'] as Map)
        : <String, dynamic>{};
    currentPages.remove(pageKey);
    final configPages = cleanDeletedDesignerPageReferences(currentPages, pageKey) as Map<String, dynamic>;

    // Clean every persisted destination surface in one pass. A deleted page
    // must not remain in App Bar visibility, menu actions, Navigation Bar,
    // FABs, child-card links, or another page's heading settings.
    final nextAppBar = cleanDeletedDesignerPageReferences(appBarConfig.toJson(), pageKey)
        as Map<String, dynamic>;
    final nextNavigation = cleanDeletedDesignerPageReferences(navigationConfig.toJson(), pageKey)
        as Map<String, dynamic>;
    final nextFloating = cleanDeletedDesignerPageReferences(floatingActions, pageKey)
        as Map<String, dynamic>;

    setState(() {
      wordpressConfig['pages'] = configPages;
      wordpressConfig['app_bar'] = nextAppBar;
      wordpressConfig['navigation_bar'] = nextNavigation;
      wordpressConfig['floating_actions'] = nextFloating;
      appBarConfig = DesignerAppBarConfig(json: nextAppBar);
      navigationConfig = DesignerNavigationConfig.fromJson(nextNavigation);
      floatingActions = nextFloating;
      _customPages.remove(title);
      pages.remove(title);
      if (selectedPage == title) {
        selectedPage = 'Home';
        selectedId = pages['Home']?.firstOrNull?.id;
      }
    });
    await _persist();
  }

  Future<void> _renameCustomPage(String title) async {
    final pageKey = _customPageKeyForTitle(title);
    if (pageKey == null) return;
    final existing = wordpressConfig['pages'] is Map
        ? (wordpressConfig['pages'] as Map)[pageKey]
        : null;
    final descriptionValue = existing is Map
        ? (existing['description'] ?? '').toString()
        : '';
    final titleController = TextEditingController(text: title);
    final descriptionController = TextEditingController(text: descriptionValue);
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Edit page details'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: titleController, autofocus: true, maxLength: 40,
          decoration: const InputDecoration(labelText: 'Page title')),
        const SizedBox(height: 12),
        TextField(controller: descriptionController, maxLines: 3, maxLength: 180,
          decoration: const InputDecoration(labelText: 'Description')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          if (titleController.text.trim().isNotEmpty) Navigator.pop(ctx, true);
        }, child: const Text('Save')),
      ],
    ));
    final nextTitle = titleController.text.trim();
    final nextDescription = descriptionController.text.trim();
    titleController.dispose();
    descriptionController.dispose();
    if (accepted != true || nextTitle.isEmpty || !mounted) return;
    final configPages = Map<String, dynamic>.from(wordpressConfig['pages'] as Map);
    final metadata = Map<String, dynamic>.from(configPages[pageKey] as Map);
    metadata['title'] = nextTitle;
    metadata['description'] = nextDescription;
    configPages[pageKey] = metadata;
    setState(() {
      wordpressConfig['pages'] = configPages;
      final index = _customPages.indexOf(title);
      if (index >= 0) _customPages[index] = nextTitle;
      if (pages.containsKey(title)) pages[nextTitle] = pages.remove(title)!;
      if (selectedPage == title) selectedPage = nextTitle;
    });
    await _persist();
  }

  Future<void> _reorderCustomPages(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex--;
    setState(() {
      final item = _customPages.removeAt(oldIndex);
      _customPages.insert(newIndex, item);
    });
    final configPages = Map<String, dynamic>.from(wordpressConfig['pages'] as Map? ?? {});
    for (var index = 0; index < _customPages.length; index++) {
      final key = _customPageKeyForTitle(_customPages[index]);
      if (key != null && configPages[key] is Map) {
        final metadata = Map<String, dynamic>.from(configPages[key] as Map);
        metadata['position_index'] = index;
        configPages[key] = metadata;
      }
    }
    wordpressConfig['pages'] = configPages;
    await _persist();
  }

  Future<void> _manageCustomPages() async {
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(height: MediaQuery.of(sheetContext).size.height * .72,
          child: Column(children: [
            const ListTile(title: Text('Manage custom pages', style: TextStyle(fontWeight: FontWeight.w800))),
            Expanded(child: ReorderableListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onReorder: (oldIndex, newIndex) {
                Navigator.pop(sheetContext);
                _reorderCustomPages(oldIndex, newIndex);
              },
              children: [
                for (final title in _customPages)
                  ListTile(
                    key: ValueKey(_customPageKeyForTitle(title) ?? title),
                    title: Text(title), subtitle: const Text('Page settings · App Bar · Navigation · Floating Button'),
                    leading: const Icon(Icons.drag_handle),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Page settings and actions',
                      onSelected: (action) {
                        Navigator.pop(sheetContext);
                        final key = _customPageKeyForTitle(title);
                        switch (action) {
                          case 'edit':
                            _renameCustomPage(title);
                            break;
                          case 'app_bar':
                            if (key != null) _openAppBarBuilder(pageKey: key);
                            break;
                          case 'navigation':
                            if (key != null) _openNavigationBar(pageKey: key);
                            break;
                          case 'floating':
                            _openFloatingActionPages();
                            break;
                          case 'duplicate':
                            _duplicateCustomPage(title);
                            break;
                          case 'delete':
                            _deleteCustomPage(title);
                            break;
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit title & description')),
                        PopupMenuItem(value: 'app_bar', child: Text('App Bar settings')),
                        PopupMenuItem(value: 'navigation', child: Text('Navigation settings')),
                        PopupMenuItem(value: 'floating', child: Text('Floating Button settings')),
                        PopupMenuItem(value: 'duplicate', child: Text('Duplicate page')),
                        PopupMenuItem(value: 'delete', child: Text('Delete page')),
                      ],
                    ),
                    onTap: () { Navigator.pop(sheetContext); _selectPage(title); },
                  ),
              ],
            )),
            Padding(padding: const EdgeInsets.all(12), child: FilledButton.icon(
              onPressed: () { Navigator.pop(sheetContext); _addCustomPage(); },
              icon: const Icon(Icons.add), label: const Text('Add New Page +'),
            )),
          ]),
        ),
      ),
    );
  }

  Future<DesignerComponent> _fromWordPressSection(Map<String, dynamic> section, {required String page}) async {
    final normalized = resolveDesignerSectionProperties(section);
    // Keep legacy WooCommerce collection blocks distinct from native Product Page roles.
    // In particular Search's "Recommended Stores" is a product_carousel, not a
    // Product Page product_recommended block, even if an old config contains a stale role.
    var rawType = resolveDesignerComponentRole(normalized, page);
    // Repair older published Product pages where a shared legacy flag caused
    // Gallery, Description and Attributes to be saved as Product Details.
    if (rawType == 'product_details') {
      final title = (normalized['title'] ?? '').toString().toLowerCase();
      if (title.contains('gallery') || title.contains('product image')) {
        rawType = 'product_gallery';
      } else if (title.contains('description')) {
        rawType = 'product_description';
      } else if (title.contains('specification') || title.contains('attribute')) {
        rawType = 'product_attributes';
      }
    }
    String type = 'Other';
    String layout = 'Existing section';
    if (rawType.startsWith('banner') || rawType == 'ark_live_slider') {
      type = 'Banner';
      layout = switch (rawType) {
        'banner_grid' => 'Banner Grid',
        'banner_list' => 'Banner List',
        'banner_scroll' => 'Banner Scroll',
        _ => 'Banner Slider',
      };
    } else if (rawType.startsWith('category')) {
      type = 'Category';
      layout = switch (rawType) {
        'category_list' => 'Category List',
        'category_list_tile' => 'Category List Tile',
        'category_slider' => 'Category Slider',
        'category_scroll' => 'Category Scroll',
        _ => 'Category Grid',
      };
    } else if (rawType == 'ads_slider') {
      type = 'More';
      layout = 'Ads Sliders';
    } else if (rawType.startsWith('product')) {
      type = 'Product';
      layout = switch (rawType) {
        'product_gallery' => 'Product Gallery',
        'product_details' => 'Product Details',
        'product_description' => 'Product Description',
        'product_attributes' => 'Product Attributes',
        'product_recommended' => 'Product Recommended',
        'product_title' => 'Product Title',
        'product_price' => 'Product Price',
        'product_delivery' => 'Product Delivery',
        'product_reviews' => 'Product Reviews',
        'product_offers' => 'Product Offers',
        'product_scroll' => 'Product Scroll',
        'product_list' => 'Product List',
        'product_carousel' || 'product_slider' => 'Product Slider',
        _ => 'Product Grid',
      };
    }

    final properties = Map<String, dynamic>.from(normalized);
    if (type == 'Other') properties['original_section_type'] = rawType;
    properties['background_color'] = normalized['section_background'] ?? normalized['background_color'] ?? '#FFFFFF';
    properties['title_color'] = normalized['text_color'] ?? normalized['title_color'] ?? '#241D33';
    properties['height'] = normalized['height_px'] ?? normalized['height'] ?? 180;
    properties['width'] = (normalized['width'] as num?)?.toDouble() ??
        (((normalized['width_pct'] as num?)?.toDouble() ?? 100) / 100);
    properties['max_cross_axis_extent'] = normalized['max_width_px'] ?? normalized['max_cross_axis_extent'] ?? (page == 'Product' ? 600 : 300);
    properties['main_axis_spacing'] = normalized['main_axis_spacing'] ?? normalized['item_gap'] ?? 10;
    properties['cross_axis_spacing'] = normalized['cross_axis_spacing'] ?? normalized['item_gap'] ?? 10;
    properties['border_radius'] = normalized['corner_radius'] ?? 16;
    properties['cross_axis_count'] = normalized['columns'] ?? 2;
    properties['cross_aspect_ratio'] = normalized['card_aspect_ratio'] ?? 1;
    properties['elevation'] = normalized['card_depth'] ?? 1;
    properties['fixed_grid_view_count'] = normalized['limit'] ?? 12;
    if (page == 'Product') {
      properties.putIfAbsent('alignment', () => 'center');
      properties.putIfAbsent('max_width_px', () => properties['max_cross_axis_extent']);
      properties.putIfAbsent('width_pct', () => 100.0);
    }
    properties['parent_category_id'] = normalized['category_id'] ?? normalized['parent_category_id'] ?? 0;
    properties['show_all_categories'] = (normalized['limit'] as num?)?.toInt() == 100;
    properties['arrows'] = normalized['show_arrows'] ?? false;
    properties['dots'] = normalized['show_dots'] ?? false;
    properties['control'] = normalized['control'] ?? true;
    properties['autoplay'] = normalized['autoplay'] ?? true;
    properties['autoplay_seconds'] = ((normalized['interval_ms'] as num?)?.toDouble() ?? 4000) / 1000;
    properties['fade'] = (normalized['transition'] ?? '') == 'fade';
    properties['view_fraction'] = normalized['card_width'] ?? 1;
    properties['pause'] = normalized['pause_on_interaction'] ?? true;
    properties['horizontal'] = normalized['horizontal'] ?? true;
    properties['link'] = normalized['tap_url'] ?? '';
    properties['image_url'] = normalized['image_url'] ?? normalized['background_image_url'] ?? '';
    properties['source'] = normalized['source'] ?? 'featured';
    properties['source_id'] = normalized['source_id'] ?? normalized['category_id'] ?? normalized['tag_id'] ?? 0;
    properties['title_font_size'] = normalized['title_font_size'] ?? 18;
    properties['title_font_weight'] = normalized['title_font_weight'] ?? 'bold';
    properties['title_text_align'] = normalized['title_text_align'] ?? 'left';
    properties['title_max_lines'] = normalized['title_max_lines'] ?? 2;
    properties['countdown_enabled'] = normalized['countdown_enabled'] ?? false;
    properties['countdown_time'] = normalized['countdown_time'] ?? '';
    properties['children'] = normalized['children'] ?? normalized['slides'] ?? <dynamic>[];
    if (type == 'More' && layout == 'Ads Sliders') {
      properties['designer_component_type'] = 'ads_slider';
      properties['original_section_type'] = 'ads_slider';
      properties['ads_enabled'] = normalized['ads_enabled'] ?? true;
      properties['show_trending_items'] = normalized['show_trending_items'] == true;
      properties['trending_source'] = normalized['trending_source'] ?? 'best_selling';
      properties['trending_limit'] = normalized['trending_limit'] ?? 4;
      properties['promo_autoplay'] = normalized['promo_autoplay'] != false;
      properties['use_campaign_speed'] = normalized['use_campaign_speed'] != false;
      properties['promo_interval_ms'] = normalized['promo_interval_ms'] ?? 3500;
      properties['promo_card_height'] = normalized['promo_card_height'] ?? 144;
      properties['promo_card_width'] = normalized['promo_card_width'] ?? 380;
      properties['promo_image_size'] = normalized['promo_image_size'] ?? 104;
      properties['show_product_image'] = normalized['show_product_image'] ?? true;
      properties['show_product_price'] = normalized['show_product_price'] ?? true;
      properties['show_custom_products'] = normalized['show_custom_products'] == true;
      properties['custom_product_ids'] = normalized['custom_product_ids'] ?? <int>[];
      properties['include_random_products'] = normalized['include_random_products'] == true;
      properties['random_product_count'] = normalized['random_product_count'] ?? 4;
    }

    if (type == 'Product') {
      final role = layout.toLowerCase();
      if (role == 'product gallery') {
        properties.remove('product_detail_component');
        properties['designer_component_type'] = 'product_gallery';
        properties['layout_variant'] = 'gallery';
        properties.putIfAbsent('show_gallery', () => true);
        properties.putIfAbsent('gallery_height', () => 360);
        properties.putIfAbsent('gallery_fit', () => 'contain');
        properties.putIfAbsent('show_dots', () => true);
        properties.putIfAbsent('show_image_count', () => true);
        properties.putIfAbsent('allow_zoom', () => true);
        properties.putIfAbsent('gallery_autoplay', () => false);
      } else if (role == 'product details') {
        properties['product_detail_component'] = true;
        properties['designer_component_type'] = 'product_details';
        properties['layout_variant'] = 'details';
        for (final entry in <String, dynamic>{
          'show_title': true, 'show_price': true, 'show_sale_price': true,
          'show_regular_price': true, 'show_discount': true,
          'show_wishlist': true, 'show_share': true,
          'show_add_to_cart': true, 'show_buy_now': true,
        }.entries) { properties.putIfAbsent(entry.key, () => entry.value); }
      } else if (role == 'product description') {
        properties.remove('product_detail_component');
        properties['designer_component_type'] = 'product_description';
        properties['layout_variant'] = 'description';
        for (final entry in <String, dynamic>{
          'show_description': true, 'show_description_images': true,
          'description_font_size': 15, 'description_max_chars': 100,
          'read_more_label': 'Read more', 'read_less_label': 'Read less',
          'section_title': 'Product description',
        }.entries) { properties.putIfAbsent(entry.key, () => entry.value); }
      } else if (role == 'product attributes') {
        properties.remove('product_detail_component');
        properties['designer_component_type'] = 'product_attributes';
        properties['layout_variant'] = 'attributes';
        for (final entry in <String, dynamic>{
          'show_sku': true, 'show_weight': true, 'show_vendor': true,
          'show_category': true, 'show_gst': true, 'show_stock': true,
          'show_attributes': true, 'section_title': 'Product information',
        }.entries) { properties.putIfAbsent(entry.key, () => entry.value); }
      } else {
        properties.remove('product_detail_component');
        for (final entry in <String, dynamic>{
          'show_product_image': true, 'product_image_height': 190,
          'show_product_title': true, 'show_product_price': true,
          'show_product_discount': true, 'show_wishlist': true,
          'show_share': true, 'show_add_to_cart': true,
        }.entries) { properties.putIfAbsent(entry.key, () => entry.value); }
      }
    }

    final sliderKey = (section['slider_key'] ?? '').toString();
    final hasInlineChildren = properties['children'] is List &&
        (properties['children'] as List).isNotEmpty;
    if (sliderKey.isNotEmpty && !hasInlineChildren) {
      try {
        final uri = ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-designer/v1/sliders/$sliderKey'));
        final response = await http.get(uri).timeout(const Duration(seconds: 12));
        if (response.statusCode == 200) {
          final payload = jsonDecode(response.body);
          if (payload is Map && payload['slides'] is List) {
            properties['children'] = payload['slides'];
            final sliderSettings = payload['settings'] is Map
                ? Map<String, dynamic>.from(payload['settings'] as Map)
                : <String, dynamic>{};
            properties['slider_settings'] = sliderSettings;
            // Hydrate the SQL slider settings back into the exact Designer
            // fields consumed by the editor preview and toPublishedSection().
            // Keeping only a nested slider_settings map made controls appear
            // reset on the next Designer open even though SQL held the values.
            if (sliderSettings.containsKey('autoplay')) {
              properties['autoplay'] = sliderSettings['autoplay'] == true;
            }
            if (sliderSettings['interval_ms'] is num) {
              properties['interval_ms'] = (sliderSettings['interval_ms'] as num).toInt();
              properties['autoplay_seconds'] = (sliderSettings['interval_ms'] as num).toDouble() / 1000;
            }
            final transition = (sliderSettings['transition'] ?? '').toString();
            if (transition.isNotEmpty) {
              properties['transition'] = transition;
              properties['fade'] = transition == 'fade';
            }
            if (sliderSettings.containsKey('pause_on_interaction')) {
              properties['pause_on_interaction'] = sliderSettings['pause_on_interaction'] == true;
              properties['pause'] = sliderSettings['pause_on_interaction'] == true;
            }
            if (sliderSettings.containsKey('show_arrows')) {
              properties['show_arrows'] = sliderSettings['show_arrows'] == true;
              properties['arrows'] = sliderSettings['show_arrows'] == true;
            }
            final pagination = (sliderSettings['pagination'] ?? '').toString();
            if (pagination.isNotEmpty) {
              properties['show_dots'] = pagination == 'dots';
              properties['dots'] = pagination == 'dots';
            }
            if (sliderSettings['card_width'] is num) {
              properties['card_width'] = (sliderSettings['card_width'] as num).toDouble();
              properties['view_fraction'] = (sliderSettings['card_width'] as num).toDouble();
            }
            if (sliderSettings['height_px'] is num) {
              properties['height_px'] = (sliderSettings['height_px'] as num).toDouble();
              properties['height'] = (sliderSettings['height_px'] as num).toDouble();
            }
            if (sliderSettings['image_fit'] != null) {
              properties['image_fit'] = sliderSettings['image_fit'];
              properties['fit'] = sliderSettings['image_fit'];
            }
            if (sliderSettings['slide_gap'] is num) {
              properties['slide_gap'] = (sliderSettings['slide_gap'] as num).toInt();
            }
          }
        }
      } catch (_) {
        // Keep the last saved section data visible when the SQL slider endpoint is offline.
      }
    }

    return DesignerComponent(
      id: (section['id'] ?? _id()).toString(),
      type: type,
      title: (normalized['title'] ?? 'New component').toString(),
      layout: layout,
      enabled: section['visible'] != false,
      properties: properties,
    );
  }

  void _restoreLocalDesignerDraft(Map<String, dynamic> decoded) {
    final rawPages = Map<String, dynamic>.from(decoded['pages'] as Map);
    pages = rawPages.map((key, value) => MapEntry(
      key,
      (value is List ? value : const <dynamic>[])
          .whereType<Map>()
          .map((item) => DesignerComponent.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    ));
    if (decoded['templates'] is Map) {
      templates = Map<String, dynamic>.from(decoded['templates'] as Map);
    }
    navigationConfig = DesignerNavigationConfig.fromJson(decoded['navigation_bar']);
    appBarConfig = DesignerAppBarConfig(
      json: decoded['app_bar'] is Map
          ? Map<String, dynamic>.from(decoded['app_bar'] as Map)
          : const {},
    );
    floatingActions = decoded['floating_actions'] is Map
        ? Map<String, dynamic>.from(decoded['floating_actions'] as Map)
        : <String, dynamic>{};
    if (decoded['order_confirmation'] is Map) {
      wordpressConfig['order_confirmation'] = <String, dynamic>{
        ..._defaultOrderConfirmationConfig,
        ...Map<String, dynamic>.from(decoded['order_confirmation'] as Map),
      };
    }
  }

  Future<void> _loadDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final pendingLocalSync = prefs.getBool(_pendingSyncKey) == true;
    final localDraft = decodeDesignerDraftSnapshot(prefs.getString(_storageKey));
    var loadedRemote = false;
    if (widget.loadRemoteConfig) {
      try {
        final remote = await ArkCustomerApi(widget.token).request('designer/config');
        if (remote is Map && remote['pages'] is Map) {
          final remotePages = Map<String, dynamic>.from(remote['pages'] as Map);
          final publishedPages = remote['published_pages'] is Map
              ? Map<String, dynamic>.from(remote['published_pages'] as Map)
              : <String, dynamic>{};
          final effectivePages = Map<String, dynamic>.from(remotePages);
          final draftHome = remotePages['home'] is Map
              ? Map<String, dynamic>.from(remotePages['home'] as Map)
              : <String, dynamic>{};
          final publishedHome = publishedPages['home'] is Map
              ? Map<String, dynamic>.from(publishedPages['home'] as Map)
              : <String, dynamic>{};
          final draftHomeSections = draftHome['sections'] is List
              ? List<dynamic>.from(draftHome['sections'] as List)
              : <dynamic>[];
          final publishedHomeSections = publishedHome['sections'] is List
              ? List<dynamic>.from(publishedHome['sections'] as List)
              : <dynamic>[];
          final restoredHomeSections = remote['native_editor_snapshot'] == true
              ? draftHomeSections
              : restoreLegacyHomeSections(draftHomeSections, publishedHomeSections);
          if (restoredHomeSections.length > draftHomeSections.length) {
            effectivePages['home'] = <String, dynamic>{
              ...publishedHome,
              ...draftHome,
              'sections': restoredHomeSections,
            };
          }
          // Product detail components are rendered on the native Product
          // Details route, not Home. Restore the published Product page when an
          // older Designer draft contains an empty Product sections array.
          final draftProduct = remotePages['product'] is Map
              ? Map<String, dynamic>.from(remotePages['product'] as Map)
              : <String, dynamic>{};
          final publishedProduct = publishedPages['product'] is Map
              ? Map<String, dynamic>.from(publishedPages['product'] as Map)
              : <String, dynamic>{};
          final draftProductSections = draftProduct['sections'] is List
              ? List<dynamic>.from(draftProduct['sections'] as List)
              : <dynamic>[];
          final publishedProductSections = publishedProduct['sections'] is List
              ? List<dynamic>.from(publishedProduct['sections'] as List)
              : <dynamic>[];
          if (draftProductSections.isEmpty && publishedProductSections.isNotEmpty) {
            effectivePages['product'] = <String, dynamic>{
              ...publishedProduct,
              ...draftProduct,
              'sections': publishedProductSections,
            };
          }
          final customPageEntries = effectivePages.entries.where((entry) =>
            entry.key.toString().startsWith('custom_') && entry.value is Map).toList();
          _customPages
            ..clear()
            ..addAll(customPageEntries.map((entry) =>
              ((entry.value as Map)['title'] ?? entry.key).toString()));
          for (final page in _pages) {
            final pageKey = _wordpressPageKey(page);
            final pageConfig = effectivePages[pageKey];
            var sections = pageConfig is Map && pageConfig['sections'] is List
                ? List<dynamic>.from(pageConfig['sections'] as List)
                : <dynamic>[];
            // Older WordPress documents often have no Product page document at
            // all. Seed the native Product page with editable starter sections
            // once; never repopulate a page intentionally cleared by a native
            // editor snapshot.
            if (page == 'Product' && sections.isEmpty) {
              sections = (_defaultComponents['Product'] ?? const <Map<String, dynamic>>[])
                  .map((item) => <String, dynamic>{
                    'id': _id(),
                    'type': 'product_grid',
                    'designer_component_type': 'product_${(item['layout'] as String).toLowerCase().replaceFirst('product ', '').replaceAll(' ', '_')}',
                    'layout_variant': (item['layout'] as String).toLowerCase().replaceFirst('product ', '').replaceAll(' ', '_'),
                    'title': item['title'],
                    'visible': true,
                    'properties': switch ((item['layout'] as String).toLowerCase()) {
                      'product gallery' => <String, dynamic>{
                        'show_gallery': true, 'gallery_autoplay': false,
                        'gallery_height': 360, 'gallery_fit': 'contain',
                        'show_dots': true, 'show_image_count': true, 'allow_zoom': true,
                      },
                      'product details' => <String, dynamic>{
                        'product_detail_component': true, 'show_title': true,
                        'show_price': true, 'show_sale_price': true,
                        'show_regular_price': true, 'show_discount': true,
                        'show_wishlist': true, 'show_share': true,
                        'show_add_to_cart': true, 'show_buy_now': true,
                      },
                      'product description' => <String, dynamic>{
                        'show_description': true, 'show_description_images': true,
                        'description_font_size': 15, 'description_max_chars': 100,
                        'read_more_label': 'Read more', 'read_less_label': 'Read less',
                      },
                      'product attributes' => <String, dynamic>{
                        'show_sku': true, 'show_weight': true, 'show_vendor': true,
                        'show_category': true, 'show_gst': true, 'show_stock': true,
                        'show_attributes': true,
                      },
                      _ => <String, dynamic>{},
                    },
                  }).toList();
            }
            wordpressConfig = Map<String, dynamic>.from(remote)
              ..remove('published_pages');
          navigationConfig = DesignerNavigationConfig.fromJson(remote['navigation_bar']);
          appBarConfig = DesignerAppBarConfig(json: remote['app_bar'] is Map ? Map<String, dynamic>.from(remote['app_bar'] as Map) : const {});
          floatingActions = remote['floating_actions'] is Map
              ? Map<String, dynamic>.from(remote['floating_actions'] as Map)
              : <String, dynamic>{};
            pages[page] = <DesignerComponent>[];
            for (final section in sections) {
              if (section is Map) {
                pages[page]!.add(await _fromWordPressSection(Map<String, dynamic>.from(section), page: page));
              }
            }
            if (pageKey.startsWith('custom_')) {
              final metadata = pageConfig is Map ? Map<String, dynamic>.from(pageConfig) : <String, dynamic>{};
              metadata['page_id'] = pageKey;
              metadata['sections'] = sections;
              wordpressConfig.putIfAbsent('pages', () => <String, dynamic>{});
              (wordpressConfig['pages'] as Map)[pageKey] = metadata;
            }
          }
          loadedRemote = true;
        }
      } catch (e) {
        error = 'WordPress connection is unavailable. Your local Designer draft is safe. ' + _friendlyDesignerError(e);
      }
    }

    // A pending local snapshot takes priority over an older server document.
    // The remote document above is still retained as wordpressConfig so the
    // next Save/Publish can merge against the current server baseline.
    if (pendingLocalSync && localDraft != null) {
      _restoreLocalDesignerDraft(localDraft);
      error = 'Unconfirmed local Designer changes restored. Publish again to sync with WordPress.';
    } else if (!loadedRemote && localDraft != null) {
      _restoreLocalDesignerDraft(localDraft);
    }

    for (final page in _pages) {
      pages.putIfAbsent(page, () => (_defaultComponents[page] ?? <Map<String, dynamic>>[]).map((item) =>
        DesignerComponent(
          id: _id(),
          type: item['type'] as String,
          title: item['title'] as String,
          layout: item['layout'] as String,
          properties: page == 'Product'
              ? switch ((item['layout'] as String).toLowerCase()) {
                  'product gallery' => <String, dynamic>{
                    'designer_component_type': 'product_gallery', 'layout_variant': 'gallery',
                    'show_gallery': true, 'gallery_autoplay': false,
                    'gallery_interval_seconds': 3, 'gallery_height': 360,
                    'gallery_fit': 'contain', 'show_dots': true,
                    'show_image_count': true, 'allow_zoom': true,
                  },
                  'product details' => <String, dynamic>{
                    'designer_component_type': 'product_details', 'layout_variant': 'details',
                    'product_detail_component': true, 'show_title': true,
                    'show_price': true, 'show_sale_price': true,
                    'show_regular_price': true, 'show_discount': true,
                    'title_font_size': 24, 'price_font_size': 27,
                    'show_wishlist': true, 'show_share': true,
                    'show_add_to_cart': true, 'show_buy_now': true,
                  },
                  'product description' => <String, dynamic>{
                    'designer_component_type': 'product_description', 'layout_variant': 'description',
                    'show_description': true, 'show_description_images': true,
                    'description_font_size': 15, 'description_max_chars': 100,
                    'read_more_label': 'Read more', 'read_less_label': 'Read less',
                    'section_title': 'Product description',
                  },
                  'product attributes' => <String, dynamic>{
                    'designer_component_type': 'product_attributes', 'layout_variant': 'attributes',
                    'show_sku': true, 'show_weight': true, 'show_vendor': true,
                    'show_category': true, 'show_gst': true, 'show_stock': true,
                    'show_attributes': true, 'section_title': 'Product information',
                  },
                  _ => <String, dynamic>{
                    'show_product_image': true, 'product_image_height': 190,
                    'show_product_title': true, 'show_product_price': true,
                    'show_product_discount': true, 'show_wishlist': true,
                    'show_share': true, 'show_add_to_cart': true,
                    'source': 'latest',
                  },
                }
              : item['type'] == 'Product'
                  ? <String, dynamic>{
                      'show_product_image': true, 'product_image_height': 190,
                      'show_product_title': true, 'show_product_price': true,
                      'show_product_discount': true, 'show_wishlist': true,
                      'show_share': true, 'show_add_to_cart': true, 'source': 'latest',
                    }
                  : <String, dynamic>{},
        )).toList());
    }
    if (pages[selectedPage]?.isNotEmpty == true) selectedId = pages[selectedPage]!.first.id;
    if (mounted) setState(() => loading = false);
    if (widget.loadRemoteConfig) {
      _loadPreviewCatalog();
    }
  }

  Future<void> _loadPreviewCatalog() async {
    if (previewCatalogLoading) return;
    if (mounted) setState(() { previewCatalogLoading = true; previewCatalogError = null; });
    try {
      // The product and category previews are independent resources. A
      // categories timeout must not discard already-fetched product previews.
      final results = await Future.wait([
        () async {
          try {
            final response = await http.get(
              ArkTenantScope.storeUri('wp-json/wc/store/v1/products', query: {'per_page':'40'}),
              headers: const {'Accept': 'application/json', 'Cache-Control': 'no-cache'},
            ).timeout(const Duration(seconds: 14));
            if (response.statusCode != 200) throw Exception('Products API returned HTTP ${response.statusCode}.');
            final decoded = jsonDecode(response.body);
            if (decoded is! List) throw Exception('Products API returned invalid JSON data.');
            return <String, dynamic>{
              'items': decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
              'error': '',
            };
          } catch (error) {
            return <String, dynamic>{'items': <Map<String, dynamic>>[], 'error': _friendlyDesignerError(error)};
          }
        }(),
        () async {
          try {
            final response = await http.get(
              ArkTenantScope.storeUri('wp-json/wc/store/v1/products/categories', query: {'per_page':'40','hide_empty':'true'}),
              headers: const {'Accept': 'application/json', 'Cache-Control': 'no-cache'},
            ).timeout(const Duration(seconds: 8));
            if (response.statusCode != 200) throw Exception('Categories API returned HTTP ${response.statusCode}.');
            final decoded = jsonDecode(response.body);
            if (decoded is! List) throw Exception('Categories API returned invalid JSON data.');
            return <String, dynamic>{
              'items': decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
              'error': '',
            };
          } catch (error) {
            return <String, dynamic>{'items': <Map<String, dynamic>>[], 'error': _friendlyDesignerError(error)};
          }
        }(),
      ]);
      if (!mounted) return;
      final parsedProducts = List<Map<String, dynamic>>.from(results[0]['items'] as List);
      final parsedCategories = List<Map<String, dynamic>>.from(results[1]['items'] as List);
      final productError = (results[0]['error'] ?? '').toString();
      final categoryError = (results[1]['error'] ?? '').toString();
      setState(() {
        previewProducts = parsedProducts;
        previewCategories = parsedCategories;
        previewProductMetadata = <String, dynamic>{};
        previewCatalogError = parsedProducts.isNotEmpty
            ? null
            : (productError.isNotEmpty ? productError : 'No WooCommerce product is available for preview.');
        if (parsedCategories.isEmpty && categoryError.isNotEmpty && parsedProducts.isNotEmpty) {
          previewCatalogError = null;
        }
      });
      if (parsedProducts.isNotEmpty) {
        final sampleId = int.tryParse((parsedProducts.first['id'] ?? '').toString()) ?? 0;
        if (sampleId > 0) {
          try {
            final metadataResponse = await http.get(
              ArkTenantScope.customerApiUri('product-data/$sampleId'),
              headers: const {'Accept': 'application/json', 'Cache-Control': 'no-cache'},
            ).timeout(const Duration(seconds: 15));
            if (metadataResponse.statusCode == 200) {
              final metadata = jsonDecode(metadataResponse.body);
              if (metadata is Map && mounted) {
                setState(() => previewProductMetadata = Map<String, dynamic>.from(metadata));
              }
            }
          } catch (_) {
            // Core Store API preview remains usable when optional metadata is unavailable.
          }
        }
      }
    } catch (e) {
      if (mounted) setState(() => previewCatalogError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => previewCatalogLoading = false);
    }
  }

  List<DesignerComponent> get currentComponents => pages[selectedPage] ?? <DesignerComponent>[];
  DesignerComponent? get selectedComponent {
    for (final component in currentComponents) {
      if (component.id == selectedId) return component;
    }
    return null;
  }

  Future<bool> _persist({bool publish = false}) async {
    if (saving || publishing) return false;
    setState(() { saving = !publish; publishing = publish; error = null; });
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      final localData = <String, dynamic>{
        'schema': 'ark-glowhit-designer/v1',
        'updated_at': now,
        'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
        'templates': templates,
        'navigation_bar': navigationConfig.toJson(),
        'app_bar': appBarConfig.toJson(),
        'floating_actions': floatingActions,
        'ads_sliders_settings': _currentAdsSlidersSettings(),
        'order_confirmation': _currentOrderConfirmationConfig(),
      };
      final localJson = const JsonEncoder.withIndent('  ').convert(localData);
      final publishedConfig = Map<String, dynamic>.from(wordpressConfig);
      final configPages = publishedConfig['pages'] is Map
          ? Map<String, dynamic>.from(publishedConfig['pages'] as Map)
          : <String, dynamic>{};
      for (final page in _pages) {
        final pageKey = _wordpressPageKey(page);
        final existing = configPages[pageKey] is Map
            ? Map<String, dynamic>.from(configPages[pageKey] as Map)
            : <String, dynamic>{'title': page};
        existing['title'] ??= page;
        existing['sections'] = (pages[page] ?? <DesignerComponent>[])
            .map((component) => component.toPublishedSection()).toList();
        configPages[pageKey] = existing;
      }
      publishedConfig['schema_version'] = 3;
      publishedConfig['updated_at'] = now;
      // Marks a complete native snapshot so an intentional deletion/reorder is
      // not later mistaken for a legacy partial draft and merged back.
      publishedConfig['native_editor_snapshot'] = true;
      publishedConfig['pages'] = configPages;
      publishedConfig['navigation_bar'] = navigationConfig.toJson();
      publishedConfig['app_bar'] = appBarConfig.toJson();
      publishedConfig['floating_actions'] = floatingActions;
      publishedConfig['ads_sliders_settings'] = _currentAdsSlidersSettings();
      publishedConfig['order_confirmation'] = _currentOrderConfirmationConfig();
      // Splash is a shared published setting, not merely a local preference.
      final splashPrefs = await SharedPreferences.getInstance();
      final splashRaw = splashPrefs.getString(ArkTenantScope.key('designer_splash_config'));
      if (splashRaw != null && splashRaw.isNotEmpty) {
        try {
          final splashLocal = Map<String, dynamic>.from(jsonDecode(splashRaw) as Map);
          publishedConfig['splash'] = {
            'enabled': (splashLocal['enabled'] ?? true) == true && (splashLocal['image_url'] ?? '').toString().trim().isNotEmpty,
            'image_url': splashLocal['image_url'] ?? '',
            'attachment_id': splashLocal['attachment_id'] ?? 0,
            'duration_ms': (((splashLocal['duration_seconds'] as num?)?.toInt() ?? 3).clamp(1, 15).toInt()) * 1000,
            'fit': splashLocal['fit'] ?? 'contain',
            'image_scale': splashLocal['image_scale'] ?? 1,
            'background': splashLocal['background_color'] ?? '#FFFFFF',
          };
        } catch (_) {
          throw Exception('Splash settings are invalid. Reopen App Settings and save them before publishing.');
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, localJson);
      // Set this before the network request. If WordPress rejects/changes any
      // field, the next Designer launch restores this exact local snapshot.
      await prefs.setBool(_pendingSyncKey, true);
      try {
        final response = await ArkCustomerApi(widget.token).request('designer/config', method: 'POST', body: {
          'config': publishedConfig,
          'status': publish ? 'published' : 'draft',
        });
        if (response is! Map || response['success'] != true) {
          throw Exception('WordPress did not confirm the Designer save.');
        }

        Map<String, dynamic> acceptedConfig = Map<String, dynamic>.from(publishedConfig);
        if (publish) {
          final serverValue = response['published_config'] ??
              response['config'] ??
              (response['data'] is Map ? (response['data'] as Map)['published_config'] : null);
          if (serverValue is! Map || serverValue['pages'] is! Map) {
            throw Exception(
              'WordPress saved the request but returned an incompatible response. '
              'The active ARK Native API Bridge publish endpoint must return the saved Home JSON. '
              'Check that only one ARK Native API Bridge is active and that version 2.2.6 is the active copy.',
            );
          }
          final serverConfig = Map<String, dynamic>.from(serverValue);
          final requestedAds = publishedConfig['ads_sliders_settings'];
          final savedAds = serverConfig['ads_sliders_settings'];
          if (requestedAds is Map) {
            if (savedAds is! Map) throw Exception('WordPress did not return Ads Sliders per-page settings.');
            final requestedPageSettings = requestedAds['pages'] is Map ? requestedAds['pages'] as Map : const {};
            final savedPageSettings = savedAds['pages'] is Map ? savedAds['pages'] as Map : const {};
            for (final entry in requestedPageSettings.entries) {
              final requestedPageConfig = entry.value is Map ? entry.value as Map : const {};
              final savedPageConfig = savedPageSettings[entry.key] is Map ? savedPageSettings[entry.key] as Map : const {};
              for (final field in ['enabled','campaign_ids','use_all_campaigns','include_trending','trending_source','trending_limit','show_custom_products','custom_product_ids','include_random_products','random_product_count']) {
                final fallback = switch (field) { 'enabled' => true, 'use_all_campaigns' => true, 'include_trending' => false, 'trending_source' => 'best_selling', 'trending_limit' => 4, 'show_custom_products' => false, 'include_random_products' => false, 'random_product_count' => 4, _ => const <int>[] };
                if (jsonEncode(requestedPageConfig[field] ?? fallback) != jsonEncode(savedPageConfig[field] ?? fallback)) {
                  throw Exception('WordPress changed Ads Sliders "$field" setting on page ${entry.key}.');
                }
              }
            }
          }
          final requestedPages = publishedConfig['pages'] is Map ? publishedConfig['pages'] as Map : const {};
          for (final page in requestedPages.entries) {
            final pageKey = page.key.toString();
            final pageValue = page.value;
            final requestedSections = pageValue is Map && pageValue['sections'] is List ? pageValue['sections'] as List : const [];
            final savedPageValue = serverConfig['pages'] is Map ? (serverConfig['pages'] as Map)[pageKey] : null;
            final savedSections = savedPageValue is Map && savedPageValue['sections'] is List ? savedPageValue['sections'] as List : const [];
            for (final requested in requestedSections.whereType<Map>().where((section) => section['designer_component_type'] == 'ads_slider')) {
              final id = (requested['id'] ?? '').toString();
              Map? saved;
              for (final candidate in savedSections.whereType<Map>()) {
                if ((candidate['id'] ?? '').toString() == id) { saved = candidate; break; }
              }
              if (saved == null || saved['designer_component_type'] != 'ads_slider' || jsonEncode(saved['campaign_ids'] ?? []) != jsonEncode(requested['campaign_ids'] ?? [])) {
                throw Exception('WordPress did not preserve Ads Sliders component settings on page '+pageKey+'. Check the active ARK App Designer sanitizer version.');
              }
            }
          }
          final roundTripMismatch = validateDesignerDraftReadback(publishedConfig, serverConfig);
          if (roundTripMismatch != null) {
            throw Exception('WordPress Publish JSON mismatch: $roundTripMismatch');
          }
          final serverPages = Map<String, dynamic>.from(serverConfig['pages'] as Map);
          final savedAppBar = serverConfig['app_bar'];
          if (savedAppBar is! Map) {
            throw Exception('WordPress did not return the saved App Bar configuration. Update ARK App Designer to version 1.17.8 or newer.');
          }
          final requestedAppBar = appBarConfig.toJson();
          final publishedAppBar = DesignerAppBarConfig(json: Map<String, dynamic>.from(savedAppBar)).toJson();
          for (final key in ['version','preset','enabled','background_color','foreground_color','background_image_url','background_image_id','background_mime_type','logo_url','menu_header_image_url','menu_header_image_id','menu_items','icon_color','address_text_color','extend_under_status_bar','status_bar_background','status_bar_icon_brightness','icon_size','horizontal_padding','left_padding','right_padding','height','spacing','radius','position','show_menu','show_logo','show_cart','show_voice_search','show_search','show_wishlist','show_refresh','show_location','search_placeholder','visible_pages','actions','menu_icon_family','menu_icon','cart_icon_family','cart_icon','voice_icon_family','voice_icon','search_icon_family','search_icon','wishlist_icon_family','wishlist_icon','refresh_icon_family','refresh_icon','location_icon_family','location_icon']) {
            if (jsonEncode(requestedAppBar[key]) != jsonEncode(publishedAppBar[key])) {
              throw Exception('WordPress changed App Bar "$key" during publish. Designer: ${requestedAppBar[key]}, WordPress: ${publishedAppBar[key]}.');
            }
          }
          final savedNavigation = serverConfig['navigation_bar'];
          if (savedNavigation is! Map || savedNavigation['items'] is! List) {
            throw Exception(
              'WordPress did not return the saved navigation_bar configuration. '
              'Update the ARK Native Commerce Bridge publish/read endpoint to preserve the navigation_bar JSON before publishing this feature.',
            );
          }
          final publishedNavigation = DesignerNavigationConfig.fromJson(savedNavigation);
          final navigationDifferences = navigationConfig.differencesFrom(publishedNavigation);
          if (navigationDifferences.isNotEmpty) {
            throw Exception(
              'WordPress did not preserve the Navigation Bar settings. '
              'Changed fields: ${navigationDifferences.join('; ')}. '
              'Update the active ARK Native Commerce Bridge so its publish and read endpoints save and return every navigation_bar field.',
            );
          }

          // Verify every component ID from the requested snapshot survived the
          // WordPress sanitizer before the UI displays a Publish-success toast.
          for (final page in _pages) {
            final pageKey = _wordpressPageKey(page);
            final requestedPage = configPages[pageKey];
            final savedPage = serverPages[pageKey];
            final requestedSections = requestedPage is Map && requestedPage['sections'] is List
                ? requestedPage['sections'] as List
                : const <dynamic>[];
            final savedSections = savedPage is Map && savedPage['sections'] is List
                ? savedPage['sections'] as List
                : const <dynamic>[];
            final savedIds = savedSections.whereType<Map>()
                .map((section) => (section['id'] ?? '').toString()).toSet();
            final missingIds = requestedSections.whereType<Map>()
                .map((section) => (section['id'] ?? '').toString())
                .where((id) => id.isNotEmpty && !savedIds.contains(id))
                .toList();
            if (missingIds.isNotEmpty) {
              throw Exception('WordPress dropped ' + missingIds.length.toString() +
                  ' component(s) from page "' + page + '" while publishing. Missing IDs: ' +
                  missingIds.join(', '));
            }
          }
          // WordPress sanitizes legacy Banner sections to ark_live_slider and
          // may preserve an older partial editor draft. Keep the exact public
          // server document, but restore its published Home sections into the
          // native editor snapshot when the editor draft is only a partial list.
          final publishedPages = serverConfig['pages'] is Map
              ? Map<String, dynamic>.from(serverConfig['pages'] as Map)
              : <String, dynamic>{};
          final publishedHome = publishedPages['home'] is Map
              ? Map<String, dynamic>.from(publishedPages['home'] as Map)
              : <String, dynamic>{};
          final publishedHomeSections = publishedHome['sections'] is List
              ? List<dynamic>.from(publishedHome['sections'] as List)
              : <dynamic>[];
          final currentHomeSections = configPages['home'] is Map &&
                  (configPages['home'] as Map)['sections'] is List
              ? List<dynamic>.from((configPages['home'] as Map)['sections'] as List)
              : <dynamic>[];
          if (publishedHomeSections.isEmpty && currentHomeSections.isNotEmpty) {
            throw Exception('WordPress published Home contains no sections although the editor submitted components. Check the Designer publish sanitizer.');
          }
          final publishedHomeIds = publishedHomeSections.whereType<Map>()
              .map((section) => (section['id'] ?? '').toString()).toSet();
          final submittedHomeIds = currentHomeSections.whereType<Map>()
              .map((section) => (section['id'] ?? '').toString()).toSet();
          if (submittedHomeIds.isNotEmpty &&
              !submittedHomeIds.every(publishedHomeIds.contains)) {
            throw Exception('WordPress published Home did not retain every submitted component ID.');
          }
          // Verify the layout/style values that must survive WordPress
          // sanitization. This prevents a green Publish result when the server
          // silently resets a component's dimensions or visual properties.
          // Every catalogued property is part of the publish read-back
          // contract. Keep explicit compatibility keys for older components too.
          final propertyKeys = <String>{
            ...DesignerComponentCatalog.allPropertyKeys,
            ...const <String>[
              'width', 'width_pct', 'height', 'height_px', 'min_height_px',
              'max_width_px', 'max_cross_axis_extent', 'main_axis_spacing',
              'cross_axis_spacing', 'item_gap', 'horizontal_spacing', 'corner_radius', 'border_radius',
              'columns', 'cross_axis_count', 'cross_aspect_ratio',
              'card_aspect_ratio', 'card_depth', 'elevation', 'card_image_fit',
              'margin_top', 'margin_bottom', 'margin_left', 'margin_right',
              'padding_top', 'padding_bottom', 'padding_left', 'padding_right',
              'title_bottom_spacing', 'show_title', 'title_text_align', 'title_max_lines',
              'countdown_enabled', 'countdown_time', 'countdown_auto_hide',
              'section_background', 'text_color', 'title_color', 'title_background_color',
              'card_background', 'background_image_url', 'background_image_fit',
              'background_image_alignment', 'background_image_position',
              'background_position', 'background_size', 'background_repeat',
              'font_family', 'title_font_size', 'title_font_weight', 'italic',
              'letter_spacing', 'word_spacing', 'text_style',
              'countdown_size', 'countdown_alignment', 'title_countdown_layout', 'countdown_background_color',
              'countdown_text_color', 'countdown_label_color',
              'product_detail_component', 'show_gallery', 'gallery_autoplay',
              'gallery_interval_seconds', 'auto_slide', 'auto_slide_interval_ms',
              'gallery_height', 'gallery_fit', 'show_dots', 'show_image_count', 'allow_zoom',
              'show_title', 'show_price', 'show_regular_price',
              'show_sale_price', 'show_discount', 'price_font_size',
              'show_description', 'show_description_images', 'text_font_size',
              'description_font_size', 'description_max_chars', 'read_more_label', 'read_less_label',
              'section_title', 'show_sku', 'show_weight', 'show_vendor', 'show_category',
              'show_gst', 'show_stock', 'show_attributes',
              'show_wishlist', 'show_share', 'show_add_to_cart', 'show_buy_now',
              'show_product_image', 'product_image_height', 'show_product_title',
              'show_product_price', 'show_product_discount',
            ],
          };
          // Compatibility aliases (for example item_gap) may be normalized by
          // WordPress from their canonical field. Verify canonical design
          // properties and their aliases against the same effective value.
          const aliasGroups = <String, List<String>>{
            'main_axis_spacing': ['main_axis_spacing'],
            'cross_axis_spacing': ['cross_axis_spacing', 'item_gap'],
            'horizontal_spacing': ['horizontal_spacing'],
            'height_px': ['height_px', 'height'],
            'max_width_px': ['max_width_px', 'max_cross_axis_extent'],
            'corner_radius': ['corner_radius', 'border_radius'],
            'columns': ['columns', 'cross_axis_count'],
            'card_aspect_ratio': ['card_aspect_ratio', 'cross_aspect_ratio'],
            'card_depth': ['card_depth', 'elevation'],
            'width': ['width', 'width_pct'],
          };
          for (final page in _pages) {
            final pageKey = _wordpressPageKey(page);
            final requestedPage = configPages[pageKey];
            final savedPage = serverPages[pageKey];
            final requestedSections = requestedPage is Map && requestedPage['sections'] is List
                ? requestedPage['sections'] as List
                : const <dynamic>[];
            final savedSections = savedPage is Map && savedPage['sections'] is List
                ? savedPage['sections'] as List
                : const <dynamic>[];
            final savedById = <String, Map>{};
            for (final section in savedSections.whereType<Map>()) {
              savedById[(section['id'] ?? '').toString()] = section;
            }
            for (final requested in requestedSections.whereType<Map>()) {
              final id = (requested['id'] ?? '').toString();
              final saved = savedById[id];
              if (saved == null) continue;
              final requestedProperties = requested['properties'] is Map
                  ? Map<String, dynamic>.from(requested['properties'] as Map)
                  : <String, dynamic>{};
              final savedProperties = saved['properties'] is Map
                  ? Map<String, dynamic>.from(saved['properties'] as Map)
                  : <String, dynamic>{};
              for (final key in propertyKeys) {
                if (!requested.containsKey(key) && !requestedProperties.containsKey(key)) continue;
                final before = requested[key] ?? requestedProperties[key];
                final after = saved[key] ?? savedProperties[key];
                if (before == null && after == null) continue;
                if (after == null) {
                  throw Exception('WordPress did not preserve "$key" for component "' +
                      (requested['title'] ?? id).toString() + '" on page "' + page + '".');
                }
                final numEqual = before is num && after is num
                    ? (before.toDouble() - after.toDouble()).abs() < 0.01
                    : false;
                // These aliases are redundant fields that the WordPress
                // sanitizer may round or regenerate. They must not veto a
                // publish when the canonical value is unchanged.
                final isAlias = aliasGroups.values.any(
                  (aliases) => aliases.skip(1).contains(key),
                );
                final effectiveBefore = before is num ? before.toDouble() : before;
                final effectiveAfter = after is num ? after.toDouble() : after;
                final equal = numEqual || jsonEncode(effectiveBefore) == jsonEncode(effectiveAfter);
                if (!equal && !isAlias) {
                  throw Exception('WordPress changed "$key" for component "' +
                      (requested['title'] ?? id).toString() + '" on page "' + page +
                      '" (Designer: ' + before.toString() + ', published: ' + after.toString() + ').');
                }
              }
            }
          }

          final savedFloatingActions = serverConfig['floating_actions'];
          if (savedFloatingActions is! Map) {
            throw Exception('WordPress did not return the saved per-page Floating Action Button settings. Update the active ARK App Designer plugin to version 1.17.7 or newer.');
          }
          for (final entry in floatingActions.entries) {
            if (entry.value is! Map) continue;
            final savedAction = savedFloatingActions[entry.key];
            if (savedAction is! Map) {
              throw Exception('WordPress did not preserve the Floating Action Button for page "${entry.key}".');
            }
            final requestedAction = Map<String, dynamic>.from(entry.value as Map);
            for (final key in ['enabled','icon_family','icon','icon_color','background_color','size','margin_bottom','margin_right','link_type','link_value','tooltip']) {
              if (jsonEncode(requestedAction[key]) != jsonEncode(savedAction[key])) {
                throw Exception('WordPress changed Floating Action Button "$key" on page "${entry.key}".');
              }
            }
          }
          final requestedSplash = publishedConfig['splash'];
          if (requestedSplash is Map) {
            final returnedSplash = serverConfig['splash'];
            if (returnedSplash is! Map ||
                (returnedSplash['image_url'] ?? '').toString() != (requestedSplash['image_url'] ?? '').toString()) {
              throw Exception('WordPress did not confirm the published Splash image. Update the ARK App Designer plugin splash publish contract.');
            }
          }
          acceptedConfig = serverConfig;
          await prefs.setString(ArkTenantScope.key('published_designer_config'), jsonEncode(acceptedConfig));
          if (publish && requestedSplash is Map) {
            await prefs.setString(ArkTenantScope.key('published_splash_config'), jsonEncode({
              'enabled': requestedSplash['enabled'] == true,
              'image_url': requestedSplash['image_url'] ?? '',
              'attachment_id': requestedSplash['attachment_id'] ?? 0,
              'duration_seconds': (((requestedSplash['duration_ms'] as num?)?.toInt() ?? 3000) / 1000).round().clamp(1, 15),
              'fit': requestedSplash['fit'] ?? 'contain',
              'image_scale': requestedSplash['image_scale'] ?? 1,
              'background_color': requestedSplash['background'] ?? '#FFFFFF',
            }));
          }
        } else {
          final serverValue = response['draft_config'] ??
              response['config'] ??
              (response['data'] is Map
                  ? (response['data'] as Map)['draft_config'] ?? (response['data'] as Map)['config']
                  : null);
          if (serverValue is! Map || serverValue['pages'] is! Map) {
            throw Exception(
              'WordPress saved the draft request but did not return the saved JSON. '
              'Update ARK App Designer to version 1.17.8 or newer.',
            );
          }
          final serverConfig = Map<String, dynamic>.from(serverValue);
          final mismatch = validateDesignerDraftReadback(publishedConfig, serverConfig);
          if (mismatch != null) throw Exception(mismatch);
          acceptedConfig = serverConfig;
        }
        wordpressConfig = acceptedConfig;
        await prefs.setString(ArkTenantScope.key('designer_last_server_sync'), DateTime.now().toUtc().toIso8601String());
        await prefs.remove(_pendingSyncKey);
      } catch (e) {
        // The device draft remains recoverable, but do not claim that the server saved it.
        if (mounted) {
          final message = publish
              ? 'Local draft saved, but Publish was not confirmed: ' + _friendlyDesignerError(e)
              : 'Local draft saved, but server sync was not confirmed: ' + _friendlyDesignerError(e);
          setState(() => error = message);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 6),
          ));
        }
        return false;
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(publish ? 'Published configuration synced to WordPress.' : 'Draft synced to WordPress.'),
      ));
      return true;
    } catch (e) {
      if (mounted) {
        final message = _friendlyDesignerError(e);
        setState(() => error = message);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
      return false;
    } finally {
      if (mounted) setState(() { saving = false; publishing = false; });
    }
  }

  Future<void> _selectPage(String? page) async {
    if (page == null || !_pages.contains(page)) return;
    setState(() {
      selectedPage = page;
      selectedId = pages[page]?.isNotEmpty == true ? pages[page]!.first.id : null;
    });
  }

  Future<void> _addComponent(String type, {String? layout}) async {
    final availableLayouts = _layoutTypes[type]!;
    final selectedLayout = layout != null && availableLayouts.contains(layout)
        ? layout
        : availableLayouts.first;
    final item = DesignerComponent(
      id: _id(),
      type: type,
      title: 'New $type component',
      layout: selectedLayout,
      properties: <String, dynamic>{
        'background_color': '#00000000',
        'title_color': '#241D33',
        'description': '',
        'show_title': true,
        'countdown_enabled': false,
        'countdown_time': '',
        'countdown_size': 18.0,
        'countdown_alignment': 'left',
        'title_countdown_layout': 'left',
        'countdown_background_color': '#51408F',
        'countdown_text_color': '#FFFFFF',
        'countdown_label_color': '#EDE7F8',
        'title_bottom_spacing': 4.0,
        'title_font_size': 18.0,
        'title_font_weight': 'bold',
        'title_text_align': 'left',
        'title_max_lines': 2,
        'padding_top': 0.0, 'padding_bottom': 0.0, 'padding_left': 0.0, 'padding_right': 0.0,
        'margin_top': 0.0, 'margin_bottom': 0.0, 'margin_left': 0.0, 'margin_right': 0.0,
        'height': 180.0, 'width': 1.0, 'max_cross_axis_extent': 300.0,
        'main_axis_spacing': 10.0, 'cross_axis_spacing': 10.0, 'horizontal_spacing': 0.0, 'border_radius': 16.0,
        'horizontal': true, 'cross_axis_count': 2, 'cross_aspect_ratio': 1.0,
        'elevation': 1.0, 'fixed_grid_view_count': 2,
        'control': true, 'autoplay': false, 'autoplay_seconds': 4.0,
        'fade': false, 'pause': true, 'dots': true, 'arrows': true,
        'view_fraction': .9,
        'children': <dynamic>[],
        'section_background': '#00000000',
        'text_color': '#241D33',
        'height_px': 180.0,
        'width_pct': 100.0,
        'max_width_px': 300.0,
        'item_gap': 10.0,
        'corner_radius': 16.0,
        'columns': 2,
        'card_aspect_ratio': 1.0,
        'card_depth': 1.0,
        'limit': 2,
        'visible': true,
        'show_arrows': true,
        'show_dots': true,
        'pause_on_interaction': true,
      },
    );
    final variant = selectedLayout.toLowerCase()
        .replaceFirst('${type.toLowerCase()} ', '')
        .replaceAll(' ', '_');
    final canonicalRole = DesignerComponentCatalog.roleForLayout(selectedLayout);
    item.properties['designer_component_type'] = type == 'More' ? 'ads_slider' : canonicalRole;
    item.properties['layout_variant'] = type == 'More' ? 'slider' : variant;
    if (type == 'More') {
      item.title = 'Ads Sliders';
      item.properties.addAll(<String, dynamic>{
        'original_section_type': 'ads_slider', 'ads_enabled': true,
        'background_color': '#00000000', 'section_background': 'transparent',
        'use_all_campaigns': true, 'campaign_ids': <int>[], 'show_trending_items': false,
        'trending_source': 'best_selling', 'trending_limit': 4,
        'promo_autoplay': true, 'use_campaign_speed': true, 'promo_interval_ms': 3500,
        'promo_card_height': 144.0, 'promo_card_width': 380.0, 'promo_image_size': 104.0,
        'show_ad_badge': true, 'show_discount': true,
        'show_original_price': true, 'show_campaign_heading': true,
        'show_product_image': true, 'show_product_title': true, 'show_product_price': true,
        'show_custom_products': false, 'custom_product_ids': <int>[],
        'include_random_products': false, 'random_product_count': 4,
        'card_padding_horizontal': 12.0, 'card_padding_vertical': 10.0,
        'ad_label': 'Ad', 'ads_style': 'premium',
        'promo_card_background': '#FFFFFF', 'promo_badge_background': '#51408F',
        'promo_badge_text': '#FFFFFF', 'promo_price_color': '#16734A',
      });
    }
    if (type == 'Category') item.properties['category_layout'] = variant;
    if (type == 'Product' && DesignerComponentCatalog.isProductCollectionRole(canonicalRole)) {
      item.properties['card_width'] = .46;
      item.properties['view_fraction'] = .46;
      item.properties['product_image_height'] = 160;
      item.properties['source'] = 'latest';
    }
    if (type == 'Product' && selectedPage == 'Product' && canonicalRole == 'product_details') {
      item.properties.addAll(<String, dynamic>{
        'width': 1.0,
        'width_pct': 100.0,
        'max_cross_axis_extent': 600.0,
        'max_width_px': 600.0,
        'alignment': 'center',
        'product_detail_component': true,
        'show_gallery': true,
        'gallery_autoplay': true,
        'gallery_interval_seconds': 3,
        'gallery_height': 360,
        'gallery_fit': 'contain',
        'show_dots': true,
        'show_image_count': true,
        'allow_zoom': true,
        'show_title': true,
        'show_price': true,
        'show_regular_price': true,
        'show_sale_price': true,
        'show_discount': true,
        'show_description': true,
        'show_description_images': true,
        'description_font_size': 15,
        'show_wishlist': true,
        'show_share': true,
        'show_add_to_cart': true,
        'show_buy_now': true,
        'show_stock': true,
        'show_sku': true,
        'show_weight': true,
        'show_vendor': true,
        'show_category': true,
        'show_gst': true,
        'show_attributes': true,
        'show_product_image': true,
        'show_product_title': true,
        'show_product_price': true,
        'show_product_discount': true,
        'title_font_size': 24,
        'price_font_size': 27,
        'background_color': '#00000000',
        'title_color': '#24212B',
        'text_color': '#24212B',
      });
    }
    setState(() { currentComponents.add(item); selectedId = item.id; });
    await _persist();
  }

  Future<void> _removeComponent(DesignerComponent item) async {
    setState(() {
      currentComponents.removeWhere((component) => component.id == item.id);
      selectedId = currentComponents.isEmpty ? null : currentComponents.first.id;
    });
    await _persist();
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final item = currentComponents.removeAt(oldIndex);
      currentComponents.insert(newIndex, item);
    });
    await _persist();
  }

  Future<void> _showComponentPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * .76,
          child: DefaultTabController(
            length: 4,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 10, 18, 8),
                child: Text('Add component', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              ),
              const TabBar(
                isScrollable: true,
                tabs: [
                  Tab(text: 'Banner'),
                  Tab(text: 'Category'),
                  Tab(text: 'Product'),
                  Tab(text: 'More'),
                ],
              ),
              Expanded(
                child: TabBarView(children: [
                  _layoutPickerList(sheetContext, 'Banner'),
                  _layoutPickerList(sheetContext, 'Category'),
                  _layoutPickerList(sheetContext, 'Product'),
                  _layoutPickerList(sheetContext, 'More'),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _layoutPickerList(BuildContext sheetContext, String type) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      children: _layoutTypes[type]!.map((layout) => Card(
        elevation: 0,
        child: ListTile(
          leading: _componentIcon(type, size: 28),
          title: Text(layout, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('Add $layout to $selectedPage'),
          trailing: const Icon(Icons.add_circle_outline),
          onTap: () {
            Navigator.pop(sheetContext);
            _addComponent(type, layout: layout);
          },
        ),
      )).toList(),
    );
  }

  Icon _componentIcon(String type, {double size = 24}) {
    final icon = switch (type) {
      'Banner' => Icons.view_carousel_rounded,
      'Category' => Icons.category_rounded,
      'Product' => Icons.shopping_bag_rounded,
      'More' => Icons.campaign_rounded,
      _ => Icons.widgets_rounded,
    };
    return Icon(icon, color: _designerPurple, size: size);
  }

  Future<Map<String, dynamic>?> _uploadGalleryMedia() async {
    try {
      final picked = await ImagePicker().pickMedia();
      if (picked == null) return null;
      final mime = (picked.mimeType ?? '').toLowerCase();
      if (mime.isNotEmpty && !mime.startsWith('image/')) {
        throw Exception('Please select an image file (JPG, PNG, WEBP or GIF).');
      }
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty || bytes.length > 15 * 1024 * 1024) {
        throw Exception('Image must be smaller than 15 MB.');
      }
      final base = Uri.parse('${ArkAppConfig.normalizedStoreUrl}/');
      Future<http.Response> send(Uri uri) async {
        final request = http.MultipartRequest('POST', uri)
          ..headers['Accept'] = 'application/json'
          ..headers['Authorization'] = 'Bearer ${widget.token}'
          ..files.add(http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: picked.name,
          ));
        final streamed = await request.send().timeout(const Duration(seconds: 60));
        return http.Response.fromStream(streamed);
      }
      var response = await send(base.resolve('wp-json/ark-native/v1/designer/media'));
      if (response.statusCode == 404 || response.statusCode == 405) {
        response = await send(base.replace(
          path: '/',
          queryParameters: {'rest_route': '/ark-native/v1/designer/media'},
        ));
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw Exception('WordPress returned an invalid upload response (HTTP ${response.statusCode}).');
      }
      if (response.statusCode < 200 || response.statusCode >= 300 || decoded is! Map) {
        final message = decoded is Map ? (decoded['message'] ?? decoded['code']) : null;
        throw Exception(message?.toString() ?? 'Image upload failed (HTTP ${response.statusCode}).');
      }
      final media = Map<String, dynamic>.from(decoded);
      media['source_url'] = (media['source_url'] ?? media['url'] ?? '').toString();
      media['mime_type'] = (media['mime_type'] ?? mime).toString();
      if (media['source_url'].toString().isEmpty) {
        throw Exception('WordPress uploaded the file but returned no Media URL.');
      }
      return media;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gallery upload failed: ' + _friendlyDesignerError(error))),
        );
      }
      return null;
    }
  }

  Future<Map<String, dynamic>?> _uploadOrderLottie() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return null;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > 2 * 1024 * 1024) {
        throw Exception('Choose a Lottie JSON file smaller than 2 MB.');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map || decoded['layers'] is! List ||
          (decoded['layers'] as List).isEmpty || (decoded['v'] ?? '').toString().isEmpty) {
        throw Exception('This JSON does not contain a valid Lottie animation.');
      }
      final base = Uri.parse('${ArkAppConfig.normalizedStoreUrl}/');
      Future<http.Response> send(Uri uri) async {
        final request = http.MultipartRequest('POST', uri)
          ..headers['Accept'] = 'application/json'
          ..headers['Authorization'] = 'Bearer ${widget.token}'
          ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: file.name));
        final streamed = await request.send().timeout(const Duration(seconds: 60));
        return http.Response.fromStream(streamed);
      }
      var response = await send(base.resolve('wp-json/ark-native/v1/designer/order-animation'));
      if (response.statusCode == 404 || response.statusCode == 405) {
        response = await send(base.replace(queryParameters: {
          'rest_route': '/ark-native/v1/designer/order-animation',
        }));
      }
      dynamic body;
      try { body = jsonDecode(response.body); } catch (_) {
        throw Exception('WordPress returned an invalid animation upload response (HTTP ${response.statusCode}).');
      }
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map ||
          body['success'] != true || (body['animation_url'] ?? '').toString().isEmpty) {
        final message = body is Map ? (body['message'] ?? body['code']) : null;
        throw Exception(message?.toString() ?? 'Lottie upload failed (HTTP ${response.statusCode}).');
      }
      return Map<String, dynamic>.from(body);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lottie upload failed: ${_friendlyDesignerError(error)}')),
        );
      }
      return null;
    }
  }

  Future<Map<String, dynamic>?> _chooseMedia() async {
    try {
      final response = await ArkCustomerApi(widget.token).request(
        'designer/media',
        query: {'page': '1', 'per_page': '60'},
      );
      if (!mounted) return null;
      final rawItems = response is Map
          ? (response['items'] ?? response['media'] ?? response['data'])
          : response;
      if (rawItems is! List) {
        final message = response is Map
            ? (response['message'] ?? response['code'] ?? 'WordPress returned an invalid Media Library response.')
            : 'WordPress returned an invalid Media Library response.';
        throw FormatException(message.toString());
      }
      final rows = rawItems
          .whereType<Map>()
          .map((entry) {
            final item = Map<String, dynamic>.from(entry);
            final guid = item['guid'] is Map ? (item['guid'] as Map)['rendered'] : null;
            item['source_url'] = (item['source_url'] ?? item['url'] ?? guid ?? '').toString();
            final mediaDetails = item['media_details'] is Map
                ? Map<String, dynamic>.from(item['media_details'] as Map)
                : <String, dynamic>{};
            final mediaSizes = mediaDetails['sizes'] is Map
                ? Map<String, dynamic>.from(mediaDetails['sizes'] as Map)
                : <String, dynamic>{};
            final thumbnailData = mediaSizes['thumbnail'] is Map
                ? Map<String, dynamic>.from(mediaSizes['thumbnail'] as Map)
                : <String, dynamic>{};
            item['thumbnail_url'] = (item['thumbnail_url'] ??
                thumbnailData['source_url'] ?? item['source_url']).toString();
            item['mime_type'] = (item['mime_type'] ?? item['mime'] ?? 'image/jpeg').toString();
            item['alt_text'] = (item['alt_text'] ?? item['alt'] ?? '').toString();
            return item;
          })
          .where((entry) {
            final mime = (entry['mime_type'] ?? '').toString().toLowerCase();
            return mime.startsWith('image/') || mime.startsWith('video/');
          })
          .where((entry) => (entry['source_url'] ?? '').toString().trim().isNotEmpty)
          .map((entry) {
            final mime = (entry['mime_type'] ?? '').toString().toLowerCase();
            entry['media_type'] = mime.startsWith('video/') ? 'video' : 'image';
            return entry;
          })
          .toList();
      final searchController = TextEditingController();
      final selected = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
          final query = searchController.text.trim().toLowerCase();
          final filtered = rows.where((entry) {
            final title = (entry['title'] ?? '').toString().toLowerCase();
            final url = (entry['source_url'] ?? '').toString().toLowerCase();
            return query.isEmpty || title.contains(query) || url.contains(query);
          }).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * .82,
              child: Column(children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(children: [
                    Icon(Icons.perm_media_outlined, color: _designerPurple),
                    SizedBox(width: 10),
                    Text('WordPress Media Library', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: TextField(
                    controller: searchController,
                    onChanged: (_) => refresh(() {}),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search images and videos',
                      filled: true,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Upload image from phone Gallery'),
                      onPressed: () async {
                        final uploaded = await _uploadGalleryMedia();
                        if (uploaded != null && ctx.mounted) Navigator.pop(ctx, uploaded);
                      },
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(child: Text('No matching media found.'))
                      : GridView.builder(
                          key: const ValueKey('designer-media-library-grid'),
                          padding: const EdgeInsets.all(12),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3, crossAxisSpacing: 10, mainAxisSpacing: 10,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (_, index) {
                            final entry = filtered[index];
                            final source = (entry['source_url'] ?? '').toString();
                            final preview = (entry['thumbnail_url'] ?? '').toString();
                            return InkWell(
                              onTap: () => Navigator.pop(ctx, entry),
                              child: Card(
                                clipBehavior: Clip.antiAlias,
                                child: Column(children: [
                                  Expanded(
                                    child: (entry['media_type'] ?? 'image') == 'video'
                                        ? const ColoredBox(
                                            color: _designerField,
                                            child: Center(child: Icon(Icons.play_circle_outline_rounded, size: 42)),
                                          )
                                        : Image.network(
                                            preview.isEmpty ? source : preview,
                                            width: double.infinity,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) => const ColoredBox(
                                              color: _designerField,
                                              child: Center(child: Icon(Icons.broken_image_outlined)),
                                            ),
                                          ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(5),
                                    child: Text(
                                      (entry['title'] ?? 'Image').toString(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ]),
                              ),
                            );
                          },
                        ),
                ),
              ]),
            ),
          );
        }),
      );
      searchController.dispose();
      return selected;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load WordPress Media Library: ' + _friendlyDesignerError(error))),
        );
      }
      return null;
    }
  }


  Widget _componentVisual(DesignerComponent component, {bool compact = false, bool mediaOnly = false, VoidCallback? onEdit}) {
    final imageCacheWidth = (MediaQuery.of(context).size.width *
        MediaQuery.of(context).devicePixelRatio).round().clamp(320, 2048);
    final properties = component.properties;
    final bg = _color((properties['background_color'] ?? properties['section_background'] ?? '#00000000').toString());
    final titleColor = _color((properties['title_color'] ?? properties['text_color'] ?? '#24212B').toString());
    final rawChildren = properties['children'] is List ? properties['children'] as List : const <dynamic>[];
    final activeChildren = rawChildren.where((child) => child is Map && child['active'] != false).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final imageChildren = activeChildren.where((child) {
      final kind = (child['type'] ?? child['media_type'] ?? child['mime_type'] ?? 'image').toString().toLowerCase();
      final url = <dynamic>[
        child['media_url'], child['video_url'], child['image_url'],
        child['source_url'], child['url'], child['src'],
      ].map((value) => (value ?? '').toString().trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      final isVideo = kind == 'video' || kind.startsWith('video/') ||
          RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?
    final fallbackImage = (properties['image_url'] ?? properties['background_image_url'] ?? '').toString();
    if (imageChildren.isEmpty && fallbackImage.isNotEmpty) {
      imageChildren.add({'image_url': fallbackImage, 'title': component.title, 'active': true});
    }
    final layoutSpec = DesignerLayoutSpec.fromMap(
      properties,
      defaultMaxCrossAxisExtent: component.type == 'Category'
          ? 180
          : component.type == 'Product'
              ? 174
              : null,
    );
    final height = layoutSpec.height;
    final columns = layoutSpec.crossAxisCount;
    final gap = layoutSpec.crossAxisSpacing;
    final mainGap = layoutSpec.mainAxisSpacing;
    final radius = layoutSpec.borderRadius;
    final childElevation = layoutSpec.elevation;
    final maxChildWidth = layoutSpec.maxCrossAxisExtent ?? (component.type == 'Category' ? 180 : component.type == 'Product' ? 174 : double.infinity);
    final margin = mediaOnly ? EdgeInsets.zero : layoutSpec.margin;
    final padding = mediaOnly ? EdgeInsets.zero : layoutSpec.padding;
    final isBanner = component.type == 'Banner';
    final isAdsSlider = component.type == 'More' && properties['designer_component_type'] == 'ads_slider';
    final isProduct = component.type == 'Product';
    final isCategory = component.type == 'Category';
    final layout = component.layout.toLowerCase();
    final productPreviewLayout = resolveNativeProductPreviewLayout(properties, layout);
    final isSlider = layout.contains('slider');
    final isScroll = layout.contains('scroll') || isSlider;
    final isList = layout.contains('list');
    final previewLimit = layoutSpec.fixedGridViewCount;
    final productSource = (properties['source'] ?? 'latest').toString();
    final sourceId = ((properties['source_id'] ?? properties['category_id'] ?? properties['tag_id']) as num?)?.toInt() ?? 0;
    final productItems = previewProducts.where((product) {
      if (productSource == 'featured') return product['is_featured'] == true;
      if (productSource == 'on_sale' || productSource == 'sale') return product['on_sale'] == true;
      if (productSource == 'category' && sourceId > 0) {
        final ids = product['categories'] is List
            ? (product['categories'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'tag' && sourceId > 0) {
        final ids = product['tags'] is List
            ? (product['tags'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'wishlist') return false;
      return true;
    }).toList();
    // Never substitute all products when a selected source/filter has no
    // matches; the Designer preview must show the same selection as Home.
    final visibleProductItems = productItems.take(previewLimit).toList();
    final parentCategoryId = ((properties['parent_category_id'] ?? properties['category_id']) as num?)?.toInt() ?? 0;
    final categoryPreviewLimit = properties['show_all_categories'] == true ? 100 : previewLimit;
    final categoryItems = previewCategories.where((category) {
      if (properties['show_all_categories'] == true || parentCategoryId <= 0) return true;
      return (category['parent'] as num?)?.toInt() == parentCategoryId;
    }).take(categoryPreviewLimit).toList();

    // Media-only property preview: show actual Banner, Product and
    // Category images without decorative card shells, labels, prices or actions.
    Widget imageTile(
      Map<String, dynamic> child, {
      double? tileWidth,
      double? tileHeight,
      String fit = 'contain',
    }) {
      final url = <dynamic>[
        child['media_url'], child['video_url'], child['image_url'],
        child['source_url'], child['url'], child['src'],
      ].map((value) => (value ?? '').toString().trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      final rawKind = (child['type'] ?? child['media_type'] ?? child['mime_type'] ?? '').toString().toLowerCase();
      final isVideo = rawKind == 'video' || rawKind.startsWith('video/') ||
          RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?$', caseSensitive: false).hasMatch(url);
      return SizedBox(
        width: tileWidth,
        height: (tileHeight ?? height).clamp(40, 700).toDouble(),
        child: DesignerBannerMedia(
          url: url,
          mediaType: isVideo ? 'video' : 'image',
          fit: fit,
          autoplay: child['autoplay'] == true || properties['autoplay_video'] == true,
          loop: child['loop'] != false,
        ),
      );
    }

        Widget productTile(Map<String, dynamic> product, {double? tileWidth}) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final first = images.isNotEmpty && images.first is Map
          ? Map<String, dynamic>.from(images.first as Map)
          : <String, dynamic>{};
      final imageUrl = (first['thumbnail'] ?? first['src'] ?? '').toString();
      final imageHeight = ((properties['product_image_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
      final prices = product['prices'] is Map ? product['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final currency = (prices['currency_symbol'] ?? '₹').toString();
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final priceText = prices.isEmpty
          ? (product['price_html'] ?? product['price'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '$currency${(rawPrice / divisor).toStringAsFixed(minor)}';
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final discount = regularRaw > saleRaw && regularRaw > 0 ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final showImage = properties['show_product_image'] != false;
      final showTitle = properties['show_product_title'] != false;
      final showPrice = properties['show_product_price'] != false;
      final showDiscount = properties['show_product_discount'] != false;
      final showWishlist = properties['show_wishlist'] != false;
      final showShare = properties['show_share'] != false;
      final showAddToCart = properties['show_add_to_cart'] != false;
      if (mediaOnly) {
        return SizedBox(
          width: tileWidth,
          height: imageHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty
                ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(
                    imageUrl,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    cacheWidth: imageCacheWidth,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                  ),
          ),
        );
      }
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (showImage) SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(imageUrl, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
          )),
          if (showTitle) Padding(padding: const EdgeInsets.fromLTRB(8, 7, 8, 2), child: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
          if (showPrice) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text(priceText, style: const TextStyle(fontWeight: FontWeight.w800, color: _designerPurple))),
          if (showDiscount && discount > 0) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text('$discount% OFF', style: const TextStyle(color: Color(0xFF16734A), fontSize: 11, fontWeight: FontWeight.w700))),
          if (showWishlist || showShare || showAddToCart) Padding(padding: const EdgeInsets.fromLTRB(6, 2, 6, 7), child: Wrap(spacing: 4, runSpacing: 2, children: [
            if (showWishlist) IconButton(tooltip: 'Wishlist preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 18)),
            if (showShare) IconButton(tooltip: 'Share preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 18)),
            if (showAddToCart) OutlinedButton(onPressed: onEdit, style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact), child: const Text('ADD TO CART', style: TextStyle(fontSize: 10))),
          ])),
        ]),
      );
    }

    Widget categoryTile(Map<String, dynamic> category, {double? tileWidth}) {
      final image = category['image'] is Map ? Map<String, dynamic>.from(category['image'] as Map) : <String, dynamic>{};
      final url = (image['src'] ?? category['image_url'] ?? category['thumbnail'] ?? '').toString();
      final imageHeight = height.clamp(40, 500).toDouble();
      final showTitle = properties['show_category_title'] != false && properties['show_title'] != false;
      final showCount = properties['show_category_count'] == true;
      final name = (category['name'] ?? 'Category').toString();
      final count = (category['count'] as num?)?.toInt();
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
            child: url.isEmpty ? const Center(child: Icon(Icons.category_outlined, size: 32))
                : Image.network(url, width: double.infinity, height: double.infinity, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined))),
          )),
          if (!mediaOnly && showTitle) Padding(padding: const EdgeInsets.only(top: 6, left: 6, right: 6), child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(color: titleColor, fontSize: (properties['category_title_font_size'] as num?)?.toDouble() ?? 12, fontWeight: FontWeight.w600))),
          if (!mediaOnly && showCount && count != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('$count items', textAlign: TextAlign.center, style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 10))),
        ]),
      );
    }

    Widget productRolePreview() {
      if (previewProducts.isEmpty) {
        return SizedBox(
          height: height.clamp(120, 500).toDouble(),
          child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              previewCatalogLoading ? 'Loading live product preview…' :
                  (previewCatalogError ?? 'No WooCommerce product is available for preview.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12),
            ),
            if (!previewCatalogLoading)
              TextButton.icon(
                onPressed: _loadPreviewCatalog,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry preview data'),
              ),
          ])),
        );
      }
      if (productPreviewLayout.contains('gallery') && properties['show_gallery'] == false) {
        return const SizedBox.shrink();
      }
      final sample = <String, dynamic>{...previewProducts.first, ...previewProductMetadata};
      final sampleImages = sample['images'] is List ? sample['images'] as List : const [];
      final imageUrls = sampleImages.whereType<Map>()
          .map((image) => (image['thumbnail'] ?? image['src'] ?? '').toString())
          .where((url) => url.isNotEmpty).toList();
      if (mediaOnly) {
        final previewHeight = ((properties['gallery_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
        if (imageUrls.length > 1) {
          return _DesignerGalleryMediaPreview(
            key: ValueKey('designer-gallery-media-' + component.id),
            imageUrls: imageUrls,
            height: previewHeight,
            radius: radius,
            autoplay: (properties['auto_slide'] ?? properties['gallery_autoplay']) == true,
            interval: Duration(milliseconds: ((properties['auto_slide_interval_ms'] as num?)?.toInt() ?? ((((properties['gallery_interval_seconds'] as num?)?.toDouble() ?? 3) * 1000).round())).clamp(1000, 15000)),
            fit: (properties['gallery_fit'] ?? 'contain').toString(),
          );
        }
        return SizedBox(
          width: double.infinity,
          height: previewHeight,
          child: imageUrls.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 42))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
                  child: Image.network(imageUrls.first, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
                ),
        );
      }
      final prices = sample['prices'] is Map ? sample['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final amount = prices.isEmpty
          ? (sample['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '${prices['currency_symbol'] ?? '₹'}${(rawPrice / divisor).toStringAsFixed(minor)}';
      final sampleName = (sample['name'] ?? 'Product title').toString();
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final regularAmount = regularRaw > 0
          ? '${prices['currency_symbol'] ?? '₹'}${(regularRaw / divisor).toStringAsFixed(minor)}'
          : '';
      final discountPercent = regularRaw > saleRaw && regularRaw > 0
          ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final description = decodeDesignerHtmlEntities(
        (sample['description'] ?? sample['short_description'] ?? '')
            .toString().replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
      final descriptionLimit = ((properties['description_max_chars'] as num?)?.toInt() ?? 100).clamp(20, 2000).toInt();
      final galleryFit = (properties['gallery_fit'] ?? 'contain').toString() == 'cover'
          ? BoxFit.cover : BoxFit.contain;
      // Product-page roles are independent sections. Do not wrap Gallery,
      // Description, Attributes and other roles in one shared card surface.
      final previewCard = Container(
        key: ValueKey('designer-native-product-role-preview-$productPreviewLayout'),
        width: double.infinity,
        padding: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: bg == Colors.white ? Colors.transparent : bg,
          borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (productPreviewLayout.contains('gallery')) ...[
            SizedBox(
              height: (properties['gallery_height'] as num?)?.toDouble() ?? height.clamp(140, 360).toDouble(),
              width: double.infinity,
              child: imageUrls.isEmpty
                  ? const Icon(Icons.image_outlined, size: 48)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(radius.clamp(0, 24).toDouble()),
                      child: Image.network(imageUrls.first, fit: galleryFit,
                        cacheWidth: imageCacheWidth, gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        loadingBuilder: (context, child, progress) => progress == null ? child : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 48)),
                    ),
            ),
            if (properties['show_dots'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 8), child: Center(
                child: Text(List.generate(imageUrls.length, (index) => index == 0 ? '●' : '○').join('  '),
                  style: TextStyle(color: _designerPurple.withValues(alpha: .8))),
              )),
            if (properties['show_image_count'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 4), child: Center(child: Text('1 / ${imageUrls.length}', style: const TextStyle(color: _designerMuted, fontSize: 11)))),
          ] else if (productPreviewLayout.contains('description')) ...[
            if (properties['show_description'] != false) ...[
              Text((properties['section_title'] ?? 'Product description').toString(),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
              const SizedBox(height: 7),
              Text(description.isEmpty ? 'Product description from WooCommerce' :
                  (description.length > descriptionLimit
                      ? '${description.substring(0, descriptionLimit)}…'
                      : description),
                style: TextStyle(fontSize: (properties['description_font_size'] as num?)?.toDouble() ?? 14, height: 1.45, color: titleColor)),
              if (description.length > ((properties['description_max_chars'] as num?)?.toInt() ?? 100))
                Text((properties['read_more_label'] ?? 'Read more').toString(),
                  style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
            ],
            if (properties['show_description_images'] != false)
              for (final match in RegExp(r'''<img[^>]+src=["']([^"']+)["']''', caseSensitive: false).allMatches((sample['description'] ?? '').toString()))
                if ((match.group(1) ?? '').startsWith('http'))
                  Padding(padding: const EdgeInsets.only(top: 8), child: Image.network(match.group(1)!,
                    height: 100, width: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink())),
          ] else if (productPreviewLayout.contains('attributes')) ...[
            Text((properties['section_title'] ?? 'Product information').toString(), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            for (final entry in <MapEntry<String, String>>[
              if (properties['show_sku'] != false && (sample['sku'] ?? '').toString().trim().isNotEmpty)
                MapEntry('SKU', sample['sku'].toString()),
              if (properties['show_vendor'] != false)
                MapEntry(
                  'Vendor',
                  <dynamic>[
                    sample['vendor'], sample['vendor_name'], sample['store_name'],
                    if (sample['store'] is Map) (sample['store'] as Map)['name'],
                  ].map((value) => (value ?? '').toString().trim())
                      .firstWhere((value) => value.isNotEmpty, orElse: () => ''),
                ),
              if (properties['show_category'] != false)
                MapEntry(
                  'Category',
                  (sample['categories'] as List? ?? const [])
                      .whereType<Map>().map((e) => (e['name'] ?? '').toString())
                      .where((value) => value.isNotEmpty).join(', '),
                ),
              if (properties['show_gst'] != false)
                MapEntry(
                  'GST',
                  sample['gst_rate'] != null
                      ? '${sample['gst_rate']}%'
                      : ((sample['tax_rates'] as List? ?? const []).isNotEmpty
                          ? (sample['tax_rates'] as List).whereType<Map>()
                              .map((tax) => '${tax['label'] ?? 'Tax'} ${tax['rate'] ?? 0}%').join(' + ')
                          : 'Not configured'),
                ),
              if (properties['show_weight'] != false &&
                  (sample['weight'] ?? '').toString().trim().isNotEmpty)
                MapEntry('Weight', '${sample['weight']} ${sample['weight_unit'] ?? ''}'.trim()),
              if (properties['show_stock'] != false)
                MapEntry('Stock', (sample['stock_label'] ?? sample['stock_status'] ?? '').toString()),
              if (properties['show_attributes'] != false)
                for (final attribute in (sample['attributes'] as List? ?? const []).whereType<Map>())
                  if ((attribute['name'] ?? '').toString().trim().isNotEmpty)
                    MapEntry(
                      attribute['name'].toString(),
                      ((attribute['options'] as List? ?? const [])
                          .map((value) => value is Map
                              ? (value['name'] ?? value['value'] ?? '').toString()
                              : value.toString())
                          .where((value) => value.trim().isNotEmpty).join(', ')),
                    ),
            ])
              if (entry.value.trim().isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 7), child: Row(children: [
                  SizedBox(width: 82, child: Text(entry.key, style: const TextStyle(color: _designerMuted))),
                  Expanded(child: Text(entry.value, style: TextStyle(fontWeight: FontWeight.w600, color: titleColor))),
                ])),
          ] else if (productPreviewLayout.contains('delivery')) ...[
            Text((properties['section_title'] ?? 'Delivery information').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text((properties['delivery_subtitle'] ?? 'Check delivery availability at your address.').toString(),
              style: TextStyle(color: titleColor, fontSize: 13)),
          ] else if (productPreviewLayout.contains('reviews')) ...[
            Text((properties['section_title'] ?? 'Ratings and reviews').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text('★ ${sample['average_rating'] ?? '—'}  ·  ${sample['review_count'] ?? 0} reviews',
              style: TextStyle(color: titleColor, fontSize: 14)),
          ] else if (productPreviewLayout.contains('offers')) ...[
            Text((properties['section_title'] ?? 'Offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(discountPercent > 0 ? '$discountPercent% OFF · $amount' : 'Offers from the store',
              style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
          ] else if (productPreviewLayout.contains('recommended')) ...[
            Text((properties['section_title'] ?? 'Recommended offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(sampleName, style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
            Text(amount, style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
          ] else if (productPreviewLayout == 'title') ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
          ] else if (productPreviewLayout == 'price') ...[
            if (properties['show_price'] != false)
              Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
          ] else ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
            const SizedBox(height: 8),
            if (properties['show_price'] != false)
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                if (properties['show_sale_price'] != false ||
                    regularAmount.isEmpty || regularAmount == amount)
                  Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
                if (properties['show_regular_price'] != false && regularAmount.isNotEmpty && regularAmount != amount)
                  Text(regularAmount, style: TextStyle(
                    color: _designerMuted,
                    decoration: properties['show_sale_price'] != false
                        ? TextDecoration.lineThrough : TextDecoration.none,
                  )),
                if (properties['show_discount'] != false && discountPercent > 0)
                  Text('$discountPercent% OFF', style: const TextStyle(color: Color(0xFF16734A), fontWeight: FontWeight.w800)),
              ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (properties['show_wishlist'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 16), label: const Text('Wishlist')),
              if (properties['show_share'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 16), label: const Text('Share')),
              if (properties['show_add_to_cart'] != false)
                FilledButton.tonal(onPressed: onEdit, child: const Text('ADD TO CART')),
              if (properties['show_buy_now'] != false)
                FilledButton(onPressed: onEdit, child: const Text('BUY NOW')),
            ]),
          ],
        ]),
      );
      return InkWell(onTap: onEdit, child: previewCard);
    }

    Widget content;
    if (isAdsSlider) {
      Map<String, dynamic> toPreviewAdProduct(Map<String, dynamic> product) {
        final priceData = product['prices'] is Map ? Map<String, dynamic>.from(product['prices'] as Map) : <String,dynamic>{};
        final minor = (priceData['currency_minor_unit'] as num?)?.toInt() ?? 2;
        final divisor = minor == 0 ? 1.0 : minor == 1 ? 10.0 : minor == 2 ? 100.0 : 1000.0;
        String amount(String key) {
          final raw = priceData[key] ?? product[key];
          final parsed = double.tryParse((raw ?? '').toString().replaceAll(',', ''));
          if (parsed != null) return (parsed / divisor).toStringAsFixed(minor.clamp(0, 3));
          return '';
        }
        final images = product['images'] is List ? product['images'] as List : const [];
        final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
        final regular = amount('regular_price');
        final sale = amount('sale_price');
        final current = amount('price');
        final discount = double.tryParse(regular) != null && double.tryParse(sale) != null &&
            double.parse(regular) > double.parse(sale)
            ? (((double.parse(regular) - double.parse(sale)) / double.parse(regular)) * 100).round()
            : 0;
        final htmlPrice = decodeDesignerHtmlEntities(
          (product['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\\s+'), ' ').trim(),
        );
        return <String,dynamic>{
          'id': product['id'], 'name': product['name'],
          'image': firstImage['thumbnail'] ?? firstImage['src'] ?? product['image'] ?? '',
          'price': current.isNotEmpty ? current : htmlPrice,
          'regular_price': regular, 'sale_price': sale,
          'currency_symbol': priceData['currency_symbol'] ?? product['currency_symbol'] ?? '₹',
          'price_html': htmlPrice,
          'discount_percent': discount,
          'permalink': product['permalink'] ?? '',
        };
      }
      final productSamples = selectedPage == 'Product'
          ? pages[selectedPage]!.where((entry) => entry.type == 'Product')
              .expand((entry) => (entry.properties['sample_products'] is List
                  ? entry.properties['sample_products'] as List
                  : <dynamic>[]))
              .whereType<Map>()
              .map((entry) => Map<String,dynamic>.from(entry))
              .toList()
          : <Map<String,dynamic>>[];
      final currentProductSample = productSamples.isEmpty ? null : productSamples.first;
      final previewSource = previewProducts.isNotEmpty
          ? previewProducts
          : (currentProductSample == null ? <Map<String,dynamic>>[] : <Map<String,dynamic>>[currentProductSample]);
      final previewItems = previewSource.map((product) => toPreviewAdProduct(Map<String,dynamic>.from(product))).toList();
      final previewCampaigns = <Map<String,dynamic>>[{
        'campaign_id': 0,
        'id': 0,
        'heading': (properties['title'] ?? component.title).toString(),
        'products': previewItems.take(4).toList(),
      }];
      content = AdsSliderComponent(
        key: ValueKey('designer-ads-preview-${component.id}'),
        config: <String,dynamic>{...properties, 'title': component.title, 'ads_enabled': true},
        campaigns: previewItems.isEmpty ? const <Map<String,dynamic>>[] : previewCampaigns,
        trendingProducts: properties['show_trending_items'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        customProducts: properties['show_custom_products'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        randomProducts: properties['include_random_products'] == true ? previewItems.reversed.take(4).toList() : const <Map<String,dynamic>>[],
        preview: true,
        applySectionLayout: false,
      );
    } else if (mediaOnly) {
      // The Properties live preview is intentionally media-only: no title,
      // product-card surface, category label, elevation or decorative shell.
      if (isBanner) {
        final mediaSlides = (imageChildren.isNotEmpty
            ? imageChildren
            : <Map<String, dynamic>>[if (fallbackImage.isNotEmpty) <String, dynamic>{'image_url': fallbackImage}])
            .map((slide) => <String, dynamic>{...slide, 'title': '', 'subtitle': '', 'button_label': ''})
            .toList();
        if (isSlider && mediaSlides.length > 1) {
          content = ArkDesignerBannerCarousel(
            key: ValueKey('designer-media-banner-${component.id}'),
            slides: mediaSlides,
            height: height.clamp(40, 500).toDouble(),
            radius: radius,
            autoplay: properties['autoplay'] != false,
            interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
            pauseOnInteraction: properties['pause'] != false,
            showDots: properties['control'] != false && properties['dots'] != false,
            showArrows: properties['control'] != false && properties['arrows'] == true,
            fade: properties['fade'] == true,
            viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
            elevation: 0,
            onTap: null,
          );
        } else {
          content = mediaSlides.isEmpty
              ? SizedBox(height: height, child: const Center(child: Icon(Icons.image_outlined)))
              : imageTile(mediaSlides.first, tileWidth: double.infinity);
        }
      } else if (isProduct && selectedPage == 'Product') {
        content = productRolePreview();
      } else if (isProduct && visibleProductItems.isNotEmpty) {
        content = productTile(visibleProductItems.first, tileWidth: double.infinity);
      } else if (isCategory && categoryItems.isNotEmpty) {
        content = categoryTile(categoryItems.first, tileWidth: double.infinity);
      } else if (imageChildren.isNotEmpty) {
        content = imageTile(imageChildren.first, tileWidth: double.infinity);
      } else {
        content = SizedBox(height: height.clamp(72, 500).toDouble(), child: const Center(child: Icon(Icons.image_outlined, size: 42)));
      }
    } else if (isBanner) {
      final slides = imageChildren.isEmpty ? <Map<String, dynamic>>[{'image_url': '', 'title': ''}] : imageChildren;
      if (isSlider) {
        content = LayoutBuilder(builder: (context, constraints) {
          final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
          return Align(alignment: Alignment.centerLeft, child: SizedBox(
            width: childWidth,
            height: height.clamp(40, 500).toDouble(),
            child: ArkDesignerBannerCarousel(
          slides: slides,
          height: height.clamp(40, 500).toDouble(),
          radius: radius,
          autoplay: properties['autoplay'] != false,
          interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
          pauseOnInteraction: properties['pause'] != false,
          showDots: properties['dots'] != false && properties['control'] != false,
          showArrows: properties['arrows'] == true && properties['control'] != false,
          fade: properties['fade'] == true,
          viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
          elevation: childElevation.clamp(0, 20).toDouble(),
          onTap: onEdit,
        )));
        });
      } else if (isScroll) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: height.clamp(40, 500).toDouble(),
          child: ListView.separated(
            scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
            itemCount: slides.length,
            separatorBuilder: (_, __) => layoutSpec.horizontal
                ? SizedBox(width: gap)
                : SizedBox(height: mainGap),
            itemBuilder: (_, index) => imageTile(
              slides[index],
              tileWidth: layoutSpec.childTileWidthFor(
                constraints.maxWidth,
                fallbackMaxCrossAxisExtent: maxChildWidth,
              ),
            ),
          ),
        ));
      } else if (isList) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: (height.clamp(40, 500) * slides.length +
              mainGap * (slides.length > 0 ? slides.length - 1 : 0)).clamp(40, 7200).toDouble(),
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: slides.length,
            separatorBuilder: (_, __) => SizedBox(height: mainGap),
            itemBuilder: (_, index) => Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
                height: height.clamp(40, 500).toDouble(),
                child: imageTile(slides[index]),
              ),
            ),
          ),
        ));
      } else {
        final shown = slides.take(previewLimit).toList();
        final bannerAspect = layoutSpec.crossAspectRatio.clamp(.4, 3).toDouble();
        // The Grid cell is the stable card shell; its size depends on the
        // selected Child Aspect Ratio, not on the inner media Height/Width.
        content = GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: shown.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns.clamp(1, 6).toInt(),
            crossAxisSpacing: gap.toDouble(),
            mainAxisSpacing: mainGap.toDouble(),
            childAspectRatio: bannerAspect,
          ),
          itemBuilder: (_, index) => LayoutBuilder(
            builder: (context, constraints) {
              final mediaHeight = designerBannerGridChildExtent(
                height,
                constraints.maxHeight,
              );
              final mediaWidth = designerBannerGridChildWidth(
                availableWidth: constraints.maxWidth,
                mediaHeight: mediaHeight,
                aspectRatio: bannerAspect,
                widthFactor: layoutSpec.widthFactor,
                maxCrossAxisExtent: maxChildWidth,
              );
              final radius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
              return Material(
                color: _color((properties['card_background'] ?? properties['tile_background'] ?? '#FFFFFF').toString()),
                elevation: childElevation.clamp(0, 24).toDouble(),
                shadowColor: Colors.black.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onEdit,
                  child: Center(
                    child: SizedBox(
                      width: mediaWidth,
                      height: mediaHeight,
                      child: imageTile(
                        shown[index],
                        tileWidth: mediaWidth,
                        tileHeight: mediaHeight,
                        fit: (properties['image_fit'] ?? 'contain').toString(),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
    } else if (isProduct && selectedPage == 'Product') {
      // Product-page grid/list/slider entries use the current product context,
      // matching the single-product data model of ProductDetailsPage.
      content = productRolePreview();
    } else if (isProduct || isCategory) {
      final count = isProduct ? visibleProductItems.length : categoryItems.length;
      final cardHeight = isProduct ? productCardPreviewHeight(properties, height) : height.clamp(40, 500).toDouble();
      final gridAspect = layoutSpec.crossAspectRatio;
      final gridChildHeight = isProduct ? cardHeight : (cardHeight * (.9 / gridAspect)).clamp(40, 700).toDouble();
      final cardWidth = layoutSpec.maxCrossAxisExtent ?? (isProduct ? 174 : 180);
      Widget tile(int index, {double? width}) => isProduct
          ? productTile(visibleProductItems[index], tileWidth: width)
          : categoryTile(categoryItems[index], tileWidth: width);
      Widget dimensionedGridChild(int index) => LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : cardWidth;
          final childWidth = layoutSpec.childTileWidthFor(cellWidth, fallbackMaxCrossAxisExtent: cardWidth);
          return Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: childWidth,
              height: gridChildHeight,
              child: tile(index, width: childWidth),
            ),
          );
        },
      );
      if (count == 0) {
        final emptyMessage = previewCatalogLoading
            ? (isProduct ? 'Loading live products…' : 'Loading live categories…')
            : previewCatalogError ??
                (isProduct ? 'No products match this component source.' : 'No categories match this component.');
        content = SizedBox(
          height: cardHeight,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(emptyMessage, textAlign: TextAlign.center,
                style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12)),
              if (!previewCatalogLoading)
                TextButton.icon(
                  onPressed: _loadPreviewCatalog,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry preview data'),
                ),
            ]),
          ),
        );
      } else if (isScroll) {
        content = SizedBox(height: cardHeight, child: ListView.separated(
          scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
          itemCount: count,
          separatorBuilder: (_, __) => layoutSpec.horizontal ? SizedBox(width: gap) : SizedBox(height: mainGap),
          itemBuilder: (_, index) => tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
        ));
      } else if (isCategory && layout.contains('list_tile')) {
        content = Column(
          children: categoryItems.map((category) {
            final image = category['image'] is Map
                ? Map<String, dynamic>.from(category['image'] as Map)
                : <String, dynamic>{};
            final url = (image['src'] ?? '').toString();
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: url.isNotEmpty
                  ? SizedBox(
                      width: 52,
                      height: 52,
                      child: Image.network(
                        url,
                        fit: BoxFit.cover,
                        cacheWidth: imageCacheWidth,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => const Icon(Icons.category_outlined),
                      ),
                    )
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            );
          }).toList(),
        );
      } else if (isList) {
        content = SizedBox(height: (cardHeight * count + mainGap * (count > 0 ? count - 1 : 0)).clamp(cardHeight, 900).toDouble(), child: ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: count,
          separatorBuilder: (_, __) => SizedBox(height: mainGap),
          itemBuilder: (_, index) => Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
              height: cardHeight,
              child: tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
            ),
          ),
        ));
      } else {
        final visibleCount = count.clamp(1, 40).toInt();
        content = SizedBox(height: (gridChildHeight * ((visibleCount / columns.clamp(1, 6).toInt()).ceil()) + mainGap * 2).clamp(gridChildHeight, 4000).toDouble(), 
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visibleCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns.clamp(1, 6).toInt(),
              crossAxisSpacing: gap.toDouble(),
              mainAxisSpacing: mainGap.toDouble(),
              mainAxisExtent: gridChildHeight,
            ),
            itemBuilder: (_, index) => dimensionedGridChild(index),
          ));
      }
    } else {
      content = SizedBox(
        height: height.clamp(40, 500).toDouble(),
        child: imageChildren.isNotEmpty
            ? imageTile(imageChildren.first)
            : Center(child: _componentIcon(component.type, size: 34)),
      );
    }

    final title = mediaOnly || (properties['show_title'] == false) ? '' : component.title;
    final countdownEnabled = properties['countdown_enabled'] == true;
    final countdownExpiry = DateTime.tryParse((properties['countdown_time'] ?? '').toString());
    final titleFontSize = compact ? 12.0 : (properties['title_font_size'] as num?)?.toDouble() ?? 18.0;
    final titleAlignment = switch ((properties['title_text_align'] ?? properties['title_alignment'] ?? 'left').toString().toLowerCase()) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: onEdit == null || (isBanner && isSlider) ? null : (event) {
        _componentPointerDown[event.pointer] = event.position;
      },
      onPointerUp: onEdit == null || (isBanner && isSlider) ? null : (event) {
        final start = _componentPointerDown.remove(event.pointer);
        if (start != null && (event.position - start).distance < 12) {
          onEdit();
        }
      },
      onPointerCancel: (event) => _componentPointerDown.remove(event.pointer),
      child: Opacity(
        opacity: component.enabled ? 1 : .38,
        child: LayoutBuilder(builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width - 24;
        final sectionAvailableWidth = (availableWidth - margin.horizontal).clamp(0, availableWidth).toDouble();
        // Width controls the complete component shell on every page. Child
        // Max Cross Axis Extent remains an independent per-item constraint.
        // Banner Grid Width belongs to the child media viewport; keep the
        // outer section/card grid full-width and stable like the storefront.
        final sectionWidthFactor = isBanner && layout.contains('grid')
            ? 1.0
            : layoutSpec.widthFactor;
        final sectionWidth = (sectionAvailableWidth * sectionWidthFactor)
            .clamp(0, sectionAvailableWidth).toDouble();
        final sectionAlignment = designerSectionAlignment(properties['alignment']);
        return Align(
          alignment: sectionAlignment,
          child: Container(
            width: sectionWidth,
            constraints: (isBanner && layout.contains('grid'))
                ? null
                : ((properties.containsKey('height') || properties.containsKey('height_px'))
                    ? BoxConstraints(minHeight: layoutSpec.height)
                    : null),
            margin: margin,
            padding: padding,
            decoration: BoxDecoration(
              color: mediaOnly || (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? Colors.transparent
                  : bg,
              image: (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? DecorationImage(
                      image: NetworkImage(properties['background_image_url'].toString()),
                      fit: _designerBackgroundFit(properties['background_image_fit']),
                      alignment: _designerBackgroundAlignment(properties['background_image_alignment']),
                    )
                  : null,
              // Section shell remains neutral; radius and elevation belong to child cards.
              borderRadius: BorderRadius.zero,
              boxShadow: const [],
            ),
            // Keep the component at its authored dimensions. When the editor's
            // available viewport is shorter than the component, scroll the preview
            // instead of shrinking it or overflowing the RenderFlex.
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!mediaOnly && (title.isNotEmpty || (countdownEnabled && countdownExpiry != null)))
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: ((properties['title_bottom_spacing'] as num?)?.toDouble() ?? 4).clamp(0, 60).toDouble(),
                      ),
                      child: (properties['title_countdown_layout'] ?? 'left').toString() == 'stack'
                          ? Column(
                              crossAxisAlignment: titleAlignment == TextAlign.center
                                  ? CrossAxisAlignment.center
                                  : titleAlignment == TextAlign.right
                                      ? CrossAxisAlignment.end
                                      : CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (title.isNotEmpty)
                                  GestureDetector(
                                    onTap: isBanner && isSlider ? onEdit : null,
                                    child: Align(
                                      alignment: titleAlignment == TextAlign.center
                                          ? Alignment.center
                                          : titleAlignment == TextAlign.right
                                              ? Alignment.centerRight
                                              : Alignment.centerLeft,
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: Text(
                                          title,
                                        maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (countdownEnabled && countdownExpiry != null) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: switch ((properties['countdown_alignment'] ?? 'left').toString()) {
                                      'center' => Alignment.center,
                                      'right' => Alignment.centerRight,
                                      _ => Alignment.centerLeft,
                                    },
                                    child: DesignerCountdownCard(
                                      target: countdownExpiry,
                                      size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                      backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                      textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                      labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                    ),
                                  ),
                                ],
                              ],
                            )
                          : Row(
                              mainAxisAlignment: switch ((properties['title_countdown_layout'] ?? 'left').toString()) {
                                'center' => MainAxisAlignment.center,
                                'right' => MainAxisAlignment.end,
                                _ => MainAxisAlignment.start,
                              },
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (title.isNotEmpty)
                                  Flexible(
                                    fit: FlexFit.loose,
                                    child: GestureDetector(
                                      onTap: isBanner && isSlider ? onEdit : null,
                                      child: Align(
                                        alignment: titleAlignment == TextAlign.center
                                            ? Alignment.center
                                            : titleAlignment == TextAlign.right
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                        child: Text(
                                          title,
                                          maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                      ),
                                      ),
                                    ),
                                  ),
                                if (title.isNotEmpty && countdownEnabled && countdownExpiry != null)
                                  const SizedBox(width: 8),
                                if (countdownEnabled && countdownExpiry != null)
                                  DesignerCountdownCard(
                                    target: countdownExpiry,
                                    size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                    backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                    textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                    labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                  ),
                              ],
                            ),
                    ),
                  content,
                ],
              ),
            ),
          ),
        );
        }),
      ),
    );
  }

  Color _color(String input) {
    if (input.toLowerCase() == 'transparent') return Colors.transparent;
    final value = input.replaceFirst('#', '');
    final parsed = int.tryParse(value, radix: 16);
    return Color(parsed == null ? 0xFFF0ECF8 : (value.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  bool _componentEditorOpen = false;

  Future<void> _editComponent(DesignerComponent item) async {
    if (!shouldOpenDesignerComponentEditor(_componentEditorOpen)) return;
    _componentEditorOpen = true;
    try {
      await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerComponentEditor(
        component: item,
        onChanged: () { if (mounted) setState(() {}); },
        onSave: () async {
          final saved = await _persist();
          if (!saved) {
            throw StateError(error ?? 'WordPress did not confirm this component save.');
          }
        },
        onDelete: () => _removeComponent(item),
        // Use the exact full storefront renderer in the editor canvas. The media-only
        // path deliberately hides title, card chrome and section spacing, which
        // made the Properties preview disagree with the published component.
        visualBuilder: () => _componentVisual(item),
        onChooseMedia: _chooseMedia,
        pageConfig: Map<String, dynamic>.from(wordpressConfig),
      )));
    } finally {
      _componentEditorOpen = false;
    }
  }

  Future<void> _openTemplates() async {
    final action = await showModalBottomSheet<String>(
      context: context, showDragHandle: true,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Templates', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
        ListTile(leading: const Icon(Icons.dashboard_customize_rounded), title: const Text('Save current page as template'),
          onTap: () => Navigator.pop(ctx, 'save')),
        ListTile(leading: const Icon(Icons.collections_bookmark_rounded), title: const Text('Use a starter template'),
          onTap: () => Navigator.pop(ctx, 'starter')),
      ])),
    );
    if (action == 'save') {
      final nameController = TextEditingController();
      final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Save template'),
        content: TextField(controller: nameController, autofocus: true, decoration: const InputDecoration(labelText: 'Template name')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, nameController.text.trim()), child: const Text('Save'))],
      ));
      nameController.dispose();
      if (name != null && name.isNotEmpty) {
        templates[name] = currentComponents.map((e) => e.toJson()).toList();
        await _persist();
      }
    } else if (action == 'starter') {
      final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('Choose a starter template'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Fashion storefront'), child: const Text('Fashion storefront')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Deals storefront'), child: const Text('Deals storefront')),
        ],
      ));
      if (name != null) {
        setState(() {
          currentComponents
            ..clear()
            ..addAll(_defaultComponents['Home']!.map((e) => DesignerComponent(id: _id(), type: e['type'] as String, title: e['title'] as String, layout: e['layout'] as String)));
        });
        await _persist();
      }
    }
  }

  Future<void> _openMyTemplates() async {
    if (templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No saved templates yet. Use Templates → Save current page as template.')));
      return;
    }
    final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
      title: const Text('My Templates'),
      children: templates.keys.map((name) => SimpleDialogOption(onPressed: () => Navigator.pop(ctx, name.toString()), child: Text(name.toString()))).toList(),
    ));
    if (name != null && templates[name] is List) {
      setState(() {
        pages[selectedPage] = (templates[name] as List).whereType<Map>().map((item) =>
          DesignerComponent.fromJson(Map<String, dynamic>.from(item))).toList();
        selectedId = pages[selectedPage]!.firstOrNull?.id;
      });
      await _persist();
    }
  }

  Future<void> _openReorder() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerReorderPage(
      components: currentComponents,
      onReorder: _reorder,
      iconBuilder: _componentIcon,
      previewBuilder: _componentVisual,
    )));
  }

  Future<void> _saveNavigationLocal(DesignerNavigationConfig value) async {
    navigationConfig = value.clone();
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _saveAppBarLocal(DesignerAppBarConfig value) async {
    appBarConfig = DesignerAppBarConfig(json: value.toJson());
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Map<String, dynamic> _customPageMetadata(String pageKey) {
    final rawPages = wordpressConfig['pages'];
    final raw = rawPages is Map ? rawPages[pageKey] : null;
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  Future<void> _saveCustomPageSetting(
    String pageKey,
    String settingKey,
    Map<String, dynamic> value,
  ) async {
    final configPages = Map<String, dynamic>.from(
      wordpressConfig['pages'] is Map ? wordpressConfig['pages'] as Map : const {},
    );
    final metadata = Map<String, dynamic>.from(
      configPages[pageKey] is Map ? configPages[pageKey] as Map : const {},
    );
    metadata[settingKey] = Map<String, dynamic>.from(value);
    configPages[pageKey] = metadata;
    setState(() => wordpressConfig['pages'] = configPages);
    await _persist();
  }

  Future<void> _openAppBarBuilder({String? pageKey}) async {
    final customKey = pageKey != null && pageKey.startsWith('custom_') ? pageKey : null;
    final pageOverride = customKey == null ? <String, dynamic>{} : _customPageMetadata(customKey)['app_bar'];
    final initial = pageOverride is Map && pageOverride.isNotEmpty
        ? DesignerAppBarConfig(json: {...appBarConfig.toJson(), ...Map<String, dynamic>.from(pageOverride)})
        : appBarConfig;
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerAppBarBuilderPage(
      initialConfig: initial,
      availablePages: _floatingActionPages(),
      onUpload: _uploadGalleryMedia,
      onChooseMedia: _chooseMedia,
      onSave: customKey == null
          ? _saveAppBarLocal
          : (value) => _saveCustomPageSetting(customKey, 'app_bar', value.toJson()),
    )));
  }

  Future<void> _openNavigationBar({String? pageKey}) async {
    final customKey = pageKey != null && pageKey.startsWith('custom_') ? pageKey : null;
    final pageOverride = customKey == null ? <String, dynamic>{} : _customPageMetadata(customKey)['navigation_bar'];
    final initial = pageOverride is Map && pageOverride.isNotEmpty
        ? DesignerNavigationConfig.fromJson(pageOverride)
        : navigationConfig;
    await Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => DesignerNavigationBarPage(
        initialConfig: initial,
        availablePages: _floatingActionPages(),
        onSave: customKey == null
            ? (value) => _saveNavigationLocal(value)
            : (value) => _saveCustomPageSetting(customKey, 'navigation_bar', value.toJson()),
      ),
    ));
  }

  List<Map<String, String>> _floatingActionPages() {
    return designerPageDestinations(wordpressConfig)
        .map((page) => <String, String>{
          'key': page['key'].toString(),
          'title': page['title'].toString(),
        }).toList();
  }

  Future<void> _saveFloatingActionLocal(String pageKey, Map<String, dynamic>? value) async {
    if (value == null) {
      floatingActions.remove(pageKey);
    } else {
      floatingActions[pageKey] = Map<String, dynamic>.from(value);
    }
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _openFloatingActionPages() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerFloatingActionPagesPage(
      availablePages: _floatingActionPages(),
      configuredActions: floatingActions,
      onEdit: (page) async {
        final pageKey = page['key']!;
        final initial = floatingActions[pageKey] is Map
            ? Map<String, dynamic>.from(floatingActions[pageKey] as Map)
            : <String, dynamic>{
                'enabled': true, 'icon_family': 'Material', 'icon': 'add',
                'icon_color': '#FFFFFF', 'background_color': '#5B3A9E',
                'size': 56, 'margin_bottom': 16, 'margin_right': 16,
                'link_type': 'in_app', 'link_value': 'page:home', 'tooltip': page['title'] ?? '',
              };
        final result = await Navigator.push<Map<String, dynamic>?>(context, MaterialPageRoute(
          builder: (_) => DesignerFloatingActionSettingsPage(
            pageTitle: page['title']!,
            initialConfig: initial,
            availablePages: _floatingActionPages(),
          ),
        ));
        if (result != null) await _saveFloatingActionLocal(pageKey, result);
      },
      onRemove: (pageKey) => _saveFloatingActionLocal(pageKey, null),
    )));
  }

  void _openProductSettingsFromMenu() {
    setState(() => selectedPage = 'Product');
    DesignerComponent? productComponent;
    for (final component in currentComponents) {
      if (component.type == 'Product' && component.properties['product_detail_component'] == true) {
        productComponent = component;
        break;
      }
    }
    final selectedProductComponent = productComponent;
    if (selectedProductComponent != null) {
      setState(() => selectedId = selectedProductComponent.id);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Product page opened. Add a Product Details component to edit its settings.')));
    }
    Navigator.of(context).pop();
  }

  Map<String, dynamic> _currentAdsSlidersSettings() {
    final raw = wordpressConfig['ads_sliders_settings'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{'version': 1, 'pages': <String, dynamic>{}};
  }

  List<Map<String, String>> _activeAdsSliderPages() {
    final result = <Map<String, String>>[];
    for (final page in _pages) {
      final active = (pages[page] ?? const <DesignerComponent>[]).any((component) =>
          component.enabled && component.properties['designer_component_type'] == 'ads_slider');
      if (active) result.add({'key': _wordpressPageKey(page), 'title': page});
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _searchAdsSliderProducts(String search) async {
    final query = search.trim();
    if (query.length < 2) return <Map<String, dynamic>>[];
    final uri = ArkTenantScope.storeUri('wp-json/wc/store/v1/products', query: {'search': query, 'per_page': '12'});
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception('Product search failed (HTTP ${response.statusCode}).');
    final decoded = jsonDecode(response.body);
    if (decoded is! List) return <Map<String, dynamic>>[];
    return decoded.whereType<Map>().map((product) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
      return <String, dynamic>{
        'id': product['id'], 'name': product['name'] ?? 'Product',
        'image': firstImage['thumbnail'] ?? firstImage['src'] ?? '',
        'price_html': product['price_html'] ?? '',
      };
    }).where((product) => (product['id'] as num?)?.toInt() != null).toList();
  }

  Future<List<Map<String, dynamic>>> _loadAdsSliderCampaigns() async {
    final uri = ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-native/v1/ads-sliders'));
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300 || decoded is! Map) {
      throw Exception('Could not load WordPress Ads campaigns (HTTP ${response.statusCode}).');
    }
    final rows = decoded['campaigns'];
    return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : <Map<String, dynamic>>[];
  }

  Future<void> _openDesignerSettings() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerSettingsPage(
      onOpenProductSettings: _openProductSettingsFromMenu,
      adsSlidersSettings: _currentAdsSlidersSettings(),
      activeAdsSliderPages: _activeAdsSliderPages(),
      onAdsSlidersSettingsChanged: (value) => setState(() => wordpressConfig['ads_sliders_settings'] = value),
      loadAdsCampaigns: _loadAdsSliderCampaigns,
      searchAdsProducts: _searchAdsSliderProducts,
      saving: saving,
      publishing: publishing,
      navigationConfig: navigationConfig,
      appBarConfig: appBarConfig,
      floatingActions: floatingActions,
      orderConfirmation: _currentOrderConfirmationConfig(),
      onOrderConfirmationChanged: (value) {
        setState(() => wordpressConfig['order_confirmation'] = value);
      },
      onOpenAppBar: _openAppBarBuilder,
      onOpenFloatingActions: _openFloatingActionPages,
      onOpenNavigation: _openNavigationBar,
      onReorder: _openReorder,
      onTemplates: _openTemplates,
      onMyTemplates: _openMyTemplates,
      onSaveDraft: () => _persist(),
      onPublish: () => _persist(publish: true),
      onChooseMedia: _chooseMedia,
      onUploadLottie: _uploadOrderLottie,
    )));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0),
        dividerColor: _designerBorder,
      ),
      child: Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        title: const Text('ARK Designer', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Designer settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _openDesignerSettings,
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Row(children: [
            const Icon(Icons.edit_note_rounded, color: _designerPurple),
            const SizedBox(width: 8),
            const Text('Edit page', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(width: 12),
            Expanded(child: DropdownButtonFormField<String>(
              initialValue: selectedPage,
              decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11)),
              items: <DropdownMenuItem<String>>[
                for (final page in _builtInPages)
                  DropdownMenuItem(value: page, child: Text(page)),
                const DropdownMenuItem(
                  value: '__add_custom_page__',
                  child: Text('+ Add New Page'),
                ),
                for (final page in _customPages)
                  DropdownMenuItem(value: page, child: Text(page)),
              ],
              onChanged: (value) {
                if (value == '__add_custom_page__') {
                  _addCustomPage();
                } else if (value != null) {
                  _selectPage(value);
                }
              },
            )),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Manage custom pages',
              onPressed: saving || publishing ? null : _manageCustomPages,
              icon: const Icon(Icons.edit_note_rounded),
            ),
          ]),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7E8),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0xFFEBD4A9)),
              ),
              child: Row(children: [
                const Icon(Icons.cloud_off_rounded, color: Color(0xFF9B6A1D), size: 20),
                const SizedBox(width: 9),
                Expanded(child: Text(error!, style: const TextStyle(color: Color(0xFF815719), fontSize: 12))),
                TextButton(
                  onPressed: loading || saving || publishing ? null : () {
                    // Retry is an idempotent publish/read-back reconciliation,
                    // not another reload of the unchanged pending local snapshot.
                    _persist(publish: true);
                  },
                  child: const Text('Retry & Publish'),
                ),
              ]),
            ),
          ),
        Expanded(
          child: currentComponents.isEmpty
              ? const Center(child: Text('No components on this page. Tap Add component.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
                  itemCount: currentComponents.length,
                  itemBuilder: (context, index) {
                    final component = currentComponents[index];
                    return _componentVisual(component, onEdit: () => _editComponent(component));
                  },
                ),
        ),
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 10),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: saving || publishing ? null : _showComponentPicker,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add component'),
            ),
          ),
        )),
      ]),
      ),
    );
  }
}

class _DesignerSettingsPage extends StatefulWidget {
  const _DesignerSettingsPage({
    required this.saving,
    required this.publishing,
    required this.navigationConfig,
    required this.appBarConfig,
    required this.floatingActions,
    required this.orderConfirmation,
    required this.onOrderConfirmationChanged,
    required this.onOpenAppBar,
    required this.onOpenFloatingActions,
    required this.onOpenNavigation,
    required this.onOpenProductSettings,
    required this.adsSlidersSettings,
    required this.activeAdsSliderPages,
    required this.onAdsSlidersSettingsChanged,
    required this.loadAdsCampaigns,
    required this.searchAdsProducts,
    required this.onReorder,
    required this.onTemplates,
    required this.onMyTemplates,
    required this.onSaveDraft,
    required this.onPublish,
    required this.onChooseMedia,
    required this.onUploadLottie,
  });
  final bool saving;
  final bool publishing;
  final DesignerNavigationConfig navigationConfig;
  final DesignerAppBarConfig appBarConfig;
  final Map<String, dynamic> floatingActions;
  final Map<String, dynamic> orderConfirmation;
  final ValueChanged<Map<String, dynamic>> onOrderConfirmationChanged;
  final VoidCallback onOpenAppBar;
  final VoidCallback onOpenFloatingActions;
  final VoidCallback onOpenNavigation;
  final VoidCallback onOpenProductSettings;
  final Map<String, dynamic> adsSlidersSettings;
  final List<Map<String, String>> activeAdsSliderPages;
  final ValueChanged<Map<String, dynamic>> onAdsSlidersSettingsChanged;
  final Future<List<Map<String, dynamic>>> Function() loadAdsCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchAdsProducts;
  final VoidCallback onReorder;
  final VoidCallback onTemplates;
  final VoidCallback onMyTemplates;
  final Future<void> Function() onSaveDraft;
  final Future<void> Function() onPublish;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;

  @override
  State<_DesignerSettingsPage> createState() => _DesignerSettingsPageState();
}

class _DesignerSettingsPageState extends State<_DesignerSettingsPage> {
  bool busy = false;
  bool publishingAction = false;

  Future<void> _run(Future<void> Function() action, {required bool publish}) async {
    if (busy) return;
    setState(() { busy = true; publishingAction = publish; });
    try {
      await action();
    } finally {
      if (mounted) setState(() { busy = false; publishingAction = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = busy || widget.saving || widget.publishing;
    return Scaffold(
      appBar: AppBar(title: const Text('Designer Settings')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Publish & Sync', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Save your current design as a draft or publish the configuration to the connected WordPress store.'),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: working ? null : () => _run(widget.onSaveDraft, publish: false),
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save Draft'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: working ? null : () => _run(widget.onPublish, publish: true),
                        icon: const Icon(Icons.publish_rounded),
                        label: const Text('Publish JSON'),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.reorder_rounded),
                      title: const Text('Reorder Components'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onReorder,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.dashboard_customize_rounded),
                      title: const Text('Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onTemplates,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.collections_bookmark_rounded),
                      title: const Text('My Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onMyTemplates,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.shopping_bag_outlined, color: _designerPurple),
                  title: const Text('Product Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Gallery, price, description, SKU, vendor, GST, stock and buttons'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenProductSettings,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.campaign_rounded, color: _designerPurple),
                  title: const Text('Ads Sliders Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.activeAdsSliderPages.length} active page(s) · campaigns, trending products and page controls'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _AdsSlidersSettingsPage(
                        initial: widget.adsSlidersSettings,
                        activePages: widget.activeAdsSliderPages,
                        loadCampaigns: widget.loadAdsCampaigns,
                        searchProducts: widget.searchAdsProducts,
                      )),
                    );
                    if (result != null) widget.onAdsSlidersSettingsChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.receipt_long_rounded, color: _designerPurple),
                  title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.orderConfirmation['design'] ?? 'premium'} · confirmation page, animation and order details'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _OrderConfirmationSettingsPage(
                        initial: widget.orderConfirmation,
                        onChooseMedia: widget.onChooseMedia,
                        onUploadLottie: widget.onUploadLottie,
                      )),
                    );
                    if (result != null) widget.onOrderConfirmationChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.view_quilt_rounded, color: _designerPurple),
                  title: const Text('App Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.appBarConfig.preset} · 12 designs · live preview and voice search'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenAppBar,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.add_circle_outline_rounded, color: _designerPurple),
                  title: const Text('Floating Action Button', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.floatingActions.length} page(s) configured · choose pages, icons and links'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenFloatingActions,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.navigation, color: _designerPurple),
                  title: const Text('Navigation Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Edit buttons, links, icons, colours and live preview'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenNavigation,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: const Icon(Icons.phone_android_rounded),
                  title: const Text('App Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _DesignerAppSettingsPage(onChooseMedia: widget.onChooseMedia),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (working)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 42, height: 42, child: CircularProgressIndicator(strokeWidth: 4)),
                          const SizedBox(height: 14),
                          Text(publishingAction || widget.publishing ? 'Publishing…' : 'Saving draft…'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AdsSlidersSettingsPage extends StatefulWidget {
  const _AdsSlidersSettingsPage({
    required this.initial,
    required this.activePages,
    required this.loadCampaigns,
    required this.searchProducts,
  });
  final Map<String, dynamic> initial;
  final List<Map<String, String>> activePages;
  final Future<List<Map<String, dynamic>>> Function() loadCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchProducts;

  @override
  State<_AdsSlidersSettingsPage> createState() => _AdsSlidersSettingsPageState();
}

class _AdsSlidersSettingsPageState extends State<_AdsSlidersSettingsPage> {
  late Map<String, dynamic> value;
  late Map<String, dynamic> pages;
  late Future<List<Map<String, dynamic>>> campaignsFuture;
  final Map<String, TextEditingController> _productSearchControllers = <String, TextEditingController>{};
  final Map<String, Timer> _productSearchDebounces = <String, Timer>{};
  final Map<String, List<Map<String, dynamic>>> _productSearchResults = <String, List<Map<String, dynamic>>>{};
  final Map<String, bool> _productSearchLoading = <String, bool>{};
  final Map<String, String> _productSearchError = <String, String>{};

  @override
  void initState() {
    super.initState();
    value = Map<String, dynamic>.from(widget.initial);
    final raw = value['pages'];
    pages = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    campaignsFuture = widget.loadCampaigns();
  }

  Widget _adsSourcePill(IconData icon, String label) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white24)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white, size: 20),
        const SizedBox(height: 4),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
      ]),
    ),
  );

  Map<String, dynamic> _page(String key) {
    final raw = pages[key];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{
      'enabled': true,
      'campaign_ids': <int>[],
      'include_trending': false,
      'trending_source': 'best_selling',
      'trending_limit': 4,
      'show_custom_products': false,
      'custom_product_ids': <int>[],
      'include_random_products': false,
      'random_product_count': 4,
    };
  }

  void _update(String key, Map<String, dynamic> config) {
    setState(() => pages[key] = config);
  }

  void _queueProductSearch(String pageKey, String query) {
    _productSearchDebounces[pageKey]?.cancel();
    if (query.trim().length < 2) {
      setState(() {
        _productSearchResults[pageKey] = <Map<String, dynamic>>[];
        _productSearchError[pageKey] = '';
        _productSearchLoading[pageKey] = false;
      });
      return;
    }
    _productSearchDebounces[pageKey] = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() { _productSearchLoading[pageKey] = true; _productSearchError[pageKey] = ''; });
      try {
        final rows = await widget.searchProducts(query);
        if (mounted) setState(() => _productSearchResults[pageKey] = rows);
      } catch (error) {
        if (mounted) setState(() {
          _productSearchResults[pageKey] = <Map<String, dynamic>>[];
          _productSearchError[pageKey] = error.toString();
        });
      } finally {
        if (mounted) setState(() => _productSearchLoading[pageKey] = false);
      }
    });
  }

  @override
  void dispose() {
    for (final timer in _productSearchDebounces.values) { timer.cancel(); }
    for (final controller in _productSearchControllers.values) { controller.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ads Sliders Settings'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, <String, dynamic>{
              ...value, 'version': 1, 'pages': pages,
            }),
            child: const Text('Done'),
          ),
        ],
      ),
      body: widget.activePages.isEmpty
          ? const Center(child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('Add an Ads Sliders component to a page first. That page will appear here automatically.', textAlign: TextAlign.center),
            ))
          : FutureBuilder<List<Map<String, dynamic>>>(
              future: campaignsFuture,
              builder: (context, snapshot) {
                final campaigns = snapshot.data ?? const <Map<String, dynamic>>[];
                return ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFF51408F), Color(0xFF8168BD)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Build your product strip', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 5),
                        const Text('Choose a source for each page. Promo campaigns keep their WordPress targeting rules.', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        const SizedBox(height: 12),
                        Row(children: [
                          _adsSourcePill(Icons.campaign_rounded, 'Campaigns'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.touch_app_rounded, 'Your picks'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.shuffle_rounded, 'Random'),
                        ]),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    const Text('Choose which products appear on each active page.', style: TextStyle(color: _designerMuted)),
                    const SizedBox(height: 12),
                    if (snapshot.connectionState == ConnectionState.waiting)
                      const LinearProgressIndicator(),
                    if (snapshot.hasError)
                      Card(child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('Campaigns could not be loaded'),
                        subtitle: Text(snapshot.error.toString()),
                        trailing: IconButton(icon: const Icon(Icons.refresh),
                          onPressed: () => setState(() => campaignsFuture = widget.loadCampaigns())),
                      )),
                    if (snapshot.hasData && campaigns.isEmpty)
                      const Card(child: ListTile(
                        leading: Icon(Icons.campaign_outlined),
                        title: Text('No active campaigns'),
                        subtitle: Text('Publish an enabled Promo Campaign in WordPress. Its date schedule and product targeting will be applied automatically.'),
                      )),
                    for (final page in widget.activePages) ...[
                      Builder(builder: (context) {
                        final key = page['key'] ?? '';
                        final title = page['title'] ?? key;
                        final config = _page(key);
                        final selected = (config['campaign_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final customSelected = (config['custom_product_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final useAll = config['use_all_campaigns'] != false;
                        final productSearchController = _productSearchControllers.putIfAbsent(key, TextEditingController.new);
                        final productSearchResults = _productSearchResults[key] ?? const <Map<String, dynamic>>[];
                        final productSearchLoading = _productSearchLoading[key] == true;
                        final productSearchError = _productSearchError[key] ?? '';
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                                Switch(value: config['enabled'] != false, onChanged: (enabled) {
                                  config['enabled'] = enabled; _update(key, config);
                                }),
                              ]),
                              Text(config['enabled'] == false ? 'Ads are disabled on this page.' : 'Ads are active on this page.',
                                  style: const TextStyle(fontSize: 12, color: _designerMuted)),
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Use all active campaigns'),
                                subtitle: const Text('WordPress still applies category/product targets and schedule.'),
                                value: useAll,
                                onChanged: (enabled) {
                                  config['use_all_campaigns'] = enabled;
                                  if (enabled) config['campaign_ids'] = <int>[];
                                  _update(key, config);
                                },
                              ),
                              if (!useAll) ...[
                                const Text('Choose campaigns', style: TextStyle(fontWeight: FontWeight.w700)),
                                if (campaigns.isEmpty)
                                  const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Text('No campaigns available to select.')),
                                for (final campaign in campaigns)
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: selected.contains(int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0),
                                    title: Text((campaign['title'] ?? campaign['heading'] ?? 'Campaign').toString()),
                                    subtitle: Text('Campaign #${campaign['campaign_id'] ?? '—'} · ${((campaign['products'] is List) ? (campaign['products'] as List).length : 0)} products'),
                                    onChanged: (checked) {
                                      final id = int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0;
                                      if (id <= 0) return;
                                      if (checked == true) selected.add(id); else selected.remove(id);
                                      config['campaign_ids'] = selected.toList()..sort();
                                      _update(key, config);
                                    },
                                  ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Show Trending Items with Ads'),
                                subtitle: const Text('Append a separate Trending-labelled product selection.'),
                                value: config['include_trending'] == true,
                                onChanged: (enabled) { config['include_trending'] = enabled; _update(key, config); },
                              ),
                              if (config['include_trending'] == true) ...[
                                DropdownButtonFormField<String>(
                                  initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(config['trending_source'])
                                      ? config['trending_source'] : 'best_selling',
                                  decoration: const InputDecoration(labelText: 'Trending source'),
                                  items: const [
                                    DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                                    DropdownMenuItem(value: 'new_arrivals', child: Text('New Arrivals')),
                                    DropdownMenuItem(value: 'featured', child: Text('Featured')),
                                    DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                                  ],
                                  onChanged: (source) { if (source != null) { config['trending_source'] = source; _update(key, config); } },
                                ),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['trending_limit'] as num?)?.toInt())
                                      ? (config['trending_limit'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Number of trending products'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['trending_limit'] = count; _update(key, config); } },
                                ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.playlist_add_rounded, color: _designerPurple),
                                title: const Text('Add your own products'),
                                subtitle: const Text('Search WooCommerce and choose specific products for this page.'),
                                value: config['show_custom_products'] == true,
                                onChanged: (enabled) {
                                  config['show_custom_products'] = enabled;
                                  _update(key, config);
                                },
                              ),
                              if (config['show_custom_products'] == true) ...[
                                TextField(
                                  controller: productSearchController,
                                  decoration: InputDecoration(
                                    labelText: 'Search products to add',
                                    hintText: 'Enter product name…',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: productSearchController.text.isEmpty ? null : IconButton(
                                      tooltip: 'Clear search',
                                      onPressed: () {
                                        productSearchController.clear();
                                        _queueProductSearch(key, '');
                                      },
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onChanged: (query) => _queueProductSearch(key, query),
                                ),
                                if (productSearchLoading) const Padding(
                                  padding: EdgeInsets.all(8), child: LinearProgressIndicator(),
                                ),
                                if (productSearchError.isNotEmpty)
                                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(productSearchError, style: const TextStyle(color: Colors.red))),
                                if (customSelected.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text('${customSelected.length} selected product(s)', style: const TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
                                  Wrap(spacing: 6, runSpacing: 6, children: customSelected.map((id) => InputChip(
                                    label: Text('Product #$id'),
                                    onDeleted: () {
                                      customSelected.remove(id);
                                      config['custom_product_ids'] = customSelected.toList()..sort();
                                      _update(key, config);
                                    },
                                  )).toList()),
                                ],
                                if (productSearchResults.isNotEmpty)
                                  ...productSearchResults.map((product) {
                                    final id = (product['id'] as num?)?.toInt() ?? 0;
                                    final image = (product['image'] ?? '').toString();
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      value: customSelected.contains(id),
                                      secondary: image.startsWith('http')
                                          ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(image, width: 48, height: 48, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.shopping_bag_outlined)))
                                          : const Icon(Icons.shopping_bag_outlined),
                                      title: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                                      subtitle: Text('WooCommerce product #$id'),
                                      onChanged: (checked) {
                                        if (checked == true) {
                                          customSelected.add(id);
                                        } else {
                                          customSelected.remove(id);
                                        }
                                        config['custom_product_ids'] = customSelected.toList()..sort();
                                        _update(key, config);
                                      },
                                    );
                                  }),
                                if (productSearchController.text.trim().length >= 2 && !productSearchLoading && productSearchResults.isEmpty && productSearchError.isEmpty)
                                  const Padding(padding: EdgeInsets.all(8), child: Text('No products found. Try another product name.')),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.shuffle_rounded, color: _designerPurple),
                                title: const Text('Add random products'),
                                subtitle: const Text('Mix extra random visible WooCommerce products into this slider.'),
                                value: config['include_random_products'] == true,
                                onChanged: (enabled) { config['include_random_products'] = enabled; _update(key, config); },
                              ),
                              if (config['include_random_products'] == true)
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['random_product_count'] as num?)?.toInt())
                                      ? (config['random_product_count'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Random product count'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['random_product_count'] = count; _update(key, config); } },
                                ),
                            ]),
                          ),
                        );
                      }),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, <String, dynamic>{
                        ...value, 'version': 1, 'pages': pages,
                      }),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Save Ads Settings'),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _OrderConfirmationSettingsPage extends StatefulWidget {
  const _OrderConfirmationSettingsPage({required this.initial, required this.onChooseMedia, required this.onUploadLottie});
  final Map<String, dynamic> initial;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;
  @override
  State<_OrderConfirmationSettingsPage> createState() => _OrderConfirmationSettingsPageState();
}

class _OrderConfirmationSettingsPageState extends State<_OrderConfirmationSettingsPage> {
  late Map<String, dynamic> value;
  late final TextEditingController title;
  late final TextEditingController description;
  late final TextEditingController animationUrl;
  late final Map<String, TextEditingController> colorControllers;
  bool mediaBusy = false;
  static const colorKeys = <String>['background_color','surface_color','primary_color','accent_color','text_color','muted_color'];

  @override
  void initState() {
    super.initState();
    value = <String, dynamic>{..._defaultOrderConfirmationConfig, ...widget.initial};
    title = TextEditingController(text: (value['title'] ?? '').toString());
    description = TextEditingController(text: (value['description'] ?? '').toString());
    animationUrl = TextEditingController(text: (value['animation_url'] ?? '').toString());
    colorControllers = {for (final key in colorKeys) key: TextEditingController(text: (value[key] ?? '').toString())};
  }

  @override
  void dispose() {
    title.dispose(); description.dispose(); animationUrl.dispose();
    for (final c in colorControllers.values) { c.dispose(); }
    super.dispose();
  }

  void update(String key, dynamic next) => setState(() => value[key] = next);

  Color previewColor(String key, Color fallback) {
    final raw = (value[key] ?? '').toString().trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)) return fallback;
    return Color(0xFF000000 | int.parse(raw, radix: 16));
  }

  Widget sectionHeading(IconData icon, String heading, String detail) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(children: [
      Container(width: 38, height: 38, decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: _designerPurple)),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(heading, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerText)),
        Text(detail, style: const TextStyle(fontSize: 12, color: _designerMuted)),
      ])),
    ]),
  );

  Widget previewAnimation(Color accent) {
    final url = (value['animation_url'] ?? '').toString().trim();
    final height = ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(70.0, 180.0).toDouble();
    if (value['enabled'] == false) return SizedBox(height: 60, child: Icon(Icons.animation_outlined, color: accent, size: 40));
    if (url.isEmpty) return SizedBox(height: height, child: Icon(Icons.verified_rounded, color: accent, size: 72));
    if (value['animation_type'] == 'image') {
      return SizedBox(height: height, width: double.infinity, child: Image.network(url, key: UniqueKey(), fit: BoxFit.contain,
        gaplessPlayback: true, errorBuilder: (_, __, ___) => Icon(Icons.broken_image_outlined, color: accent, size: 40)));
    }
    return SizedBox(height: height, width: double.infinity, child: Lottie.network(url, key: UniqueKey(),
      fit: BoxFit.contain, repeat: value['animation_repeat'] != false,
      errorBuilder: (_, __, ___) => Icon(Icons.animation_outlined, color: accent, size: 40)));
  }

  Widget previewRow(String key, String label, String sample, Color textColor, Color muted) {
    if (value[key] == false) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(color: muted, fontSize: 11))),
      Flexible(child: Text(sample, textAlign: TextAlign.end, style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w700))),
    ]));
  }

  Widget livePreview() {
    final bg = previewColor('background_color', const Color(0xFFF5F7FB));
    final surface = previewColor('surface_color', Colors.white);
    final primary = previewColor('primary_color', _designerPurple);
    final accent = previewColor('accent_color', const Color(0xFF16A05A));
    final textColor = previewColor('text_color', const Color(0xFF202733));
    final muted = previewColor('muted_color', const Color(0xFF727985));
    final minimal = value['design'] == 'minimal';
    final celebration = value['design'] == 'celebration';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18), border: Border.all(color: _designerBorder)),
      child: Column(children: [
        if (!minimal) Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.verified_user_rounded, color: accent, size: 17), const SizedBox(width: 7),
            Expanded(child: Text(celebration ? 'GREAT NEWS!' : 'ORDER CONFIRMED', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w900))),
            if (value['show_order_id'] != false) Text('#602', style: TextStyle(color: primary, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(height: 6),
        if (value['enabled'] != false) previewAnimation(accent),
        if (value['show_title'] != false) Text(title.text.isEmpty ? 'Order placed successfully!' : title.text,
          textAlign: TextAlign.center, style: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.w900)),
        if (value['show_description'] != false) Padding(padding: const EdgeInsets.only(top: 5, bottom: 8),
          child: Text(description.text.isEmpty ? 'Thank you! Your order has been sent to the store.' : description.text,
            textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11))),
        Container(width: double.infinity, padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('ORDER SUMMARY', style: TextStyle(color: textColor, fontSize: 10, fontWeight: FontWeight.w900)),
            previewRow('show_order_id','Order ID','#602',textColor,muted),
            previewRow('show_amount','Order amount','₹739.00',textColor,muted),
            previewRow('show_payment_status','Payment status','SUCCESS',textColor,muted),
            previewRow('show_order_status','Order status','ON-HOLD',textColor,muted),
            previewRow('show_payment_method','Payment method','Cash on delivery',textColor,muted),
            previewRow('show_customer_name','Customer','Customer name',textColor,muted),
            previewRow('show_order_date','Order date','23/12/2026',textColor,muted),
            previewRow('show_shipping_address','Shipping address','Delivery address',textColor,muted),
            previewRow('show_items','Order items','Wireless Headset × 1',textColor,muted),
          ])),
        if (value['show_recommended_products'] != false) Padding(padding: const EdgeInsets.only(top: 8),
          child: Align(alignment: Alignment.centerLeft, child: Text('You may also like · Product cards',
            style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w800)))),
      ]),
    );
  }

  Widget card(Widget child) => Card(color: _designerSurface, elevation: 0, margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: _designerBorder)),
    child: Padding(padding: const EdgeInsets.all(15), child: child));

  Widget toggle(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero, dense: true, title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
    value: value[key] != false, onChanged: (next) => update(key, next), activeColor: _designerPurple,
  );

  Future<void> chooseMedia() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url;
        value['animation_attachment_id'] = (media['id'] ?? 0) is num ? media['id'] : int.tryParse((media['id'] ?? '0').toString()) ?? 0;
        value['animation_type'] = 'image';
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  Future<void> uploadLottie() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final uploaded = await widget.onUploadLottie();
      if (!mounted || uploaded == null) return;
      final url = (uploaded['animation_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url; value['animation_type'] = 'lottie';
        value['animation_tenant_id'] = uploaded['tenant_id'] ?? ''; value['animation_attachment_id'] = 0;
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final custom = value['design'] == 'custom';
    return Theme(
      data: Theme.of(context).copyWith(scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0)),
      child: Scaffold(
        backgroundColor: _designerBackground,
        appBar: AppBar(title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [Padding(padding: const EdgeInsets.only(right: 12), child: Center(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(20)),
            child: const Text('LIVE PREVIEW', style: TextStyle(color: _designerPurple, fontSize: 9, fontWeight: FontWeight.w900)),
          )))],
        ),
        body: Column(children: [
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 18), children: [
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.phone_android_rounded, 'Live preview', 'Changes appear here before you apply them.'),
              livePreview(),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.palette_outlined, 'Confirmation design', 'Choose the layout and success animation.'),
              DropdownButtonFormField<String>(
                value: (value['design'] ?? 'premium').toString(),
                decoration: const InputDecoration(labelText: 'Design', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'premium', child: Text('Premium success card')),
                  DropdownMenuItem(value: 'celebration', child: Text('Celebration')),
                  DropdownMenuItem(value: 'minimal', child: Text('Minimal')),
                  DropdownMenuItem(value: 'custom', child: Text('Custom colours')),
                ],
                onChanged: (next) { if (next != null) update('design', next); },
              ),
              if (custom) ...[
                const SizedBox(height: 12), const Text('Theme colours', style: TextStyle(fontWeight: FontWeight.w800)),
                for (final key in colorKeys) Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
                  controller: colorControllers[key], decoration: InputDecoration(labelText: key.replaceAll('_', ' '), border: const OutlineInputBorder()),
                  onChanged: (next) => update(key, next.trim()),
                )),
              ],
              const SizedBox(height: 8),
              toggle('enabled', 'Show success animation'),
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['title'] = v)),
              const SizedBox(height: 10),
              TextField(controller: description, minLines: 2, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['description'] = v)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: (value['animation_type'] ?? 'lottie').toString(),
                decoration: const InputDecoration(labelText: 'Animation type', border: OutlineInputBorder()),
                items: const [DropdownMenuItem(value: 'lottie', child: Text('Lottie JSON URL')),
                  DropdownMenuItem(value: 'image', child: Text('Image / GIF from Media Library'))],
                onChanged: (next) { if (next != null) update('animation_type', next); },
              ),
              const SizedBox(height: 10),
              TextField(controller: animationUrl, decoration: const InputDecoration(labelText: 'Animation URL', hintText: 'https://…', border: OutlineInputBorder()),
                onChanged: (v) => update('animation_url', v.trim())),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: mediaBusy ? null : uploadLottie, icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Upload Lottie JSON from phone')),
              OutlinedButton.icon(onPressed: mediaBusy ? null : chooseMedia,
                icon: mediaBusy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.photo_library_outlined),
                label: Text(mediaBusy ? 'Opening WordPress Media Library…' : 'Choose image / GIF from WordPress Media Library')),
              toggle('animation_repeat', 'Repeat animation'),
              Row(children: [
                const Expanded(child: Text('Animation height', style: TextStyle(fontWeight: FontWeight.w600))),
                Text((value['animation_height'] ?? 190).toString() + ' px', style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
              ]),
              Slider(value: ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(90.0, 360.0).toDouble(),
                min: 90, max: 360, divisions: 54, onChanged: (next) => update('animation_height', next.round())),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.tune_rounded, 'Order information visibility', 'Switch each row on or off in the confirmation screen.'),
              toggle('show_title', 'Title'), toggle('show_description', 'Description'), toggle('show_order_id', 'Order ID'),
              toggle('show_amount', 'Order amount'), toggle('show_payment_status', 'Payment status'),
              toggle('show_order_status', 'Order status'), toggle('show_payment_method', 'Payment method'),
              toggle('show_customer_name', 'Customer name'), toggle('show_order_date', 'Order date'),
              toggle('show_items', 'Order items'), toggle('show_shipping_address', 'Shipping address'),
              toggle('show_recommended_products', 'Recommended products'),
            ])),
          ])),
          SafeArea(top: false, child: Container(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
            decoration: BoxDecoration(color: _designerSurface, border: Border(top: BorderSide(color: _designerBorder))),
            child: SizedBox(width: double.infinity, height: 48, child: FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(<String, dynamic>{...value}),
              icon: const Icon(Icons.check_rounded), label: const Text('Apply Order Settings', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(backgroundColor: _designerPurple, foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            )),
          )),
        ]),
      ),
    );
  }
}

class _CountdownDateTimeSettings extends StatefulWidget {
  const _CountdownDateTimeSettings({required this.initialValue, required this.onChanged});
  final String initialValue;
  final ValueChanged<String> onChanged;

  @override
  State<_CountdownDateTimeSettings> createState() => _CountdownDateTimeSettingsState();
}

class _CountdownDateTimeSettingsState extends State<_CountdownDateTimeSettings> {
  DateTime? _value;

  @override
  void initState() {
    super.initState();
    _value = DateTime.tryParse(widget.initialValue);
  }

  String _label() {
    final value = _value;
    if (value == null) return 'Select countdown date and time';
    final date = '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
    final time = '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
    return '$date · $time';
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final initial = _value ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (!mounted || time == null) return;
    final next = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!next.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a future date and time.')),
      );
      return;
    }
    setState(() => _value = next);
    widget.onChanged(next.toIso8601String());
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _pick,
    icon: const Icon(Icons.event_available_outlined),
    label: Text(_label()),
  );
}

class _DesignerAppSettingsPage extends StatefulWidget {
  const _DesignerAppSettingsPage({required this.onChooseMedia});
  final Future<Map<String, dynamic>?> Function() onChooseMedia;

  @override
  State<_DesignerAppSettingsPage> createState() => _DesignerAppSettingsPageState();
}

class _DesignerAppSettingsPageState extends State<_DesignerAppSettingsPage> {
  static String get _storageKey => ArkTenantScope.key('designer_splash_config');
  final _durationController = TextEditingController(text: '3');
  String _imageUrl = '';
  int _attachmentId = 0;
  String _fit = 'contain';
  double _imageScale = 1;
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        _imageUrl = (data['image_url'] ?? '').toString();
        _attachmentId = (data['attachment_id'] as num?)?.toInt() ?? 0;
        _enabled = data['enabled'] == true && _imageUrl.isNotEmpty;
        _durationController.text = ((data['duration_seconds'] as num?)?.toInt() ?? 3).toString();
        _imageScale = ((data['image_scale'] as num?)?.toDouble() ?? 1).clamp(.25, 2.0).toDouble();
        _fit = (data['fit'] ?? 'contain').toString();
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final seconds = int.tryParse(_durationController.text.trim());
    if (seconds == null || seconds < 1 || seconds > 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash duration must be between 1 and 15 seconds.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode({
        'enabled': _enabled && _imageUrl.isNotEmpty,
        'image_url': _imageUrl,
        'attachment_id': _attachmentId,
        'duration_seconds': seconds,
        'image_scale': _imageScale,
        'fit': _fit,
      }));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash settings saved on this device.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseImage() async {
    final media = await widget.onChooseMedia();
    if (!mounted || media == null) return;
    final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selected Media Library image has no URL.')),
      );
      return;
    }
    setState(() {
      _imageUrl = url;
      _attachmentId = (media['id'] as num?)?.toInt() ?? int.tryParse((media['id'] ?? '0').toString()) ?? 0;
    });
  }

  void _removeImage() => setState(() {
    _imageUrl = '';
    _attachmentId = 0;
  });

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final fit = switch (_fit) {
      'cover' => BoxFit.cover,
      'fill' => BoxFit.fill,
      _ => BoxFit.contain,
    };
    return Theme(
      data: ThemeData.light().copyWith(scaffoldBackgroundColor: Colors.white),
      child: Scaffold(
        key: const ValueKey('designer-app-settings-page'),
        backgroundColor: Colors.white,
        appBar: AppBar(title: const Text('App Settings')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              elevation: 0,
              color: const Color(0xFFF4F1F8),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Splash Screen · Live Preview', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Container(
                    height: 210,
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: _imageUrl.isEmpty
                        ? const Center(child: Text('Choose a WordPress image or GIF'))
                        : Center(
                            child: Transform.scale(
                              scale: _imageScale,
                              child: Image.network(
                                _imageUrl,
                                fit: fit,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  Text(_imageUrl.isEmpty ? 'No splash image selected' : 'WordPress attachment #$_attachmentId',
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable launch splash screen',
                style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(_imageUrl.isEmpty
                  ? 'Choose an uploaded image first. No built-in app logo will be shown.'
                  : 'Show only this uploaded image before the Home page opens.'),
              value: _enabled && _imageUrl.isNotEmpty,
              onChanged: _imageUrl.isEmpty ? null : (value) => setState(() => _enabled = value),
            ),
            OutlinedButton.icon(
              onPressed: _chooseImage,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose from WordPress Media Library'),
            ),
            if (_imageUrl.isNotEmpty)
              TextButton.icon(
                onPressed: _removeImage,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove splash image'),
              ),
            TextField(
              controller: _durationController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Splash duration (seconds)',
                helperText: '1 to 15 seconds',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _fit,
              decoration: const InputDecoration(labelText: 'Image display size'),
              items: const [
                DropdownMenuItem(value: 'contain', child: Text('Contain · show full image')),
                DropdownMenuItem(value: 'cover', child: Text('Cover · fill screen')),
                DropdownMenuItem(value: 'fill', child: Text('Fill · stretch to screen')),
              ],
              onChanged: (value) => setState(() => _fit = value ?? 'contain'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(child: Text('Image scale')),
              Text('${(_imageScale * 100).round()}%'),
            ]),
            Slider(
              min: .25,
              max: 2,
              divisions: 35,
              value: _imageScale,
              onChanged: (value) => setState(() => _imageScale = value),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: const Text('Save Splash Settings'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerGalleryMediaPreview extends StatefulWidget {
  const _DesignerGalleryMediaPreview({
    super.key, required this.imageUrls, required this.height, required this.radius,
    required this.autoplay, required this.interval, required this.fit,
  });
  final List<String> imageUrls;
  final double height;
  final double radius;
  final bool autoplay;
  final Duration interval;
  final String fit;
  @override
  State<_DesignerGalleryMediaPreview> createState() => _DesignerGalleryMediaPreviewState();
}

class _DesignerGalleryMediaPreviewState extends State<_DesignerGalleryMediaPreview> {
  late final PageController _controller;
  Timer? _timer;
  int _index = 0;
  @override
  void initState() { super.initState(); _controller = PageController(); _restartTimer(); }
  @override
  void didUpdateWidget(covariant _DesignerGalleryMediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoplay != widget.autoplay || oldWidget.interval != widget.interval || oldWidget.imageUrls.length != widget.imageUrls.length) _restartTimer();
  }
  void _restartTimer() {
    _timer?.cancel();
    if (!widget.autoplay || widget.imageUrls.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.imageUrls.length;
      _controller.animateToPage(next, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    });
  }
  @override
  void dispose() { _timer?.cancel(); _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity, height: widget.height,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius.clamp(0, 60).toDouble()),
      child: PageView.builder(
        controller: _controller, itemCount: widget.imageUrls.length,
        onPageChanged: (value) => setState(() => _index = value),
        itemBuilder: (_, index) => Image.network(
          widget.imageUrls[index],
          fit: widget.fit == 'cover' ? BoxFit.cover : BoxFit.contain,
          width: double.infinity, height: double.infinity, gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
        ),
      ),
    ),
  );
}
class _DesignerComponentEditor extends StatefulWidget {
  const _DesignerComponentEditor({
    required this.component,
    required this.onChanged,
    required this.onSave,
    required this.onDelete,
    required this.visualBuilder,
    required this.onChooseMedia,
    required this.pageConfig,
  });

  final DesignerComponent component;
  final VoidCallback onChanged;
  final Future<void> Function() onSave;
  final Future<void> Function() onDelete;
  final Widget Function() visualBuilder;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerComponentEditor> createState() => _DesignerComponentEditorState();
}

class _DesignerComponentEditorState extends State<_DesignerComponentEditor> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _addingChild = false;
  bool _savingNow = false;
  DesignerComponent get item => widget.component;

  Future<bool> _saveOnce() async {
    if (_savingNow) return false;
    setState(() => _savingNow = true);
    try {
      await widget.onSave();
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Component was not closed because save failed: ' + _friendlyDesignerError(error))),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _savingNow = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _title.text = item.title;
    _description.text = (item.properties['description'] ?? '').toString();
  }

  @override
  void dispose() { _title.dispose(); _description.dispose(); super.dispose(); }

  void _change(String key, dynamic value) {
    setState(() {
      item.properties[key] = value;
      // Keep the native Designer model and the published Shopping renderer in sync.
      const aliases = <String, String>{
        'background_color': 'section_background',
        'title_color': 'text_color',
        'height': 'height_px',
        'max_cross_axis_extent': 'max_width_px',
        'border_radius': 'corner_radius',
        'cross_axis_count': 'columns',
        'cross_aspect_ratio': 'card_aspect_ratio',
        'elevation': 'card_depth',
        'fixed_grid_view_count': 'limit',
        'arrows': 'show_arrows',
        'dots': 'show_dots',
        'pause': 'pause_on_interaction',
      };
      final alias = aliases[key];
      if (alias != null) item.properties[alias] = value;
      if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') {
        if (key == 'height') item.properties['promo_card_height'] = (value as num).toDouble().clamp(112, 240);
        if (key == 'promo_card_height') item.properties['height'] = value;
      }
      if (key == 'width') item.properties['width_pct'] = ((value as num).toDouble() * 100);
      if (key == 'autoplay_seconds') item.properties['interval_ms'] = ((value as num).toDouble() * 1000).round();
      if (key == 'fade') item.properties['transition'] = value == true ? 'fade' : 'slide';
      if (key == 'view_fraction') item.properties['card_width'] = value;
      if (key == 'enabled') item.enabled = value == true;
      if (key == 'main_axis_spacing' || key == 'cross_axis_spacing') {
        item.properties['item_gap'] = value;
      }
      if (key == 'parent_category_id') item.properties['category_id'] = value;
      if (key == 'source_id' && item.properties['source'] == 'category') {
        item.properties['category_id'] = value;
      }
      if (key == 'source_id' && item.properties['source'] == 'tag') {
        item.properties['tag_id'] = value;
      }
      if (key == 'show_all_categories') {
        item.properties['limit'] = value == true ? 100 : 8;
        item.properties['fixed_grid_view_count'] = item.properties['limit'];
      }
    });
    widget.onChanged();
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Card(
      elevation: 0,
      color: _designerSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: const BorderSide(color: _designerBorder)),
      child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerPurple)),
        const SizedBox(height: 10),
        ...children,
      ])),
    ),
  );

  Widget _slider(String label, String key, {double min = 0, double max = 300}) {
    final raw = (item.properties[key] as num?)?.toDouble() ?? min;
    final value = raw.clamp(min, max).toDouble();
    final decimals = (min < 0 || max <= 2.5) ? 2 : 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label)),
          Text(key == 'width'
              ? '${(value * 100).round()}%'
              : value.toStringAsFixed(decimals),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        Slider(
          value: value,
          min: min,
          max: max,
          // Pixel dimensions, spacing and elevation are integer-valued in the
          // WordPress schema. Prevent fractional values that PHP sanitizes
          // (for example card_depth 13.30 -> 13) before Publish verification.
          divisions: decimals == 0 ? (max - min).round().clamp(1, 1000) : null,
          activeColor: _designerPurple,
          onChanged: (next) => _change(key, decimals == 0 ? next.roundToDouble() : next),
        ),
      ]),
    );
  }

  Widget _switch(String label, String key) => SwitchListTile(
    contentPadding: EdgeInsets.zero, title: Text(label), activeColor: _designerPurple,
    value: key == 'enabled' ? item.enabled : item.properties[key] == true,
    onChanged: (value) {
      if (key == 'enabled') {
        setState(() {
          item.enabled = value;
          item.properties['visible'] = value;
        });
        widget.onChanged();
      } else {
        _change(key, value);
      }
    },
  );

  Widget _childrenPanel() {
    final children = (item.properties['children'] is List
            ? List<dynamic>.from(item.properties['children'] as List)
            : <dynamic>[])
        .where((value) {
          if (value is! Map) return false;
          final type = (value['type'] ?? 'image').toString().toLowerCase();
          return type == 'image' || type == 'video';
        })
        .toList();

    return _section('Children', [
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('designer-add-child-image'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              final source = (media['source_url'] ?? '').toString().trim();
              if (source.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('The selected media has no usable image URL.')),
                );
                return;
              }
              final updated = List<dynamic>.from(item.properties['children'] is List
                  ? item.properties['children'] as List
                  : const <dynamic>[]);
              final mime = (media['mime_type'] ?? 'image/jpeg').toString();
              updated.removeWhere((value) => value is! Map ||
                  !['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase()));
              updated.add(<String, dynamic>{
                'type': mime.startsWith('video/') ? 'video' : 'image',
                'attachment_id': media['id'],
                'image_url': mime.startsWith('video/') ? '' : source,
                'video_url': mime.startsWith('video/') ? source : '',
                'source_url': source,
                'mime_type': mime,
                'title': '',
                'alt_text': (media['alt_text'] ?? '').toString(),
                'active': true,
              });
              _change('children', updated);
            } catch (error) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not open WordPress Media Library: ' + _friendlyDesignerError(error))),
                );
              }
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
          icon: _addingChild
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add_photo_alternate_outlined),
          label: Text(_addingChild ? 'Opening Media Library…' : 'Add image from Media Library'),
        ),
      ),
      const SizedBox(height: 12),
      if (children.isEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          decoration: BoxDecoration(
            color: _designerField,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _designerBorder),
          ),
          child: const Column(children: [
            Icon(Icons.photo_library_outlined, size: 34, color: _designerMuted),
            SizedBox(height: 8),
            Text('No images added yet', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('Add images from your WordPress Media Library.', textAlign: TextAlign.center,
                style: TextStyle(color: _designerMuted, fontSize: 12)),
          ]),
        )
      else
        ...children.asMap().entries.map((entry) {
          final child = Map<String, dynamic>.from(entry.value as Map);
          final type = (child['type'] ?? 'image').toString().toLowerCase();
          final src = (child['image_url'] ?? child['video_url'] ?? child['source_url'] ?? '').toString();
          final customTitle = (child['title'] ?? '').toString().trim();
          return Card(
            key: ValueKey('designer-child-${item.id}-${entry.key}'),
            color: _designerField,
            elevation: 0,
            child: ListTile(
              onTap: () => _editChild(entry.key),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 58, height: 58,
                  child: src.isEmpty
                      ? const ColoredBox(color: _designerBorder, child: Icon(Icons.image_outlined))
                      : Image.network(src, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerBorder,
                              child: Icon(Icons.broken_image_outlined))),
                ),
              ),
              title: Text(customTitle.isEmpty ? 'Image ${entry.key + 1}' : customTitle,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(type == 'video' ? 'VIDEO' : 'IMAGE'),
              trailing: IconButton(
                tooltip: 'Delete image',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () {
                  final updated = List<dynamic>.from(item.properties['children'] as List? ?? const <dynamic>[]);
                  final matching = updated.where((value) => value is Map &&
                      ['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase())).toList();
                  if (entry.key < matching.length) {
                    final target = matching[entry.key];
                    updated.remove(target);
                    _change('children', updated);
                  }
                },
              ),
            ),
          );
        }),
      if (children.length > 1) ...[
        const SizedBox(height: 10),
        const Text('Reorder images', style: TextStyle(fontWeight: FontWeight.w800)),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          onReorder: (oldIndex, newIndex) {
            final updated = children.map((value) => Map<String, dynamic>.from(value as Map)).toList();
            if (newIndex > oldIndex) newIndex--;
            final moved = updated.removeAt(oldIndex);
            updated.insert(newIndex, moved);
            _change('children', updated);
          },
          children: children.asMap().entries.map((entry) => ListTile(
            key: ValueKey('child-order-${item.id}-${entry.key}'),
            leading: const Icon(Icons.drag_handle),
            title: Text((entry.value is Map && (entry.value as Map)['title']?.toString().trim().isNotEmpty == true)
                ? (entry.value as Map)['title'].toString()
                : 'Image ${entry.key + 1}'),
          )).toList(),
        ),
      ],
    ]);
  }

  Widget _titlePanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Title', [
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Title'),
          onChanged: (value) { item.title = value; widget.onChanged(); setState(() {}); },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Description'),
          onChanged: (value) => _change('description', value),
        ),
        _switch('Show Title', 'show_title'),
        const SizedBox(height: 8),
        const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
            ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
            ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
          ],
          selected: {['left', 'center', 'right'].contains((item.properties['title_text_align'] ?? 'left').toString()) ? (item.properties['title_text_align'] ?? 'left').toString() : 'left'},
          onSelectionChanged: (selection) => _change('title_text_align', selection.first),
        ),
        const SizedBox(height: 10),
        _slider('Title to Content Gap', 'title_bottom_spacing', min: 0, max: 60),
        _switch('Countdown Time', 'countdown_enabled'),
        if (item.properties['countdown_enabled'] == true) ...[
          _CountdownDateTimeSettings(
            initialValue: (item.properties['countdown_time'] ?? '').toString(),
            onChanged: (value) => _change('countdown_time', value),
          ),
          _slider('Countdown Size', 'countdown_size', min: 10, max: 40),
          const Text('Title + Countdown Layout', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
              ButtonSegment(value: 'center', label: Text('Centre'), icon: Icon(Icons.format_align_center)),
              ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ButtonSegment(value: 'stack', label: Text('Stack'), icon: Icon(Icons.view_agenda_outlined)),
            ],
            selected: {(item.properties['title_countdown_layout'] ?? 'left').toString()},
            onSelectionChanged: (selection) => _change('title_countdown_layout', selection.first),
          ),
          const Text('Countdown Position (Stack mode)', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left')),
              ButtonSegment(value: 'center', label: Text('Centre')),
              ButtonSegment(value: 'right', label: Text('Right')),
            ],
            selected: {['left', 'center', 'right'].contains((item.properties['countdown_alignment'] ?? 'left').toString()) ? (item.properties['countdown_alignment'] ?? 'left').toString() : 'left'},
            onSelectionChanged: (selection) => _change('countdown_alignment', selection.first),
          ),
          _colorChoice('Countdown Box Colour', 'countdown_background_color', const ['#51408F', '#202033', '#16734A', '#B23B32', '#1B6CA8', '#FFFFFF']),
          _colorChoice('Countdown Number Colour', 'countdown_text_color', const ['#FFFFFF', '#202033', '#51408F', '#16734A', '#B23B32', '#1B6CA8']),
          _colorChoice('Countdown Label Colour', 'countdown_label_color', const ['#EDE7F8', '#FFFFFF', '#202033', '#51408F', '#FFF0E6', '#E8F6F0']),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hide component when countdown ends'),
            value: item.properties['countdown_auto_hide'] != false,
            onChanged: (value) => _change('countdown_auto_hide', value),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _openTextStyle,
          icon: const Icon(Icons.text_format_rounded),
          label: const Text('Title Text Style'),
        ),
      ]),
    ],
  );

  Widget _openColorPanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Color', [
        _colorChoice('Background Color', 'background_color', const ['#FFFFFF', '#F7F7FA', '#F1ECFF', '#E8F6F0', '#FFF0E6', '#202033']),
        _colorChoice('Title Color', 'title_color', const ['#24212B', '#51408F', '#FFFFFF', '#B23B32', '#16734A']),
        _colorChoice('Text Color', 'text_color', const ['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A']),
      ]),
    ],
  );

  Widget _backgroundImageSettings() {
    final imageUrl = (item.properties['background_image_url'] ?? '').toString();
    final alignment = (item.properties['background_image_alignment'] ?? 'center').toString();
    final fit = (item.properties['background_image_fit'] ?? 'cover').toString();
    final screenWidth = MediaQuery.of(context).size.width;
    final marginWidth = ((item.properties['margin_left'] as num?)?.toDouble() ?? 0) + ((item.properties['margin_right'] as num?)?.toDouble() ?? 0);
    final paddingWidth = ((item.properties['padding_left'] as num?)?.toDouble() ?? 12) + ((item.properties['padding_right'] as num?)?.toDouble() ?? 12);
    final availableWidth = (screenWidth - marginWidth - paddingWidth).clamp(80, screenWidth);
    final widthFactor = ((item.properties['width'] as num?)?.toDouble() ?? 1).clamp(.2, 1.0);
    final maxExtent = (item.properties['max_cross_axis_extent'] as num?)?.toDouble();
    final cardWidth = (availableWidth * widthFactor).clamp(80, maxExtent ?? availableWidth).toDouble();
    final cardHeight = ((item.properties['height'] ?? item.properties['height_px']) as num?)?.toDouble() ?? 180;
    final recommendedWidth = (cardWidth * 2).round();
    final recommendedHeight = (cardHeight * 2).round();
    return _section('Background Image / GIF', [
      const Text(
        'Set an image or animated GIF behind this component. Child cards remain in front.',
        style: TextStyle(color: _designerMuted, fontSize: 12),
      ),
      const SizedBox(height: 8),
      if (imageUrl.isNotEmpty)
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(imageUrl, height: 110, width: double.infinity,
            fit: _designerBackgroundFit(fit),
            alignment: _designerBackgroundAlignment(alignment),
            errorBuilder: (_, __, ___) => const SizedBox(height: 80,
              child: Center(child: Icon(Icons.broken_image_outlined)))),
        ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          icon: const Icon(Icons.wallpaper_outlined),
          label: Text(imageUrl.isEmpty ? 'Choose Background' : 'Change Background'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              _change('background_image_url', media['source_url'] ?? '');
              _change('background_image_mime_type', media['mime_type'] ?? 'image/jpeg');
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
        )),
        if (imageUrl.isNotEmpty) ...[
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Remove background image',
            onPressed: () {
              _change('background_image_url', '');
              _change('background_image_mime_type', '');
            },
            icon: const Icon(Icons.delete_outline, color: Colors.red),
          ),
        ],
      ]),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: const ['top_left','top_center','top_right','center_left','center','center_right','bottom_left','bottom_center','bottom_right'].contains(alignment) ? alignment : 'center',
        decoration: const InputDecoration(labelText: 'Background Image Position'),
        items: const [
          DropdownMenuItem(value: 'top_left', child: Text('Top left')),
          DropdownMenuItem(value: 'top_center', child: Text('Top center')),
          DropdownMenuItem(value: 'top_right', child: Text('Top right')),
          DropdownMenuItem(value: 'center_left', child: Text('Center left')),
          DropdownMenuItem(value: 'center', child: Text('Center')),
          DropdownMenuItem(value: 'center_right', child: Text('Center right')),
          DropdownMenuItem(value: 'bottom_left', child: Text('Bottom left')),
          DropdownMenuItem(value: 'bottom_center', child: Text('Bottom center')),
          DropdownMenuItem(value: 'bottom_right', child: Text('Bottom right')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_alignment', value); },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: const ['cover','contain','fill','fit_width','fit_height'].contains(fit) ? fit : 'cover',
        decoration: const InputDecoration(labelText: 'Background Image Fit'),
        items: const [
          DropdownMenuItem(value: 'cover', child: Text('Cover (fill area)')),
          DropdownMenuItem(value: 'contain', child: Text('Contain (show full image)')),
          DropdownMenuItem(value: 'fill', child: Text('Stretch to fit')),
          DropdownMenuItem(value: 'fit_width', child: Text('Fit width')),
          DropdownMenuItem(value: 'fit_height', child: Text('Fit height')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_fit', value); },
      ),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: _designerField, borderRadius: BorderRadius.circular(10), border: Border.all(color: _designerBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Auto image size suggestion', style: TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
          const SizedBox(height: 4),
          Text('Estimated card size: ' + cardWidth.round().toString() + ' × ' + cardHeight.round().toString() + ' logical px.'),
          Text('Recommended upload: ' + recommendedWidth.toString() + ' × ' + recommendedHeight.toString() + ' px (2× resolution).'),
          const Text('Keep the same aspect ratio to reduce cropping.', style: TextStyle(color: _designerMuted, fontSize: 11)),
        ]),
      ),
    ]);
  }

  Widget _settingsPanel(List<String> layouts) => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Settings', [
        _switch('Component Status', 'enabled'),
        DropdownButtonFormField<String>(
          initialValue: layouts.contains(item.layout) ? item.layout : layouts.first,
          decoration: const InputDecoration(labelText: 'Layout'),
          items: layouts.map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              item.layout = value;
              final prefix = item.type.toLowerCase();
              final suffix = value.toLowerCase().replaceFirst('${prefix} ', '').replaceAll(' ', '_');
              if (item.type == 'More' && value == 'Ads Sliders') {
                item.properties['designer_component_type'] = 'ads_slider';
                item.properties['layout_variant'] = 'slider';
              } else {
                item.properties['designer_component_type'] = '${prefix}_${suffix}';
                item.properties['layout_variant'] = suffix;
              }
              if (item.type == 'Product') {
                if (suffix == 'details') {
                  item.properties['product_detail_component'] = true;
                } else {
                  item.properties.remove('product_detail_component');
                }
              }
              if (item.type == 'Banner') item.properties['type'] = item.properties['designer_component_type'];
              if (item.type == 'Category') item.properties['category_layout'] = suffix;
            });
            widget.onChanged();
          },
        ),
        if (item.type == 'Category') ...[
          _switch('Show All Categories', 'show_all_categories'),
          TextFormField(
            initialValue: (item.properties['parent_category_id'] ?? 0).toString(),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Parent Category ID (0 = all)'),
            onChanged: (value) => _change('parent_category_id', int.tryParse(value) ?? 0),
          ),
        ],
        if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') ...[
          _section('Ads Sliders · Campaign source', [
            _switch('Ads component ON / OFF', 'ads_enabled'),
            const Text('Only published, scheduled and product-eligible campaigns are shown.', style: TextStyle(fontSize: 12, color: _designerMuted)),
            _switch('Use all active campaigns', 'use_all_campaigns'),
            if (item.properties['use_all_campaigns'] != true)
              TextFormField(initialValue: ((item.properties['campaign_ids'] as List?) ?? const []).join(','),
                decoration: const InputDecoration(labelText: 'Campaign IDs (comma separated)', helperText: 'Enter selected WordPress campaign IDs'),
                keyboardType: TextInputType.number,
                onChanged: (value) => _change('campaign_ids', value.split(',').map((part) => int.tryParse(part.trim())).whereType<int>().where((id) => id > 0).toList())),
            _switch('Show Trending Items with ads', 'show_trending_items'),
            DropdownButtonFormField<String>(initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(item.properties['trending_source']) ? item.properties['trending_source'] : 'best_selling',
              decoration: const InputDecoration(labelText: 'Trending product source'),
              items: const [DropdownMenuItem(value:'best_selling',child:Text('Best Selling')),DropdownMenuItem(value:'new_arrivals',child:Text('New Arrivals')),DropdownMenuItem(value:'featured',child:Text('Featured')),DropdownMenuItem(value:'sale',child:Text('On Sale'))],
              onChanged:(value){if(value!=null)_change('trending_source',value);}),
            _slider('Trending product count', 'trending_limit', min: 1, max: 12),
            _switch('Automatic slide', 'promo_autoplay'),
            _switch('Use Promo campaign auto-slide speed', 'use_campaign_speed'),
            _slider('App slide interval (ms)', 'promo_interval_ms', min: 1800, max: 9000),
            _switch('Show navigation arrows', 'show_arrows'),
            _switch('Show slide dots', 'show_dots'),
            DropdownButtonFormField<String>(
              initialValue: const ['contain','cover'].contains(item.properties['promo_image_fit']) ? item.properties['promo_image_fit'] : 'contain',
              decoration: const InputDecoration(labelText: 'Product image fit'),
              items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full product image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill image area'))],
              onChanged: (value) { if (value != null) _change('promo_image_fit', value); },
            ),
            _switch('Show campaign heading', 'show_campaign_heading'),
            _colorChoice('Campaign Heading Colour', 'campaign_heading_color', const ['#51408F','#202033','#16734A','#B23B32','#FFFFFF']),
            _switch('Show product image', 'show_product_image'),
            _switch('Show AD badge', 'show_ad_badge'),
            _switch('Show product title', 'show_product_title'),
            _switch('Show product price', 'show_product_price'),
            _switch('Show discount', 'show_discount'),
            _switch('Show original price', 'show_original_price'),
            _switch('Include random product picks', 'include_random_products'),
            if (item.properties['include_random_products'] == true)
              _slider('Random product count', 'random_product_count', min: 1, max: 12),
          ]),
        ],
        if (item.type == 'Product') ...[
          if (item.layout.toLowerCase().contains('gallery')) ...[
            _section('Product Gallery Settings', [
              _switch('Show image gallery', 'show_gallery'),
              _switch('Automatic image slider', 'gallery_autoplay'),
              if (item.properties['gallery_autoplay'] == true)
                _slider('Image slider interval (seconds)', 'gallery_interval_seconds', min: 1, max: 15),
              _slider('Gallery image height', 'gallery_height', min: 180, max: 700),
              DropdownButtonFormField<String>(
                initialValue: ['contain', 'cover'].contains((item.properties['gallery_fit'] ?? 'contain').toString()) ? (item.properties['gallery_fit'] ?? 'contain').toString() : 'contain',
                decoration: const InputDecoration(labelText: 'Gallery image fit'),
                items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill area'))],
                onChanged: (value) { if (value != null) _change('gallery_fit', value); },
              ),
              _switch('Show image dots', 'show_dots'),
              _switch('Show image number', 'show_image_count'),
              _switch('Allow full-screen zoom', 'allow_zoom'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('details')) ...[
            _section('Product Title & Price', [
              _switch('Show product title', 'show_title'),
              _slider('Title font size', 'title_font_size', min: 14, max: 42),
              _switch('Show price', 'show_price'),
              _switch('Show sale price', 'show_sale_price'),
              _switch('Show regular price', 'show_regular_price'),
              _switch('Show discount percentage', 'show_discount'),
              _slider('Price font size', 'price_font_size', min: 16, max: 40),
            ]),
            _section('Product Actions', [
              _switch('Show Wishlist', 'show_wishlist'),
              _switch('Show Share', 'show_share'),
              _switch('Show Add to Cart', 'show_add_to_cart'),
              _switch('Show Buy Now', 'show_buy_now'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('description')) ...[
            _section('Description Settings', [
              _switch('Show description', 'show_description'),
              _slider('Description text size', 'description_font_size', min: 10, max: 28),
              _slider('Characters before Read more', 'description_max_chars', min: 20, max: 500),
              _switch('Show images inside description', 'show_description_images'),
              TextFormField(initialValue: (item.properties['read_more_label'] ?? 'Read more').toString(), decoration: const InputDecoration(labelText: 'Read more button label'), onChanged: (value) => _change('read_more_label', value)),
              TextFormField(initialValue: (item.properties['read_less_label'] ?? 'Read less').toString(), decoration: const InputDecoration(labelText: 'Read less button label'), onChanged: (value) => _change('read_less_label', value)),
            ]),
          ],
          if (item.layout.toLowerCase().contains('attributes')) ...[
            _section('Product Information Fields', [
              _switch('Show SKU', 'show_sku'),
              _switch('Show Category', 'show_category'),
              _switch('Show Vendor', 'show_vendor'),
              _switch('Show GST / Tax', 'show_gst'),
              _switch('Show Weight', 'show_weight'),
              _switch('Show Stock status and quantity', 'show_stock'),
              _switch('Show product attributes', 'show_attributes'),
            ]),
          ],
          if (!item.layout.toLowerCase().contains('gallery') &&
              !item.layout.toLowerCase().contains('details') &&
              !item.layout.toLowerCase().contains('description') &&
              !item.layout.toLowerCase().contains('attributes')) ...[
            _section('Home Product Card Settings', [
              _switch('Show product image', 'show_product_image'),
              _slider('Product image height', 'product_image_height', min: 72, max: 360),
              _switch('Show product title', 'show_product_title'),
              _switch('Show product price', 'show_product_price'),
              _switch('Show discount percentage', 'show_product_discount'),
              _switch('Show Wishlist button', 'show_wishlist'),
              _switch('Show Share button', 'show_share'),
              _switch('Show Add to Cart button', 'show_add_to_cart'),
            ]),
            DropdownButtonFormField<String>(
              initialValue: (item.properties['source'] ?? 'latest').toString() == 'on_sale'
                  ? 'sale'
                  : (item.properties['source'] ?? 'latest').toString(),
              decoration: const InputDecoration(labelText: 'Product source'),
              items: const [
                DropdownMenuItem(value: 'latest', child: Text('Latest')),
                DropdownMenuItem(value: 'new_arrival', child: Text('New Arrival')),
                DropdownMenuItem(value: 'featured', child: Text('Featured')),
                DropdownMenuItem(value: 'category', child: Text('Category')),
                DropdownMenuItem(value: 'tag', child: Text('Product Tag')),
                DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                DropdownMenuItem(value: 'wishlist', child: Text('Wishlist')),
                DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                DropdownMenuItem(value: 'top_rated', child: Text('Top Rated')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() { item.properties['source'] = value; item.properties['source_id'] = 0; });
                widget.onChanged();
              },
            ),
            if (['category','tag'].contains(item.properties['source']))
              TextFormField(initialValue: (item.properties['source_id'] ?? 0).toString(), keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: '${item.properties['source'] == 'tag' ? 'Tag' : 'Category'} ID'),
                onChanged: (value) => _change('source_id', int.tryParse(value) ?? 0)),
          ],
        ],
      ]),
      _childrenPanel(),
      if (item.layout.toLowerCase().contains('grid') ||
          item.layout.toLowerCase().contains('slider') ||
          item.layout.toLowerCase().contains('scroll'))
        _backgroundImageSettings(),
    ],
  );

  Widget _stylePanel() {
    if (item.type != 'Banner') {
      return ListView(padding: const EdgeInsets.all(14), children: [
        _section('Style', [
          if (item.type == 'More') ...[
            DropdownButtonFormField<String>(
              initialValue: const ['premium','minimal','compact','custom'].contains(item.properties['ads_style']) ? item.properties['ads_style'] : 'premium',
              decoration: const InputDecoration(labelText: 'Ads Card Style'),
              items: const [
                DropdownMenuItem(value: 'premium', child: Text('Premium · soft elevation')),
                DropdownMenuItem(value: 'minimal', child: Text('Minimal · clean flat')),
                DropdownMenuItem(value: 'compact', child: Text('Compact · tight spacing')),
                DropdownMenuItem(value: 'custom', child: Text('Custom · use my values')),
              ],
              onChanged: (value) { if (value != null) _change('ads_style', value); },
            ),
            _slider('Product title font size', 'product_title_font_size', min: 10, max: 24),
            _slider('Product price font size', 'price_font_size', min: 10, max: 26),
            _colorChoice('Promo Card Background', 'promo_card_background', const ['#FFFFFF','#F7F7FA','#F1ECFF','#202033']),
            _colorChoice('AD Badge Background', 'promo_badge_background', const ['#51408F','#16734A','#B23B32','#202033']),
            _colorChoice('AD Badge Text', 'promo_badge_text', const ['#FFFFFF','#202033']),
            _colorChoice('Promo Price Color', 'promo_price_color', const ['#16734A','#51408F','#202033','#B23B32']),
            _colorChoice('Product Title Colour', 'product_title_color', const ['#24212B','#51408F','#FFFFFF','#16734A','#B23B32']),
            _colorChoice('Image Area Background', 'image_background_color', const ['#F5F3F8','#FFFFFF','#EDEAF2','#202033']),
            TextFormField(initialValue: (item.properties['ad_label'] ?? 'Ad').toString(), decoration: const InputDecoration(labelText: 'Ad label'), onChanged: (value) => _change('ad_label', value)),
          ],
          _switch('Italic', 'italic'),
          _slider('Font Size', 'title_font_size', min: 8, max: 72),
          _slider('Letter Spacing', 'letter_spacing', min: 0, max: 20),
          _slider('Word Spacing', 'word_spacing', min: 0, max: 30),
          OutlinedButton.icon(onPressed: _openTextStyle, icon: const Icon(Icons.font_download_outlined), label: Text('Font Family: ${item.properties['font_family'] ?? 'Roboto'}')),
        ]),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(14), children: [
      _section('Banner Style', [
        _switch('Control', 'control'),
        _switch('Autoplay', 'autoplay'),
        if (item.properties['autoplay'] == true) _slider('Autoplay interval (seconds)', 'autoplay_seconds', min: 2, max: 15),
        _slider('View Fraction', 'view_fraction', min: .4, max: 1),
        _switch('Fade', 'fade'),
        _switch('Pause on touch', 'pause'),
        _switch('Dot', 'dots'),
        _switch('Arrow', 'arrows'),
      ]),
    ]);
  }

  Future<void> _showComponentJson() async {
    final json = const JsonEncoder.withIndent('  ').convert(item.toPublishedSection());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(children: [
                const Expanded(child: Text('Live Component JSON', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
                IconButton(
                  tooltip: 'Copy JSON',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    // Clipboard is supplied by Flutter services without a plugin.
                    Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(item.toPublishedSection())));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Component JSON copied')));
                  },
                ),
                IconButton(
                  tooltip: 'Close JSON preview',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SelectableText(json, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openTextStyle() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerTextStylePage(
        properties: Map<String, dynamic>.from(item.properties),
      )),
    );
    if (result != null) {
      setState(() => item.properties.addAll(result));
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final layouts = _GlowHitDesignerPageState._layoutTypes[item.type] ?? const <String>['Existing section'];
    return Theme(
      data: ThemeData(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light, surface: _designerSurface),
        scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
        cardTheme: const CardThemeData(color: _designerSurface, surfaceTintColor: Colors.transparent),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _designerField,
          labelStyle: const TextStyle(color: _designerMuted),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _designerBorder)),
        ),
      ),
      child: DefaultTabController(
        length: 7,
        child: Scaffold(
          backgroundColor: _designerBackground,
          appBar: AppBar(
            title: Text(item.type, maxLines: 1, overflow: TextOverflow.ellipsis),
            titleSpacing: 12,
            actions: [
              IconButton(
                tooltip: 'View live component JSON',
                icon: const Icon(Icons.data_object_rounded),
                onPressed: _showComponentJson,
              ),
              IconButton(
                tooltip: 'Delete component',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () async { await widget.onDelete(); if (context.mounted) Navigator.pop(context); },
              ),
              TextButton(
                onPressed: _savingNow ? null : () async {
                  final saved = await _saveOnce();
                  if (saved && context.mounted) Navigator.pop(context);
                },
                child: Text(_savingNow ? 'Saving…' : 'Done'),
              ),
            ],
          ),
          body: Column(children: [
            // Full-width editing canvas: render with the same viewport width as
            // Shopping Home. Avoid FittedBox(scaleDown), which shrank components
            // to their intrinsic width and left the preview surrounded by blank bars.
            Expanded(
              flex: 5,
              child: ColoredBox(
                color: _designerBackground,
                child: LayoutBuilder(
                  builder: (context, constraints) => SizedBox(
                    width: constraints.maxWidth,
                    child: ClipRect(child: widget.visualBuilder()),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: _designerPurple,
              unselectedLabelColor: _designerMuted,
              indicatorColor: _designerPurple,
              tabs: [
                Tab(text: 'Color'),
                Tab(text: 'Title'),
                Tab(text: 'Padding'),
                Tab(text: 'Margin'),
                Tab(text: 'Dimension'),
                Tab(text: 'Settings'),
                Tab(text: 'Style'),
              ],
            ),
            Expanded(
              flex: 6,
              child: TabBarView(children: [
                _openColorPanel(),
                _titlePanel(),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Padding', [
                    _slider('Top', 'padding_top'), _slider('Bottom', 'padding_bottom'),
                    _slider('Right', 'padding_right'), _slider('Left', 'padding_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Margin', [
                    _slider('Top', 'margin_top'), _slider('Bottom', 'margin_bottom'),
                    _slider('Right', 'margin_right'), _slider('Left', 'margin_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Dimension', [
                    _slider('Height', 'height', min: 40, max: 500),
                    _slider('Width', 'width', min: .05, max: 1),
                    if (item.properties['designer_component_type'] == 'ads_slider') ...[
                      const Divider(),
                      const Text('Ads Card Dimensions', style: TextStyle(fontWeight: FontWeight.w800)),
                      _slider('Horizontal card width (px)', 'promo_card_width', min: 260, max: 1200),
                      _slider('Horizontal card height (px)', 'promo_card_height', min: 112, max: 240),
                      _slider('Product image width (px)', 'promo_image_size', min: 72, max: 220),
                      _slider('Card inner horizontal padding', 'card_padding_horizontal', min: 0, max: 40),
                      _slider('Card inner vertical padding', 'card_padding_vertical', min: 0, max: 40),
                      _slider('Campaign card gap', 'cross_axis_spacing', min: 0, max: 32),
                    ],
                    _slider('Max Cross Axis Extent', 'max_cross_axis_extent', min: 80, max: 600),
                    _slider('Main Axis Spacing', 'main_axis_spacing', max: 60),
                    _slider('Cross Axis Spacing', 'cross_axis_spacing', max: 60),
                    _slider('Horizontal Side Gap', 'horizontal_spacing', max: 48),
                    _slider('Border Radius', 'border_radius', max: 60),
                    _switch('Horizontal', 'horizontal'),
                    _slider('Cross Axis Count', 'cross_axis_count', min: 1, max: 6),
                    _slider('Cross Aspect Ratio', 'cross_aspect_ratio', min: .4, max: 2.5),
                    _slider('Elevation', 'elevation', max: 20),
                    _slider('Fixed Grid View Count', 'fixed_grid_view_count', min: 1, max: 40),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: const ['stretch', 'left', 'center', 'right'].contains((item.properties['alignment'] ?? 'center').toString())
                          ? (item.properties['alignment'] ?? 'center').toString()
                          : 'center',
                      decoration: const InputDecoration(labelText: 'Section Alignment'),
                      items: const [
                        DropdownMenuItem(value: 'stretch', child: Text('Full Width / Stretch')),
                        DropdownMenuItem(value: 'left', child: Text('Left')),
                        DropdownMenuItem(value: 'center', child: Text('Center')),
                        DropdownMenuItem(value: 'right', child: Text('Right')),
                      ],
                      onChanged: (value) { if (value != null) _change('alignment', value); },
                    ),
                  ]),
                ]),
                _settingsPanel(layouts),
                _stylePanel(),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _editChild(int index) async {
    final rows = item.properties['children'] is List ? List<dynamic>.from(item.properties['children'] as List) : <dynamic>[];
    if (index < 0 || index >= rows.length || rows[index] is! Map) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerChildEditPage(
        child: Map<String, dynamic>.from(rows[index] as Map),
        onChooseMedia: widget.onChooseMedia,
        pageConfig: Map<String, dynamic>.from(widget.pageConfig),
      )),
    );
    if (result == null) return;
    if (result['_delete'] == true) {
      rows.removeAt(index);
    } else {
      rows[index] = result;
    }
    _change('children', rows);
  }

  Future<void> _pickCustomColor(String key) async {
    final current = (item.properties[key] ?? '#FFFFFF').toString();
    final controller = TextEditingController(text: current);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Custom color'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'HEX color',
                hintText: '#RRGGBB or #AARRGGBB',
                prefixIcon: Icon(Icons.color_lens_outlined),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Enter any HEX color, including transparency with 8 digits.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Apply')),
        ],
      ),
    );
    controller.dispose();
    if (selected == null || !mounted) return;
    final normalized = selected.toUpperCase();
    if (!RegExp(r'^#(?:[0-9A-F]{6}|[0-9A-F]{8})
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectMedia() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      final mime = (media['mime_type'] ?? '').toString().toLowerCase();
      final isVideo = (media['media_type'] ?? '').toString() == 'video' || mime.startsWith('video/');
      setState(() {
        child['type'] = isVideo ? 'video' : 'image';
        child['media_type'] = isVideo ? 'video' : 'image';
        child['attachment_id'] = media['id'];
        child['media_url'] = url;
        child['image_url'] = isVideo ? '' : url;
        child['video_url'] = isVideo ? url : '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? (isVideo ? 'video/mp4' : 'image/jpeg');
        child['alt_text'] = media['alt_text'] ?? '';
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mediaUrl = <dynamic>[
      child['media_url'], child['video_url'], child['image_url'],
      child['source_url'], child['url'],
    ].map((value) => (value ?? '').toString().trim())
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: mediaUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : DesignerBannerMedia(
                          url: mediaUrl,
                          mediaType: (child['media_type'] ?? child['type'] ?? 'image').toString(),
                          fit: (child['fit'] ?? 'contain').toString(),
                          autoplay: child['autoplay'] == true,
                          loop: child['loop'] != false,
                        ),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectMedia,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image / video'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
).hasMatch(normalized)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use HEX format #RRGGBB or #AARRGGBB.')),
      );
      return;
    }
    _change(key, normalized);
  }

  Widget _colorChoice(String title, String key, List<String> choices) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: choices.map((hex) => InkWell(
        onTap: () => _change(key, hex),
        child: Container(width: 32, height: 32, decoration: BoxDecoration(
          color: Color(int.parse(hex.substring(1), radix: 16) | (hex.length == 9 ? 0 : 0xFF000000)),
          shape: BoxShape.circle,
          border: Border.all(color: item.properties[key] == hex ? _designerPurple : Colors.grey.shade400, width: item.properties[key] == hex ? 3 : 1),
        )),
      )).toList()),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _pickCustomColor(key),
          icon: const Icon(Icons.colorize_rounded, size: 18),
          label: const Text('Choose custom color'),
        ),
      ),
    ]),
  );
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectImage() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      setState(() {
        child['type'] = 'image';
        child['attachment_id'] = media['id'];
        child['image_url'] = url;
        child['video_url'] = '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? 'image/jpeg';
        child['alt_text'] = media['alt_text'] ?? '';
        // Media Library titles are metadata only. The user may enter a title
        // manually, but selecting/replacing an image always clears it.
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = (child['image_url'] ?? child['source_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: imageUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : Image.network(imageUrl, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerField,
                              child: Center(child: Icon(Icons.broken_image_outlined, size: 42)))),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectImage,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
, caseSensitive: false).hasMatch(url);
      return (kind == 'image' || kind.startsWith('image/') || isVideo) && url.isNotEmpty;
    }).map((child) {
      final normalized = Map<String, dynamic>.from(child);
      final url = <dynamic>[
        normalized['media_url'], normalized['video_url'], normalized['image_url'],
        normalized['source_url'], normalized['url'], normalized['src'],
      ].map((value) => (value ?? '').toString().trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      final kind = (normalized['type'] ?? normalized['media_type'] ?? normalized['mime_type'] ?? 'image').toString().toLowerCase();
      final isVideo = kind == 'video' || kind.startsWith('video/') ||
          RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?
    final fallbackImage = (properties['image_url'] ?? properties['background_image_url'] ?? '').toString();
    if (imageChildren.isEmpty && fallbackImage.isNotEmpty) {
      imageChildren.add({'image_url': fallbackImage, 'title': component.title, 'active': true});
    }
    final layoutSpec = DesignerLayoutSpec.fromMap(
      properties,
      defaultMaxCrossAxisExtent: component.type == 'Category'
          ? 180
          : component.type == 'Product'
              ? 174
              : null,
    );
    final height = layoutSpec.height;
    final columns = layoutSpec.crossAxisCount;
    final gap = layoutSpec.crossAxisSpacing;
    final mainGap = layoutSpec.mainAxisSpacing;
    final radius = layoutSpec.borderRadius;
    final childElevation = layoutSpec.elevation;
    final maxChildWidth = layoutSpec.maxCrossAxisExtent ?? (component.type == 'Category' ? 180 : component.type == 'Product' ? 174 : double.infinity);
    final margin = mediaOnly ? EdgeInsets.zero : layoutSpec.margin;
    final padding = mediaOnly ? EdgeInsets.zero : layoutSpec.padding;
    final isBanner = component.type == 'Banner';
    final isAdsSlider = component.type == 'More' && properties['designer_component_type'] == 'ads_slider';
    final isProduct = component.type == 'Product';
    final isCategory = component.type == 'Category';
    final layout = component.layout.toLowerCase();
    final productPreviewLayout = resolveNativeProductPreviewLayout(properties, layout);
    final isSlider = layout.contains('slider');
    final isScroll = layout.contains('scroll') || isSlider;
    final isList = layout.contains('list');
    final previewLimit = layoutSpec.fixedGridViewCount;
    final productSource = (properties['source'] ?? 'latest').toString();
    final sourceId = ((properties['source_id'] ?? properties['category_id'] ?? properties['tag_id']) as num?)?.toInt() ?? 0;
    final productItems = previewProducts.where((product) {
      if (productSource == 'featured') return product['is_featured'] == true;
      if (productSource == 'on_sale' || productSource == 'sale') return product['on_sale'] == true;
      if (productSource == 'category' && sourceId > 0) {
        final ids = product['categories'] is List
            ? (product['categories'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'tag' && sourceId > 0) {
        final ids = product['tags'] is List
            ? (product['tags'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'wishlist') return false;
      return true;
    }).toList();
    // Never substitute all products when a selected source/filter has no
    // matches; the Designer preview must show the same selection as Home.
    final visibleProductItems = productItems.take(previewLimit).toList();
    final parentCategoryId = ((properties['parent_category_id'] ?? properties['category_id']) as num?)?.toInt() ?? 0;
    final categoryPreviewLimit = properties['show_all_categories'] == true ? 100 : previewLimit;
    final categoryItems = previewCategories.where((category) {
      if (properties['show_all_categories'] == true || parentCategoryId <= 0) return true;
      return (category['parent'] as num?)?.toInt() == parentCategoryId;
    }).take(categoryPreviewLimit).toList();

    // Media-only property preview: show actual Banner, Product and
    // Category images without decorative card shells, labels, prices or actions.
    Widget imageTile(
      Map<String, dynamic> child, {
      double? tileWidth,
      String fit = 'contain',
    }) {
      final url = <dynamic>[
        child['media_url'], child['video_url'], child['image_url'],
        child['source_url'], child['url'], child['src'],
      ].map((value) => (value ?? '').toString().trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      final rawKind = (child['type'] ?? child['media_type'] ?? child['mime_type'] ?? '').toString().toLowerCase();
      final isVideo = rawKind == 'video' || rawKind.startsWith('video/') ||
          RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?$', caseSensitive: false).hasMatch(url);
      return SizedBox(
        width: tileWidth,
        height: height.clamp(40, 500).toDouble(),
        child: DesignerBannerMedia(
          url: url,
          mediaType: isVideo ? 'video' : 'image',
          fit: fit,
          autoplay: child['autoplay'] == true || properties['autoplay_video'] == true,
          loop: child['loop'] != false,
        ),
      );
    }

        Widget productTile(Map<String, dynamic> product, {double? tileWidth}) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final first = images.isNotEmpty && images.first is Map
          ? Map<String, dynamic>.from(images.first as Map)
          : <String, dynamic>{};
      final imageUrl = (first['thumbnail'] ?? first['src'] ?? '').toString();
      final imageHeight = ((properties['product_image_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
      final prices = product['prices'] is Map ? product['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final currency = (prices['currency_symbol'] ?? '₹').toString();
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final priceText = prices.isEmpty
          ? (product['price_html'] ?? product['price'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '$currency${(rawPrice / divisor).toStringAsFixed(minor)}';
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final discount = regularRaw > saleRaw && regularRaw > 0 ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final showImage = properties['show_product_image'] != false;
      final showTitle = properties['show_product_title'] != false;
      final showPrice = properties['show_product_price'] != false;
      final showDiscount = properties['show_product_discount'] != false;
      final showWishlist = properties['show_wishlist'] != false;
      final showShare = properties['show_share'] != false;
      final showAddToCart = properties['show_add_to_cart'] != false;
      if (mediaOnly) {
        return SizedBox(
          width: tileWidth,
          height: imageHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty
                ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(
                    imageUrl,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    cacheWidth: imageCacheWidth,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                  ),
          ),
        );
      }
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (showImage) SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(imageUrl, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
          )),
          if (showTitle) Padding(padding: const EdgeInsets.fromLTRB(8, 7, 8, 2), child: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
          if (showPrice) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text(priceText, style: const TextStyle(fontWeight: FontWeight.w800, color: _designerPurple))),
          if (showDiscount && discount > 0) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text('$discount% OFF', style: const TextStyle(color: Color(0xFF16734A), fontSize: 11, fontWeight: FontWeight.w700))),
          if (showWishlist || showShare || showAddToCart) Padding(padding: const EdgeInsets.fromLTRB(6, 2, 6, 7), child: Wrap(spacing: 4, runSpacing: 2, children: [
            if (showWishlist) IconButton(tooltip: 'Wishlist preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 18)),
            if (showShare) IconButton(tooltip: 'Share preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 18)),
            if (showAddToCart) OutlinedButton(onPressed: onEdit, style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact), child: const Text('ADD TO CART', style: TextStyle(fontSize: 10))),
          ])),
        ]),
      );
    }

    Widget categoryTile(Map<String, dynamic> category, {double? tileWidth}) {
      final image = category['image'] is Map ? Map<String, dynamic>.from(category['image'] as Map) : <String, dynamic>{};
      final url = (image['src'] ?? category['image_url'] ?? category['thumbnail'] ?? '').toString();
      final imageHeight = height.clamp(40, 500).toDouble();
      final showTitle = properties['show_category_title'] != false && properties['show_title'] != false;
      final showCount = properties['show_category_count'] == true;
      final name = (category['name'] ?? 'Category').toString();
      final count = (category['count'] as num?)?.toInt();
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
            child: url.isEmpty ? const Center(child: Icon(Icons.category_outlined, size: 32))
                : Image.network(url, width: double.infinity, height: double.infinity, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined))),
          )),
          if (!mediaOnly && showTitle) Padding(padding: const EdgeInsets.only(top: 6, left: 6, right: 6), child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(color: titleColor, fontSize: (properties['category_title_font_size'] as num?)?.toDouble() ?? 12, fontWeight: FontWeight.w600))),
          if (!mediaOnly && showCount && count != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('$count items', textAlign: TextAlign.center, style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 10))),
        ]),
      );
    }

    Widget productRolePreview() {
      if (previewProducts.isEmpty) {
        return SizedBox(
          height: height.clamp(120, 500).toDouble(),
          child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              previewCatalogLoading ? 'Loading live product preview…' :
                  (previewCatalogError ?? 'No WooCommerce product is available for preview.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12),
            ),
            if (!previewCatalogLoading)
              TextButton.icon(
                onPressed: _loadPreviewCatalog,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry preview data'),
              ),
          ])),
        );
      }
      if (productPreviewLayout.contains('gallery') && properties['show_gallery'] == false) {
        return const SizedBox.shrink();
      }
      final sample = <String, dynamic>{...previewProducts.first, ...previewProductMetadata};
      final sampleImages = sample['images'] is List ? sample['images'] as List : const [];
      final imageUrls = sampleImages.whereType<Map>()
          .map((image) => (image['thumbnail'] ?? image['src'] ?? '').toString())
          .where((url) => url.isNotEmpty).toList();
      if (mediaOnly) {
        final previewHeight = ((properties['gallery_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
        if (imageUrls.length > 1) {
          return _DesignerGalleryMediaPreview(
            key: ValueKey('designer-gallery-media-' + component.id),
            imageUrls: imageUrls,
            height: previewHeight,
            radius: radius,
            autoplay: (properties['auto_slide'] ?? properties['gallery_autoplay']) == true,
            interval: Duration(milliseconds: ((properties['auto_slide_interval_ms'] as num?)?.toInt() ?? ((((properties['gallery_interval_seconds'] as num?)?.toDouble() ?? 3) * 1000).round())).clamp(1000, 15000)),
            fit: (properties['gallery_fit'] ?? 'contain').toString(),
          );
        }
        return SizedBox(
          width: double.infinity,
          height: previewHeight,
          child: imageUrls.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 42))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
                  child: Image.network(imageUrls.first, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
                ),
        );
      }
      final prices = sample['prices'] is Map ? sample['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final amount = prices.isEmpty
          ? (sample['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '${prices['currency_symbol'] ?? '₹'}${(rawPrice / divisor).toStringAsFixed(minor)}';
      final sampleName = (sample['name'] ?? 'Product title').toString();
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final regularAmount = regularRaw > 0
          ? '${prices['currency_symbol'] ?? '₹'}${(regularRaw / divisor).toStringAsFixed(minor)}'
          : '';
      final discountPercent = regularRaw > saleRaw && regularRaw > 0
          ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final description = decodeDesignerHtmlEntities(
        (sample['description'] ?? sample['short_description'] ?? '')
            .toString().replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
      final descriptionLimit = ((properties['description_max_chars'] as num?)?.toInt() ?? 100).clamp(20, 2000).toInt();
      final galleryFit = (properties['gallery_fit'] ?? 'contain').toString() == 'cover'
          ? BoxFit.cover : BoxFit.contain;
      // Product-page roles are independent sections. Do not wrap Gallery,
      // Description, Attributes and other roles in one shared card surface.
      final previewCard = Container(
        key: ValueKey('designer-native-product-role-preview-$productPreviewLayout'),
        width: double.infinity,
        padding: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: bg == Colors.white ? Colors.transparent : bg,
          borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (productPreviewLayout.contains('gallery')) ...[
            SizedBox(
              height: (properties['gallery_height'] as num?)?.toDouble() ?? height.clamp(140, 360).toDouble(),
              width: double.infinity,
              child: imageUrls.isEmpty
                  ? const Icon(Icons.image_outlined, size: 48)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(radius.clamp(0, 24).toDouble()),
                      child: Image.network(imageUrls.first, fit: galleryFit,
                        cacheWidth: imageCacheWidth, gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        loadingBuilder: (context, child, progress) => progress == null ? child : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 48)),
                    ),
            ),
            if (properties['show_dots'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 8), child: Center(
                child: Text(List.generate(imageUrls.length, (index) => index == 0 ? '●' : '○').join('  '),
                  style: TextStyle(color: _designerPurple.withValues(alpha: .8))),
              )),
            if (properties['show_image_count'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 4), child: Center(child: Text('1 / ${imageUrls.length}', style: const TextStyle(color: _designerMuted, fontSize: 11)))),
          ] else if (productPreviewLayout.contains('description')) ...[
            if (properties['show_description'] != false) ...[
              Text((properties['section_title'] ?? 'Product description').toString(),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
              const SizedBox(height: 7),
              Text(description.isEmpty ? 'Product description from WooCommerce' :
                  (description.length > descriptionLimit
                      ? '${description.substring(0, descriptionLimit)}…'
                      : description),
                style: TextStyle(fontSize: (properties['description_font_size'] as num?)?.toDouble() ?? 14, height: 1.45, color: titleColor)),
              if (description.length > ((properties['description_max_chars'] as num?)?.toInt() ?? 100))
                Text((properties['read_more_label'] ?? 'Read more').toString(),
                  style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
            ],
            if (properties['show_description_images'] != false)
              for (final match in RegExp(r'''<img[^>]+src=["']([^"']+)["']''', caseSensitive: false).allMatches((sample['description'] ?? '').toString()))
                if ((match.group(1) ?? '').startsWith('http'))
                  Padding(padding: const EdgeInsets.only(top: 8), child: Image.network(match.group(1)!,
                    height: 100, width: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink())),
          ] else if (productPreviewLayout.contains('attributes')) ...[
            Text((properties['section_title'] ?? 'Product information').toString(), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            for (final entry in <MapEntry<String, String>>[
              if (properties['show_sku'] != false && (sample['sku'] ?? '').toString().trim().isNotEmpty)
                MapEntry('SKU', sample['sku'].toString()),
              if (properties['show_vendor'] != false)
                MapEntry(
                  'Vendor',
                  <dynamic>[
                    sample['vendor'], sample['vendor_name'], sample['store_name'],
                    if (sample['store'] is Map) (sample['store'] as Map)['name'],
                  ].map((value) => (value ?? '').toString().trim())
                      .firstWhere((value) => value.isNotEmpty, orElse: () => ''),
                ),
              if (properties['show_category'] != false)
                MapEntry(
                  'Category',
                  (sample['categories'] as List? ?? const [])
                      .whereType<Map>().map((e) => (e['name'] ?? '').toString())
                      .where((value) => value.isNotEmpty).join(', '),
                ),
              if (properties['show_gst'] != false)
                MapEntry(
                  'GST',
                  sample['gst_rate'] != null
                      ? '${sample['gst_rate']}%'
                      : ((sample['tax_rates'] as List? ?? const []).isNotEmpty
                          ? (sample['tax_rates'] as List).whereType<Map>()
                              .map((tax) => '${tax['label'] ?? 'Tax'} ${tax['rate'] ?? 0}%').join(' + ')
                          : 'Not configured'),
                ),
              if (properties['show_weight'] != false &&
                  (sample['weight'] ?? '').toString().trim().isNotEmpty)
                MapEntry('Weight', '${sample['weight']} ${sample['weight_unit'] ?? ''}'.trim()),
              if (properties['show_stock'] != false)
                MapEntry('Stock', (sample['stock_label'] ?? sample['stock_status'] ?? '').toString()),
              if (properties['show_attributes'] != false)
                for (final attribute in (sample['attributes'] as List? ?? const []).whereType<Map>())
                  if ((attribute['name'] ?? '').toString().trim().isNotEmpty)
                    MapEntry(
                      attribute['name'].toString(),
                      ((attribute['options'] as List? ?? const [])
                          .map((value) => value is Map
                              ? (value['name'] ?? value['value'] ?? '').toString()
                              : value.toString())
                          .where((value) => value.trim().isNotEmpty).join(', ')),
                    ),
            ])
              if (entry.value.trim().isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 7), child: Row(children: [
                  SizedBox(width: 82, child: Text(entry.key, style: const TextStyle(color: _designerMuted))),
                  Expanded(child: Text(entry.value, style: TextStyle(fontWeight: FontWeight.w600, color: titleColor))),
                ])),
          ] else if (productPreviewLayout.contains('delivery')) ...[
            Text((properties['section_title'] ?? 'Delivery information').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text((properties['delivery_subtitle'] ?? 'Check delivery availability at your address.').toString(),
              style: TextStyle(color: titleColor, fontSize: 13)),
          ] else if (productPreviewLayout.contains('reviews')) ...[
            Text((properties['section_title'] ?? 'Ratings and reviews').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text('★ ${sample['average_rating'] ?? '—'}  ·  ${sample['review_count'] ?? 0} reviews',
              style: TextStyle(color: titleColor, fontSize: 14)),
          ] else if (productPreviewLayout.contains('offers')) ...[
            Text((properties['section_title'] ?? 'Offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(discountPercent > 0 ? '$discountPercent% OFF · $amount' : 'Offers from the store',
              style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
          ] else if (productPreviewLayout.contains('recommended')) ...[
            Text((properties['section_title'] ?? 'Recommended offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(sampleName, style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
            Text(amount, style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
          ] else if (productPreviewLayout == 'title') ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
          ] else if (productPreviewLayout == 'price') ...[
            if (properties['show_price'] != false)
              Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
          ] else ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
            const SizedBox(height: 8),
            if (properties['show_price'] != false)
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                if (properties['show_sale_price'] != false ||
                    regularAmount.isEmpty || regularAmount == amount)
                  Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
                if (properties['show_regular_price'] != false && regularAmount.isNotEmpty && regularAmount != amount)
                  Text(regularAmount, style: TextStyle(
                    color: _designerMuted,
                    decoration: properties['show_sale_price'] != false
                        ? TextDecoration.lineThrough : TextDecoration.none,
                  )),
                if (properties['show_discount'] != false && discountPercent > 0)
                  Text('$discountPercent% OFF', style: const TextStyle(color: Color(0xFF16734A), fontWeight: FontWeight.w800)),
              ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (properties['show_wishlist'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 16), label: const Text('Wishlist')),
              if (properties['show_share'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 16), label: const Text('Share')),
              if (properties['show_add_to_cart'] != false)
                FilledButton.tonal(onPressed: onEdit, child: const Text('ADD TO CART')),
              if (properties['show_buy_now'] != false)
                FilledButton(onPressed: onEdit, child: const Text('BUY NOW')),
            ]),
          ],
        ]),
      );
      return InkWell(onTap: onEdit, child: previewCard);
    }

    Widget content;
    if (isAdsSlider) {
      Map<String, dynamic> toPreviewAdProduct(Map<String, dynamic> product) {
        final priceData = product['prices'] is Map ? Map<String, dynamic>.from(product['prices'] as Map) : <String,dynamic>{};
        final minor = (priceData['currency_minor_unit'] as num?)?.toInt() ?? 2;
        final divisor = minor == 0 ? 1.0 : minor == 1 ? 10.0 : minor == 2 ? 100.0 : 1000.0;
        String amount(String key) {
          final raw = priceData[key] ?? product[key];
          final parsed = double.tryParse((raw ?? '').toString().replaceAll(',', ''));
          if (parsed != null) return (parsed / divisor).toStringAsFixed(minor.clamp(0, 3));
          return '';
        }
        final images = product['images'] is List ? product['images'] as List : const [];
        final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
        final regular = amount('regular_price');
        final sale = amount('sale_price');
        final current = amount('price');
        final discount = double.tryParse(regular) != null && double.tryParse(sale) != null &&
            double.parse(regular) > double.parse(sale)
            ? (((double.parse(regular) - double.parse(sale)) / double.parse(regular)) * 100).round()
            : 0;
        final htmlPrice = decodeDesignerHtmlEntities(
          (product['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\\s+'), ' ').trim(),
        );
        return <String,dynamic>{
          'id': product['id'], 'name': product['name'],
          'image': firstImage['thumbnail'] ?? firstImage['src'] ?? product['image'] ?? '',
          'price': current.isNotEmpty ? current : htmlPrice,
          'regular_price': regular, 'sale_price': sale,
          'currency_symbol': priceData['currency_symbol'] ?? product['currency_symbol'] ?? '₹',
          'price_html': htmlPrice,
          'discount_percent': discount,
          'permalink': product['permalink'] ?? '',
        };
      }
      final productSamples = selectedPage == 'Product'
          ? pages[selectedPage]!.where((entry) => entry.type == 'Product')
              .expand((entry) => (entry.properties['sample_products'] is List
                  ? entry.properties['sample_products'] as List
                  : <dynamic>[]))
              .whereType<Map>()
              .map((entry) => Map<String,dynamic>.from(entry))
              .toList()
          : <Map<String,dynamic>>[];
      final currentProductSample = productSamples.isEmpty ? null : productSamples.first;
      final previewSource = previewProducts.isNotEmpty
          ? previewProducts
          : (currentProductSample == null ? <Map<String,dynamic>>[] : <Map<String,dynamic>>[currentProductSample]);
      final previewItems = previewSource.map((product) => toPreviewAdProduct(Map<String,dynamic>.from(product))).toList();
      final previewCampaigns = <Map<String,dynamic>>[{
        'campaign_id': 0,
        'id': 0,
        'heading': (properties['title'] ?? component.title).toString(),
        'products': previewItems.take(4).toList(),
      }];
      content = AdsSliderComponent(
        key: ValueKey('designer-ads-preview-${component.id}'),
        config: <String,dynamic>{...properties, 'title': component.title, 'ads_enabled': true},
        campaigns: previewItems.isEmpty ? const <Map<String,dynamic>>[] : previewCampaigns,
        trendingProducts: properties['show_trending_items'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        customProducts: properties['show_custom_products'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        randomProducts: properties['include_random_products'] == true ? previewItems.reversed.take(4).toList() : const <Map<String,dynamic>>[],
        preview: true,
        applySectionLayout: false,
      );
    } else if (mediaOnly) {
      // The Properties live preview is intentionally media-only: no title,
      // product-card surface, category label, elevation or decorative shell.
      if (isBanner) {
        final mediaSlides = (imageChildren.isNotEmpty
            ? imageChildren
            : <Map<String, dynamic>>[if (fallbackImage.isNotEmpty) <String, dynamic>{'image_url': fallbackImage}])
            .map((slide) => <String, dynamic>{...slide, 'title': '', 'subtitle': '', 'button_label': ''})
            .toList();
        if (isSlider && mediaSlides.length > 1) {
          content = ArkDesignerBannerCarousel(
            key: ValueKey('designer-media-banner-${component.id}'),
            slides: mediaSlides,
            height: height.clamp(40, 500).toDouble(),
            radius: radius,
            autoplay: properties['autoplay'] != false,
            interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
            pauseOnInteraction: properties['pause'] != false,
            showDots: properties['control'] != false && properties['dots'] != false,
            showArrows: properties['control'] != false && properties['arrows'] == true,
            fade: properties['fade'] == true,
            viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
            elevation: 0,
            onTap: null,
          );
        } else {
          content = mediaSlides.isEmpty
              ? SizedBox(height: height, child: const Center(child: Icon(Icons.image_outlined)))
              : imageTile(mediaSlides.first, tileWidth: double.infinity);
        }
      } else if (isProduct && selectedPage == 'Product') {
        content = productRolePreview();
      } else if (isProduct && visibleProductItems.isNotEmpty) {
        content = productTile(visibleProductItems.first, tileWidth: double.infinity);
      } else if (isCategory && categoryItems.isNotEmpty) {
        content = categoryTile(categoryItems.first, tileWidth: double.infinity);
      } else if (imageChildren.isNotEmpty) {
        content = imageTile(imageChildren.first, tileWidth: double.infinity);
      } else {
        content = SizedBox(height: height.clamp(72, 500).toDouble(), child: const Center(child: Icon(Icons.image_outlined, size: 42)));
      }
    } else if (isBanner) {
      final slides = imageChildren.isEmpty ? <Map<String, dynamic>>[{'image_url': '', 'title': ''}] : imageChildren;
      if (isSlider) {
        content = LayoutBuilder(builder: (context, constraints) {
          final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
          return Align(alignment: Alignment.centerLeft, child: SizedBox(
            width: childWidth,
            height: height.clamp(40, 500).toDouble(),
            child: ArkDesignerBannerCarousel(
          slides: slides,
          height: height.clamp(40, 500).toDouble(),
          radius: radius,
          autoplay: properties['autoplay'] != false,
          interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
          pauseOnInteraction: properties['pause'] != false,
          showDots: properties['dots'] != false && properties['control'] != false,
          showArrows: properties['arrows'] == true && properties['control'] != false,
          fade: properties['fade'] == true,
          viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
          elevation: childElevation.clamp(0, 20).toDouble(),
          onTap: onEdit,
        )));
        });
      } else if (isScroll) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: height.clamp(40, 500).toDouble(),
          child: ListView.separated(
            scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
            itemCount: slides.length,
            separatorBuilder: (_, __) => layoutSpec.horizontal
                ? SizedBox(width: gap)
                : SizedBox(height: mainGap),
            itemBuilder: (_, index) => imageTile(
              slides[index],
              tileWidth: layoutSpec.childTileWidthFor(
                constraints.maxWidth,
                fallbackMaxCrossAxisExtent: maxChildWidth,
              ),
            ),
          ),
        ));
      } else if (isList) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: (height.clamp(40, 500) * slides.length +
              mainGap * (slides.length > 0 ? slides.length - 1 : 0)).clamp(40, 7200).toDouble(),
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: slides.length,
            separatorBuilder: (_, __) => SizedBox(height: mainGap),
            itemBuilder: (_, index) => Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
                height: height.clamp(40, 500).toDouble(),
                child: imageTile(slides[index]),
              ),
            ),
          ),
        ));
      } else {
        final shown = slides.take(previewLimit).toList();
        final bannerAspect = layoutSpec.crossAspectRatio.clamp(.4, 3).toDouble();
        // Keep the Designer banner tile extent consistent with the live Home
        // renderer; the old 1.2 multiplier made the preview too tall.
        final bannerChildHeight = designerBannerGridChildExtent(height, bannerAspect);
        content = GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: shown.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns.clamp(1, 6).toInt(),
            crossAxisSpacing: gap.toDouble(),
            mainAxisSpacing: mainGap.toDouble(),
            mainAxisExtent: bannerChildHeight,
          ),
          itemBuilder: (_, index) => LayoutBuilder(
            builder: (context, constraints) {
              final mediaWidth = designerBannerGridChildWidth(
                availableWidth: constraints.maxWidth,
                mediaHeight: bannerChildHeight,
                aspectRatio: bannerAspect,
                widthFactor: layoutSpec.widthFactor,
                maxCrossAxisExtent: maxChildWidth,
              );
              final radius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
              return Material(
                color: _color((properties['card_background'] ?? properties['tile_background'] ?? '#FFFFFF').toString()),
                elevation: childElevation.clamp(0, 24).toDouble(),
                shadowColor: Colors.black.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onEdit,
                  child: Center(
                    child: SizedBox(
                      width: mediaWidth,
                      height: bannerChildHeight,
                      child: imageTile(
                        shown[index],
                        tileWidth: mediaWidth,
                        fit: (properties['image_fit'] ?? 'contain').toString(),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
    } else if (isProduct && selectedPage == 'Product') {
      // Product-page grid/list/slider entries use the current product context,
      // matching the single-product data model of ProductDetailsPage.
      content = productRolePreview();
    } else if (isProduct || isCategory) {
      final count = isProduct ? visibleProductItems.length : categoryItems.length;
      final cardHeight = isProduct ? productCardPreviewHeight(properties, height) : height.clamp(40, 500).toDouble();
      final gridAspect = layoutSpec.crossAspectRatio;
      final gridChildHeight = isProduct ? cardHeight : (cardHeight * (.9 / gridAspect)).clamp(40, 700).toDouble();
      final cardWidth = layoutSpec.maxCrossAxisExtent ?? (isProduct ? 174 : 180);
      Widget tile(int index, {double? width}) => isProduct
          ? productTile(visibleProductItems[index], tileWidth: width)
          : categoryTile(categoryItems[index], tileWidth: width);
      Widget dimensionedGridChild(int index) => LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : cardWidth;
          final childWidth = layoutSpec.childTileWidthFor(cellWidth, fallbackMaxCrossAxisExtent: cardWidth);
          return Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: childWidth,
              height: gridChildHeight,
              child: tile(index, width: childWidth),
            ),
          );
        },
      );
      if (count == 0) {
        final emptyMessage = previewCatalogLoading
            ? (isProduct ? 'Loading live products…' : 'Loading live categories…')
            : previewCatalogError ??
                (isProduct ? 'No products match this component source.' : 'No categories match this component.');
        content = SizedBox(
          height: cardHeight,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(emptyMessage, textAlign: TextAlign.center,
                style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12)),
              if (!previewCatalogLoading)
                TextButton.icon(
                  onPressed: _loadPreviewCatalog,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry preview data'),
                ),
            ]),
          ),
        );
      } else if (isScroll) {
        content = SizedBox(height: cardHeight, child: ListView.separated(
          scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
          itemCount: count,
          separatorBuilder: (_, __) => layoutSpec.horizontal ? SizedBox(width: gap) : SizedBox(height: mainGap),
          itemBuilder: (_, index) => tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
        ));
      } else if (isCategory && layout.contains('list_tile')) {
        content = Column(
          children: categoryItems.map((category) {
            final image = category['image'] is Map
                ? Map<String, dynamic>.from(category['image'] as Map)
                : <String, dynamic>{};
            final url = (image['src'] ?? '').toString();
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: url.isNotEmpty
                  ? SizedBox(
                      width: 52,
                      height: 52,
                      child: Image.network(
                        url,
                        fit: BoxFit.cover,
                        cacheWidth: imageCacheWidth,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => const Icon(Icons.category_outlined),
                      ),
                    )
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            );
          }).toList(),
        );
      } else if (isList) {
        content = SizedBox(height: (cardHeight * count + mainGap * (count > 0 ? count - 1 : 0)).clamp(cardHeight, 900).toDouble(), child: ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: count,
          separatorBuilder: (_, __) => SizedBox(height: mainGap),
          itemBuilder: (_, index) => Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
              height: cardHeight,
              child: tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
            ),
          ),
        ));
      } else {
        final visibleCount = count.clamp(1, 40).toInt();
        content = SizedBox(height: (gridChildHeight * ((visibleCount / columns.clamp(1, 6).toInt()).ceil()) + mainGap * 2).clamp(gridChildHeight, 4000).toDouble(), 
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visibleCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns.clamp(1, 6).toInt(),
              crossAxisSpacing: gap.toDouble(),
              mainAxisSpacing: mainGap.toDouble(),
              mainAxisExtent: gridChildHeight,
            ),
            itemBuilder: (_, index) => dimensionedGridChild(index),
          ));
      }
    } else {
      content = SizedBox(
        height: height.clamp(40, 500).toDouble(),
        child: imageChildren.isNotEmpty
            ? imageTile(imageChildren.first)
            : Center(child: _componentIcon(component.type, size: 34)),
      );
    }

    final title = mediaOnly || (properties['show_title'] == false) ? '' : component.title;
    final countdownEnabled = properties['countdown_enabled'] == true;
    final countdownExpiry = DateTime.tryParse((properties['countdown_time'] ?? '').toString());
    final titleFontSize = compact ? 12.0 : (properties['title_font_size'] as num?)?.toDouble() ?? 18.0;
    final titleAlignment = switch ((properties['title_text_align'] ?? properties['title_alignment'] ?? 'left').toString().toLowerCase()) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: onEdit == null || (isBanner && isSlider) ? null : (event) {
        _componentPointerDown[event.pointer] = event.position;
      },
      onPointerUp: onEdit == null || (isBanner && isSlider) ? null : (event) {
        final start = _componentPointerDown.remove(event.pointer);
        if (start != null && (event.position - start).distance < 12) {
          onEdit();
        }
      },
      onPointerCancel: (event) => _componentPointerDown.remove(event.pointer),
      child: Opacity(
        opacity: component.enabled ? 1 : .38,
        child: LayoutBuilder(builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width - 24;
        final sectionAvailableWidth = (availableWidth - margin.horizontal).clamp(0, availableWidth).toDouble();
        // Width controls the complete component shell on every page. Child
        // Max Cross Axis Extent remains an independent per-item constraint.
        // Banner Grid Width belongs to the child media viewport; keep the
        // outer section/card grid full-width and stable like the storefront.
        final sectionWidthFactor = isBanner && layout.contains('grid')
            ? 1.0
            : layoutSpec.widthFactor;
        final sectionWidth = (sectionAvailableWidth * sectionWidthFactor)
            .clamp(0, sectionAvailableWidth).toDouble();
        final sectionAlignment = designerSectionAlignment(properties['alignment']);
        return Align(
          alignment: sectionAlignment,
          child: Container(
            width: sectionWidth,
            constraints: (isBanner && layout.contains('grid'))
                ? null
                : ((properties.containsKey('height') || properties.containsKey('height_px'))
                    ? BoxConstraints(minHeight: layoutSpec.height)
                    : null),
            margin: margin,
            padding: padding,
            decoration: BoxDecoration(
              color: mediaOnly || (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? Colors.transparent
                  : bg,
              image: (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? DecorationImage(
                      image: NetworkImage(properties['background_image_url'].toString()),
                      fit: _designerBackgroundFit(properties['background_image_fit']),
                      alignment: _designerBackgroundAlignment(properties['background_image_alignment']),
                    )
                  : null,
              // Section shell remains neutral; radius and elevation belong to child cards.
              borderRadius: BorderRadius.zero,
              boxShadow: const [],
            ),
            // Keep the component at its authored dimensions. When the editor's
            // available viewport is shorter than the component, scroll the preview
            // instead of shrinking it or overflowing the RenderFlex.
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!mediaOnly && (title.isNotEmpty || (countdownEnabled && countdownExpiry != null)))
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: ((properties['title_bottom_spacing'] as num?)?.toDouble() ?? 4).clamp(0, 60).toDouble(),
                      ),
                      child: (properties['title_countdown_layout'] ?? 'left').toString() == 'stack'
                          ? Column(
                              crossAxisAlignment: titleAlignment == TextAlign.center
                                  ? CrossAxisAlignment.center
                                  : titleAlignment == TextAlign.right
                                      ? CrossAxisAlignment.end
                                      : CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (title.isNotEmpty)
                                  GestureDetector(
                                    onTap: isBanner && isSlider ? onEdit : null,
                                    child: Align(
                                      alignment: titleAlignment == TextAlign.center
                                          ? Alignment.center
                                          : titleAlignment == TextAlign.right
                                              ? Alignment.centerRight
                                              : Alignment.centerLeft,
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: Text(
                                          title,
                                        maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (countdownEnabled && countdownExpiry != null) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: switch ((properties['countdown_alignment'] ?? 'left').toString()) {
                                      'center' => Alignment.center,
                                      'right' => Alignment.centerRight,
                                      _ => Alignment.centerLeft,
                                    },
                                    child: DesignerCountdownCard(
                                      target: countdownExpiry,
                                      size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                      backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                      textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                      labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                    ),
                                  ),
                                ],
                              ],
                            )
                          : Row(
                              mainAxisAlignment: switch ((properties['title_countdown_layout'] ?? 'left').toString()) {
                                'center' => MainAxisAlignment.center,
                                'right' => MainAxisAlignment.end,
                                _ => MainAxisAlignment.start,
                              },
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (title.isNotEmpty)
                                  Flexible(
                                    fit: FlexFit.loose,
                                    child: GestureDetector(
                                      onTap: isBanner && isSlider ? onEdit : null,
                                      child: Align(
                                        alignment: titleAlignment == TextAlign.center
                                            ? Alignment.center
                                            : titleAlignment == TextAlign.right
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                        child: Text(
                                          title,
                                          maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                      ),
                                      ),
                                    ),
                                  ),
                                if (title.isNotEmpty && countdownEnabled && countdownExpiry != null)
                                  const SizedBox(width: 8),
                                if (countdownEnabled && countdownExpiry != null)
                                  DesignerCountdownCard(
                                    target: countdownExpiry,
                                    size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                    backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                    textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                    labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                  ),
                              ],
                            ),
                    ),
                  content,
                ],
              ),
            ),
          ),
        );
        }),
      ),
    );
  }

  Color _color(String input) {
    if (input.toLowerCase() == 'transparent') return Colors.transparent;
    final value = input.replaceFirst('#', '');
    final parsed = int.tryParse(value, radix: 16);
    return Color(parsed == null ? 0xFFF0ECF8 : (value.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  bool _componentEditorOpen = false;

  Future<void> _editComponent(DesignerComponent item) async {
    if (!shouldOpenDesignerComponentEditor(_componentEditorOpen)) return;
    _componentEditorOpen = true;
    try {
      await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerComponentEditor(
        component: item,
        onChanged: () { if (mounted) setState(() {}); },
        onSave: () async {
          final saved = await _persist();
          if (!saved) {
            throw StateError(error ?? 'WordPress did not confirm this component save.');
          }
        },
        onDelete: () => _removeComponent(item),
        // Use the exact full storefront renderer in the editor canvas. The media-only
        // path deliberately hides title, card chrome and section spacing, which
        // made the Properties preview disagree with the published component.
        visualBuilder: () => _componentVisual(item),
        onChooseMedia: _chooseMedia,
        pageConfig: Map<String, dynamic>.from(wordpressConfig),
      )));
    } finally {
      _componentEditorOpen = false;
    }
  }

  Future<void> _openTemplates() async {
    final action = await showModalBottomSheet<String>(
      context: context, showDragHandle: true,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Templates', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
        ListTile(leading: const Icon(Icons.dashboard_customize_rounded), title: const Text('Save current page as template'),
          onTap: () => Navigator.pop(ctx, 'save')),
        ListTile(leading: const Icon(Icons.collections_bookmark_rounded), title: const Text('Use a starter template'),
          onTap: () => Navigator.pop(ctx, 'starter')),
      ])),
    );
    if (action == 'save') {
      final nameController = TextEditingController();
      final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Save template'),
        content: TextField(controller: nameController, autofocus: true, decoration: const InputDecoration(labelText: 'Template name')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, nameController.text.trim()), child: const Text('Save'))],
      ));
      nameController.dispose();
      if (name != null && name.isNotEmpty) {
        templates[name] = currentComponents.map((e) => e.toJson()).toList();
        await _persist();
      }
    } else if (action == 'starter') {
      final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('Choose a starter template'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Fashion storefront'), child: const Text('Fashion storefront')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Deals storefront'), child: const Text('Deals storefront')),
        ],
      ));
      if (name != null) {
        setState(() {
          currentComponents
            ..clear()
            ..addAll(_defaultComponents['Home']!.map((e) => DesignerComponent(id: _id(), type: e['type'] as String, title: e['title'] as String, layout: e['layout'] as String)));
        });
        await _persist();
      }
    }
  }

  Future<void> _openMyTemplates() async {
    if (templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No saved templates yet. Use Templates → Save current page as template.')));
      return;
    }
    final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
      title: const Text('My Templates'),
      children: templates.keys.map((name) => SimpleDialogOption(onPressed: () => Navigator.pop(ctx, name.toString()), child: Text(name.toString()))).toList(),
    ));
    if (name != null && templates[name] is List) {
      setState(() {
        pages[selectedPage] = (templates[name] as List).whereType<Map>().map((item) =>
          DesignerComponent.fromJson(Map<String, dynamic>.from(item))).toList();
        selectedId = pages[selectedPage]!.firstOrNull?.id;
      });
      await _persist();
    }
  }

  Future<void> _openReorder() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerReorderPage(
      components: currentComponents,
      onReorder: _reorder,
      iconBuilder: _componentIcon,
      previewBuilder: _componentVisual,
    )));
  }

  Future<void> _saveNavigationLocal(DesignerNavigationConfig value) async {
    navigationConfig = value.clone();
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _saveAppBarLocal(DesignerAppBarConfig value) async {
    appBarConfig = DesignerAppBarConfig(json: value.toJson());
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _openAppBarBuilder() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerAppBarBuilderPage(
      initialConfig: appBarConfig,
      availablePages: _floatingActionPages(),
      onUpload: _uploadGalleryMedia,
      onChooseMedia: _chooseMedia,
      onSave: _saveAppBarLocal,
    )));
  }

  Future<void> _openNavigationBar() async {
    final availablePages = _floatingActionPages();
    await Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => DesignerNavigationBarPage(
        initialConfig: navigationConfig,
        availablePages: availablePages,
        onSave: (value) => _saveNavigationLocal(value),
      ),
    ));
  }

  List<Map<String, String>> _floatingActionPages() {
    return designerPageDestinations(wordpressConfig)
        .map((page) => <String, String>{
          'key': page['key'].toString(),
          'title': page['title'].toString(),
        }).toList();
  }

  Future<void> _saveFloatingActionLocal(String pageKey, Map<String, dynamic>? value) async {
    if (value == null) {
      floatingActions.remove(pageKey);
    } else {
      floatingActions[pageKey] = Map<String, dynamic>.from(value);
    }
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _openFloatingActionPages() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerFloatingActionPagesPage(
      availablePages: _floatingActionPages(),
      configuredActions: floatingActions,
      onEdit: (page) async {
        final pageKey = page['key']!;
        final initial = floatingActions[pageKey] is Map
            ? Map<String, dynamic>.from(floatingActions[pageKey] as Map)
            : <String, dynamic>{
                'enabled': true, 'icon_family': 'Material', 'icon': 'add',
                'icon_color': '#FFFFFF', 'background_color': '#5B3A9E',
                'size': 56, 'margin_bottom': 16, 'margin_right': 16,
                'link_type': 'in_app', 'link_value': 'page:home', 'tooltip': page['title'] ?? '',
              };
        final result = await Navigator.push<Map<String, dynamic>?>(context, MaterialPageRoute(
          builder: (_) => DesignerFloatingActionSettingsPage(
            pageTitle: page['title']!,
            initialConfig: initial,
            availablePages: _floatingActionPages(),
          ),
        ));
        if (result != null) await _saveFloatingActionLocal(pageKey, result);
      },
      onRemove: (pageKey) => _saveFloatingActionLocal(pageKey, null),
    )));
  }

  void _openProductSettingsFromMenu() {
    setState(() => selectedPage = 'Product');
    DesignerComponent? productComponent;
    for (final component in currentComponents) {
      if (component.type == 'Product' && component.properties['product_detail_component'] == true) {
        productComponent = component;
        break;
      }
    }
    final selectedProductComponent = productComponent;
    if (selectedProductComponent != null) {
      setState(() => selectedId = selectedProductComponent.id);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Product page opened. Add a Product Details component to edit its settings.')));
    }
    Navigator.of(context).pop();
  }

  Map<String, dynamic> _currentAdsSlidersSettings() {
    final raw = wordpressConfig['ads_sliders_settings'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{'version': 1, 'pages': <String, dynamic>{}};
  }

  List<Map<String, String>> _activeAdsSliderPages() {
    final result = <Map<String, String>>[];
    for (final page in _pages) {
      final active = (pages[page] ?? const <DesignerComponent>[]).any((component) =>
          component.enabled && component.properties['designer_component_type'] == 'ads_slider');
      if (active) result.add({'key': _wordpressPageKey(page), 'title': page});
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _searchAdsSliderProducts(String search) async {
    final query = search.trim();
    if (query.length < 2) return <Map<String, dynamic>>[];
    final uri = ArkTenantScope.storeUri('wp-json/wc/store/v1/products', query: {'search': query, 'per_page': '12'});
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception('Product search failed (HTTP ${response.statusCode}).');
    final decoded = jsonDecode(response.body);
    if (decoded is! List) return <Map<String, dynamic>>[];
    return decoded.whereType<Map>().map((product) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
      return <String, dynamic>{
        'id': product['id'], 'name': product['name'] ?? 'Product',
        'image': firstImage['thumbnail'] ?? firstImage['src'] ?? '',
        'price_html': product['price_html'] ?? '',
      };
    }).where((product) => (product['id'] as num?)?.toInt() != null).toList();
  }

  Future<List<Map<String, dynamic>>> _loadAdsSliderCampaigns() async {
    final uri = ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-native/v1/ads-sliders'));
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300 || decoded is! Map) {
      throw Exception('Could not load WordPress Ads campaigns (HTTP ${response.statusCode}).');
    }
    final rows = decoded['campaigns'];
    return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : <Map<String, dynamic>>[];
  }

  Future<void> _openDesignerSettings() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerSettingsPage(
      onOpenProductSettings: _openProductSettingsFromMenu,
      adsSlidersSettings: _currentAdsSlidersSettings(),
      activeAdsSliderPages: _activeAdsSliderPages(),
      onAdsSlidersSettingsChanged: (value) => setState(() => wordpressConfig['ads_sliders_settings'] = value),
      loadAdsCampaigns: _loadAdsSliderCampaigns,
      searchAdsProducts: _searchAdsSliderProducts,
      saving: saving,
      publishing: publishing,
      navigationConfig: navigationConfig,
      appBarConfig: appBarConfig,
      floatingActions: floatingActions,
      orderConfirmation: _currentOrderConfirmationConfig(),
      onOrderConfirmationChanged: (value) {
        setState(() => wordpressConfig['order_confirmation'] = value);
      },
      onOpenAppBar: _openAppBarBuilder,
      onOpenFloatingActions: _openFloatingActionPages,
      onOpenNavigation: _openNavigationBar,
      onReorder: _openReorder,
      onTemplates: _openTemplates,
      onMyTemplates: _openMyTemplates,
      onSaveDraft: () => _persist(),
      onPublish: () => _persist(publish: true),
      onChooseMedia: _chooseMedia,
      onUploadLottie: _uploadOrderLottie,
    )));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0),
        dividerColor: _designerBorder,
      ),
      child: Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        title: const Text('ARK Designer', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Designer settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _openDesignerSettings,
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Row(children: [
            const Icon(Icons.edit_note_rounded, color: _designerPurple),
            const SizedBox(width: 8),
            const Text('Edit page', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(width: 12),
            Expanded(child: DropdownButtonFormField<String>(
              initialValue: selectedPage,
              decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11)),
              items: <DropdownMenuItem<String>>[
                for (final page in _builtInPages)
                  DropdownMenuItem(value: page, child: Text(page)),
                const DropdownMenuItem(
                  value: '__add_custom_page__',
                  child: Text('+ Add New Page'),
                ),
                for (final page in _customPages)
                  DropdownMenuItem(value: page, child: Text(page)),
              ],
              onChanged: (value) {
                if (value == '__add_custom_page__') {
                  _addCustomPage();
                } else if (value != null) {
                  _selectPage(value);
                }
              },
            )),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Manage custom pages',
              onPressed: saving || publishing ? null : _manageCustomPages,
              icon: const Icon(Icons.edit_note_rounded),
            ),
          ]),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7E8),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0xFFEBD4A9)),
              ),
              child: Row(children: [
                const Icon(Icons.cloud_off_rounded, color: Color(0xFF9B6A1D), size: 20),
                const SizedBox(width: 9),
                Expanded(child: Text(error!, style: const TextStyle(color: Color(0xFF815719), fontSize: 12))),
                TextButton(
                  onPressed: loading || saving || publishing ? null : () {
                    // Retry is an idempotent publish/read-back reconciliation,
                    // not another reload of the unchanged pending local snapshot.
                    _persist(publish: true);
                  },
                  child: const Text('Retry & Publish'),
                ),
              ]),
            ),
          ),
        Expanded(
          child: currentComponents.isEmpty
              ? const Center(child: Text('No components on this page. Tap Add component.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
                  itemCount: currentComponents.length,
                  itemBuilder: (context, index) {
                    final component = currentComponents[index];
                    return _componentVisual(component, onEdit: () => _editComponent(component));
                  },
                ),
        ),
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 10),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: saving || publishing ? null : _showComponentPicker,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add component'),
            ),
          ),
        )),
      ]),
      ),
    );
  }
}

class _DesignerSettingsPage extends StatefulWidget {
  const _DesignerSettingsPage({
    required this.saving,
    required this.publishing,
    required this.navigationConfig,
    required this.appBarConfig,
    required this.floatingActions,
    required this.orderConfirmation,
    required this.onOrderConfirmationChanged,
    required this.onOpenAppBar,
    required this.onOpenFloatingActions,
    required this.onOpenNavigation,
    required this.onOpenProductSettings,
    required this.adsSlidersSettings,
    required this.activeAdsSliderPages,
    required this.onAdsSlidersSettingsChanged,
    required this.loadAdsCampaigns,
    required this.searchAdsProducts,
    required this.onReorder,
    required this.onTemplates,
    required this.onMyTemplates,
    required this.onSaveDraft,
    required this.onPublish,
    required this.onChooseMedia,
    required this.onUploadLottie,
  });
  final bool saving;
  final bool publishing;
  final DesignerNavigationConfig navigationConfig;
  final DesignerAppBarConfig appBarConfig;
  final Map<String, dynamic> floatingActions;
  final Map<String, dynamic> orderConfirmation;
  final ValueChanged<Map<String, dynamic>> onOrderConfirmationChanged;
  final VoidCallback onOpenAppBar;
  final VoidCallback onOpenFloatingActions;
  final VoidCallback onOpenNavigation;
  final VoidCallback onOpenProductSettings;
  final Map<String, dynamic> adsSlidersSettings;
  final List<Map<String, String>> activeAdsSliderPages;
  final ValueChanged<Map<String, dynamic>> onAdsSlidersSettingsChanged;
  final Future<List<Map<String, dynamic>>> Function() loadAdsCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchAdsProducts;
  final VoidCallback onReorder;
  final VoidCallback onTemplates;
  final VoidCallback onMyTemplates;
  final Future<void> Function() onSaveDraft;
  final Future<void> Function() onPublish;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;

  @override
  State<_DesignerSettingsPage> createState() => _DesignerSettingsPageState();
}

class _DesignerSettingsPageState extends State<_DesignerSettingsPage> {
  bool busy = false;
  bool publishingAction = false;

  Future<void> _run(Future<void> Function() action, {required bool publish}) async {
    if (busy) return;
    setState(() { busy = true; publishingAction = publish; });
    try {
      await action();
    } finally {
      if (mounted) setState(() { busy = false; publishingAction = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = busy || widget.saving || widget.publishing;
    return Scaffold(
      appBar: AppBar(title: const Text('Designer Settings')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Publish & Sync', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Save your current design as a draft or publish the configuration to the connected WordPress store.'),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: working ? null : () => _run(widget.onSaveDraft, publish: false),
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save Draft'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: working ? null : () => _run(widget.onPublish, publish: true),
                        icon: const Icon(Icons.publish_rounded),
                        label: const Text('Publish JSON'),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.reorder_rounded),
                      title: const Text('Reorder Components'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onReorder,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.dashboard_customize_rounded),
                      title: const Text('Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onTemplates,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.collections_bookmark_rounded),
                      title: const Text('My Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onMyTemplates,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.shopping_bag_outlined, color: _designerPurple),
                  title: const Text('Product Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Gallery, price, description, SKU, vendor, GST, stock and buttons'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenProductSettings,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.campaign_rounded, color: _designerPurple),
                  title: const Text('Ads Sliders Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.activeAdsSliderPages.length} active page(s) · campaigns, trending products and page controls'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _AdsSlidersSettingsPage(
                        initial: widget.adsSlidersSettings,
                        activePages: widget.activeAdsSliderPages,
                        loadCampaigns: widget.loadAdsCampaigns,
                        searchProducts: widget.searchAdsProducts,
                      )),
                    );
                    if (result != null) widget.onAdsSlidersSettingsChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.receipt_long_rounded, color: _designerPurple),
                  title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.orderConfirmation['design'] ?? 'premium'} · confirmation page, animation and order details'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _OrderConfirmationSettingsPage(
                        initial: widget.orderConfirmation,
                        onChooseMedia: widget.onChooseMedia,
                        onUploadLottie: widget.onUploadLottie,
                      )),
                    );
                    if (result != null) widget.onOrderConfirmationChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.view_quilt_rounded, color: _designerPurple),
                  title: const Text('App Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.appBarConfig.preset} · 12 designs · live preview and voice search'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenAppBar,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.add_circle_outline_rounded, color: _designerPurple),
                  title: const Text('Floating Action Button', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.floatingActions.length} page(s) configured · choose pages, icons and links'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenFloatingActions,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.navigation, color: _designerPurple),
                  title: const Text('Navigation Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Edit buttons, links, icons, colours and live preview'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenNavigation,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: const Icon(Icons.phone_android_rounded),
                  title: const Text('App Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _DesignerAppSettingsPage(onChooseMedia: widget.onChooseMedia),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (working)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 42, height: 42, child: CircularProgressIndicator(strokeWidth: 4)),
                          const SizedBox(height: 14),
                          Text(publishingAction || widget.publishing ? 'Publishing…' : 'Saving draft…'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AdsSlidersSettingsPage extends StatefulWidget {
  const _AdsSlidersSettingsPage({
    required this.initial,
    required this.activePages,
    required this.loadCampaigns,
    required this.searchProducts,
  });
  final Map<String, dynamic> initial;
  final List<Map<String, String>> activePages;
  final Future<List<Map<String, dynamic>>> Function() loadCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchProducts;

  @override
  State<_AdsSlidersSettingsPage> createState() => _AdsSlidersSettingsPageState();
}

class _AdsSlidersSettingsPageState extends State<_AdsSlidersSettingsPage> {
  late Map<String, dynamic> value;
  late Map<String, dynamic> pages;
  late Future<List<Map<String, dynamic>>> campaignsFuture;
  final Map<String, TextEditingController> _productSearchControllers = <String, TextEditingController>{};
  final Map<String, Timer> _productSearchDebounces = <String, Timer>{};
  final Map<String, List<Map<String, dynamic>>> _productSearchResults = <String, List<Map<String, dynamic>>>{};
  final Map<String, bool> _productSearchLoading = <String, bool>{};
  final Map<String, String> _productSearchError = <String, String>{};

  @override
  void initState() {
    super.initState();
    value = Map<String, dynamic>.from(widget.initial);
    final raw = value['pages'];
    pages = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    campaignsFuture = widget.loadCampaigns();
  }

  Widget _adsSourcePill(IconData icon, String label) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white24)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white, size: 20),
        const SizedBox(height: 4),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
      ]),
    ),
  );

  Map<String, dynamic> _page(String key) {
    final raw = pages[key];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{
      'enabled': true,
      'campaign_ids': <int>[],
      'include_trending': false,
      'trending_source': 'best_selling',
      'trending_limit': 4,
      'show_custom_products': false,
      'custom_product_ids': <int>[],
      'include_random_products': false,
      'random_product_count': 4,
    };
  }

  void _update(String key, Map<String, dynamic> config) {
    setState(() => pages[key] = config);
  }

  void _queueProductSearch(String pageKey, String query) {
    _productSearchDebounces[pageKey]?.cancel();
    if (query.trim().length < 2) {
      setState(() {
        _productSearchResults[pageKey] = <Map<String, dynamic>>[];
        _productSearchError[pageKey] = '';
        _productSearchLoading[pageKey] = false;
      });
      return;
    }
    _productSearchDebounces[pageKey] = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() { _productSearchLoading[pageKey] = true; _productSearchError[pageKey] = ''; });
      try {
        final rows = await widget.searchProducts(query);
        if (mounted) setState(() => _productSearchResults[pageKey] = rows);
      } catch (error) {
        if (mounted) setState(() {
          _productSearchResults[pageKey] = <Map<String, dynamic>>[];
          _productSearchError[pageKey] = error.toString();
        });
      } finally {
        if (mounted) setState(() => _productSearchLoading[pageKey] = false);
      }
    });
  }

  @override
  void dispose() {
    for (final timer in _productSearchDebounces.values) { timer.cancel(); }
    for (final controller in _productSearchControllers.values) { controller.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ads Sliders Settings'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, <String, dynamic>{
              ...value, 'version': 1, 'pages': pages,
            }),
            child: const Text('Done'),
          ),
        ],
      ),
      body: widget.activePages.isEmpty
          ? const Center(child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('Add an Ads Sliders component to a page first. That page will appear here automatically.', textAlign: TextAlign.center),
            ))
          : FutureBuilder<List<Map<String, dynamic>>>(
              future: campaignsFuture,
              builder: (context, snapshot) {
                final campaigns = snapshot.data ?? const <Map<String, dynamic>>[];
                return ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFF51408F), Color(0xFF8168BD)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Build your product strip', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 5),
                        const Text('Choose a source for each page. Promo campaigns keep their WordPress targeting rules.', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        const SizedBox(height: 12),
                        Row(children: [
                          _adsSourcePill(Icons.campaign_rounded, 'Campaigns'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.touch_app_rounded, 'Your picks'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.shuffle_rounded, 'Random'),
                        ]),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    const Text('Choose which products appear on each active page.', style: TextStyle(color: _designerMuted)),
                    const SizedBox(height: 12),
                    if (snapshot.connectionState == ConnectionState.waiting)
                      const LinearProgressIndicator(),
                    if (snapshot.hasError)
                      Card(child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('Campaigns could not be loaded'),
                        subtitle: Text(snapshot.error.toString()),
                        trailing: IconButton(icon: const Icon(Icons.refresh),
                          onPressed: () => setState(() => campaignsFuture = widget.loadCampaigns())),
                      )),
                    if (snapshot.hasData && campaigns.isEmpty)
                      const Card(child: ListTile(
                        leading: Icon(Icons.campaign_outlined),
                        title: Text('No active campaigns'),
                        subtitle: Text('Publish an enabled Promo Campaign in WordPress. Its date schedule and product targeting will be applied automatically.'),
                      )),
                    for (final page in widget.activePages) ...[
                      Builder(builder: (context) {
                        final key = page['key'] ?? '';
                        final title = page['title'] ?? key;
                        final config = _page(key);
                        final selected = (config['campaign_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final customSelected = (config['custom_product_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final useAll = config['use_all_campaigns'] != false;
                        final productSearchController = _productSearchControllers.putIfAbsent(key, TextEditingController.new);
                        final productSearchResults = _productSearchResults[key] ?? const <Map<String, dynamic>>[];
                        final productSearchLoading = _productSearchLoading[key] == true;
                        final productSearchError = _productSearchError[key] ?? '';
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                                Switch(value: config['enabled'] != false, onChanged: (enabled) {
                                  config['enabled'] = enabled; _update(key, config);
                                }),
                              ]),
                              Text(config['enabled'] == false ? 'Ads are disabled on this page.' : 'Ads are active on this page.',
                                  style: const TextStyle(fontSize: 12, color: _designerMuted)),
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Use all active campaigns'),
                                subtitle: const Text('WordPress still applies category/product targets and schedule.'),
                                value: useAll,
                                onChanged: (enabled) {
                                  config['use_all_campaigns'] = enabled;
                                  if (enabled) config['campaign_ids'] = <int>[];
                                  _update(key, config);
                                },
                              ),
                              if (!useAll) ...[
                                const Text('Choose campaigns', style: TextStyle(fontWeight: FontWeight.w700)),
                                if (campaigns.isEmpty)
                                  const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Text('No campaigns available to select.')),
                                for (final campaign in campaigns)
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: selected.contains(int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0),
                                    title: Text((campaign['title'] ?? campaign['heading'] ?? 'Campaign').toString()),
                                    subtitle: Text('Campaign #${campaign['campaign_id'] ?? '—'} · ${((campaign['products'] is List) ? (campaign['products'] as List).length : 0)} products'),
                                    onChanged: (checked) {
                                      final id = int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0;
                                      if (id <= 0) return;
                                      if (checked == true) selected.add(id); else selected.remove(id);
                                      config['campaign_ids'] = selected.toList()..sort();
                                      _update(key, config);
                                    },
                                  ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Show Trending Items with Ads'),
                                subtitle: const Text('Append a separate Trending-labelled product selection.'),
                                value: config['include_trending'] == true,
                                onChanged: (enabled) { config['include_trending'] = enabled; _update(key, config); },
                              ),
                              if (config['include_trending'] == true) ...[
                                DropdownButtonFormField<String>(
                                  initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(config['trending_source'])
                                      ? config['trending_source'] : 'best_selling',
                                  decoration: const InputDecoration(labelText: 'Trending source'),
                                  items: const [
                                    DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                                    DropdownMenuItem(value: 'new_arrivals', child: Text('New Arrivals')),
                                    DropdownMenuItem(value: 'featured', child: Text('Featured')),
                                    DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                                  ],
                                  onChanged: (source) { if (source != null) { config['trending_source'] = source; _update(key, config); } },
                                ),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['trending_limit'] as num?)?.toInt())
                                      ? (config['trending_limit'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Number of trending products'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['trending_limit'] = count; _update(key, config); } },
                                ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.playlist_add_rounded, color: _designerPurple),
                                title: const Text('Add your own products'),
                                subtitle: const Text('Search WooCommerce and choose specific products for this page.'),
                                value: config['show_custom_products'] == true,
                                onChanged: (enabled) {
                                  config['show_custom_products'] = enabled;
                                  _update(key, config);
                                },
                              ),
                              if (config['show_custom_products'] == true) ...[
                                TextField(
                                  controller: productSearchController,
                                  decoration: InputDecoration(
                                    labelText: 'Search products to add',
                                    hintText: 'Enter product name…',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: productSearchController.text.isEmpty ? null : IconButton(
                                      tooltip: 'Clear search',
                                      onPressed: () {
                                        productSearchController.clear();
                                        _queueProductSearch(key, '');
                                      },
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onChanged: (query) => _queueProductSearch(key, query),
                                ),
                                if (productSearchLoading) const Padding(
                                  padding: EdgeInsets.all(8), child: LinearProgressIndicator(),
                                ),
                                if (productSearchError.isNotEmpty)
                                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(productSearchError, style: const TextStyle(color: Colors.red))),
                                if (customSelected.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text('${customSelected.length} selected product(s)', style: const TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
                                  Wrap(spacing: 6, runSpacing: 6, children: customSelected.map((id) => InputChip(
                                    label: Text('Product #$id'),
                                    onDeleted: () {
                                      customSelected.remove(id);
                                      config['custom_product_ids'] = customSelected.toList()..sort();
                                      _update(key, config);
                                    },
                                  )).toList()),
                                ],
                                if (productSearchResults.isNotEmpty)
                                  ...productSearchResults.map((product) {
                                    final id = (product['id'] as num?)?.toInt() ?? 0;
                                    final image = (product['image'] ?? '').toString();
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      value: customSelected.contains(id),
                                      secondary: image.startsWith('http')
                                          ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(image, width: 48, height: 48, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.shopping_bag_outlined)))
                                          : const Icon(Icons.shopping_bag_outlined),
                                      title: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                                      subtitle: Text('WooCommerce product #$id'),
                                      onChanged: (checked) {
                                        if (checked == true) {
                                          customSelected.add(id);
                                        } else {
                                          customSelected.remove(id);
                                        }
                                        config['custom_product_ids'] = customSelected.toList()..sort();
                                        _update(key, config);
                                      },
                                    );
                                  }),
                                if (productSearchController.text.trim().length >= 2 && !productSearchLoading && productSearchResults.isEmpty && productSearchError.isEmpty)
                                  const Padding(padding: EdgeInsets.all(8), child: Text('No products found. Try another product name.')),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.shuffle_rounded, color: _designerPurple),
                                title: const Text('Add random products'),
                                subtitle: const Text('Mix extra random visible WooCommerce products into this slider.'),
                                value: config['include_random_products'] == true,
                                onChanged: (enabled) { config['include_random_products'] = enabled; _update(key, config); },
                              ),
                              if (config['include_random_products'] == true)
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['random_product_count'] as num?)?.toInt())
                                      ? (config['random_product_count'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Random product count'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['random_product_count'] = count; _update(key, config); } },
                                ),
                            ]),
                          ),
                        );
                      }),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, <String, dynamic>{
                        ...value, 'version': 1, 'pages': pages,
                      }),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Save Ads Settings'),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _OrderConfirmationSettingsPage extends StatefulWidget {
  const _OrderConfirmationSettingsPage({required this.initial, required this.onChooseMedia, required this.onUploadLottie});
  final Map<String, dynamic> initial;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;
  @override
  State<_OrderConfirmationSettingsPage> createState() => _OrderConfirmationSettingsPageState();
}

class _OrderConfirmationSettingsPageState extends State<_OrderConfirmationSettingsPage> {
  late Map<String, dynamic> value;
  late final TextEditingController title;
  late final TextEditingController description;
  late final TextEditingController animationUrl;
  late final Map<String, TextEditingController> colorControllers;
  bool mediaBusy = false;
  static const colorKeys = <String>['background_color','surface_color','primary_color','accent_color','text_color','muted_color'];

  @override
  void initState() {
    super.initState();
    value = <String, dynamic>{..._defaultOrderConfirmationConfig, ...widget.initial};
    title = TextEditingController(text: (value['title'] ?? '').toString());
    description = TextEditingController(text: (value['description'] ?? '').toString());
    animationUrl = TextEditingController(text: (value['animation_url'] ?? '').toString());
    colorControllers = {for (final key in colorKeys) key: TextEditingController(text: (value[key] ?? '').toString())};
  }

  @override
  void dispose() {
    title.dispose(); description.dispose(); animationUrl.dispose();
    for (final c in colorControllers.values) { c.dispose(); }
    super.dispose();
  }

  void update(String key, dynamic next) => setState(() => value[key] = next);

  Color previewColor(String key, Color fallback) {
    final raw = (value[key] ?? '').toString().trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)) return fallback;
    return Color(0xFF000000 | int.parse(raw, radix: 16));
  }

  Widget sectionHeading(IconData icon, String heading, String detail) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(children: [
      Container(width: 38, height: 38, decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: _designerPurple)),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(heading, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerText)),
        Text(detail, style: const TextStyle(fontSize: 12, color: _designerMuted)),
      ])),
    ]),
  );

  Widget previewAnimation(Color accent) {
    final url = (value['animation_url'] ?? '').toString().trim();
    final height = ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(70.0, 180.0).toDouble();
    if (value['enabled'] == false) return SizedBox(height: 60, child: Icon(Icons.animation_outlined, color: accent, size: 40));
    if (url.isEmpty) return SizedBox(height: height, child: Icon(Icons.verified_rounded, color: accent, size: 72));
    if (value['animation_type'] == 'image') {
      return SizedBox(height: height, width: double.infinity, child: Image.network(url, key: UniqueKey(), fit: BoxFit.contain,
        gaplessPlayback: true, errorBuilder: (_, __, ___) => Icon(Icons.broken_image_outlined, color: accent, size: 40)));
    }
    return SizedBox(height: height, width: double.infinity, child: Lottie.network(url, key: UniqueKey(),
      fit: BoxFit.contain, repeat: value['animation_repeat'] != false,
      errorBuilder: (_, __, ___) => Icon(Icons.animation_outlined, color: accent, size: 40)));
  }

  Widget previewRow(String key, String label, String sample, Color textColor, Color muted) {
    if (value[key] == false) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(color: muted, fontSize: 11))),
      Flexible(child: Text(sample, textAlign: TextAlign.end, style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w700))),
    ]));
  }

  Widget livePreview() {
    final bg = previewColor('background_color', const Color(0xFFF5F7FB));
    final surface = previewColor('surface_color', Colors.white);
    final primary = previewColor('primary_color', _designerPurple);
    final accent = previewColor('accent_color', const Color(0xFF16A05A));
    final textColor = previewColor('text_color', const Color(0xFF202733));
    final muted = previewColor('muted_color', const Color(0xFF727985));
    final minimal = value['design'] == 'minimal';
    final celebration = value['design'] == 'celebration';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18), border: Border.all(color: _designerBorder)),
      child: Column(children: [
        if (!minimal) Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.verified_user_rounded, color: accent, size: 17), const SizedBox(width: 7),
            Expanded(child: Text(celebration ? 'GREAT NEWS!' : 'ORDER CONFIRMED', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w900))),
            if (value['show_order_id'] != false) Text('#602', style: TextStyle(color: primary, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(height: 6),
        if (value['enabled'] != false) previewAnimation(accent),
        if (value['show_title'] != false) Text(title.text.isEmpty ? 'Order placed successfully!' : title.text,
          textAlign: TextAlign.center, style: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.w900)),
        if (value['show_description'] != false) Padding(padding: const EdgeInsets.only(top: 5, bottom: 8),
          child: Text(description.text.isEmpty ? 'Thank you! Your order has been sent to the store.' : description.text,
            textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11))),
        Container(width: double.infinity, padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('ORDER SUMMARY', style: TextStyle(color: textColor, fontSize: 10, fontWeight: FontWeight.w900)),
            previewRow('show_order_id','Order ID','#602',textColor,muted),
            previewRow('show_amount','Order amount','₹739.00',textColor,muted),
            previewRow('show_payment_status','Payment status','SUCCESS',textColor,muted),
            previewRow('show_order_status','Order status','ON-HOLD',textColor,muted),
            previewRow('show_payment_method','Payment method','Cash on delivery',textColor,muted),
            previewRow('show_customer_name','Customer','Customer name',textColor,muted),
            previewRow('show_order_date','Order date','23/12/2026',textColor,muted),
            previewRow('show_shipping_address','Shipping address','Delivery address',textColor,muted),
            previewRow('show_items','Order items','Wireless Headset × 1',textColor,muted),
          ])),
        if (value['show_recommended_products'] != false) Padding(padding: const EdgeInsets.only(top: 8),
          child: Align(alignment: Alignment.centerLeft, child: Text('You may also like · Product cards',
            style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w800)))),
      ]),
    );
  }

  Widget card(Widget child) => Card(color: _designerSurface, elevation: 0, margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: _designerBorder)),
    child: Padding(padding: const EdgeInsets.all(15), child: child));

  Widget toggle(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero, dense: true, title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
    value: value[key] != false, onChanged: (next) => update(key, next), activeColor: _designerPurple,
  );

  Future<void> chooseMedia() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url;
        value['animation_attachment_id'] = (media['id'] ?? 0) is num ? media['id'] : int.tryParse((media['id'] ?? '0').toString()) ?? 0;
        value['animation_type'] = 'image';
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  Future<void> uploadLottie() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final uploaded = await widget.onUploadLottie();
      if (!mounted || uploaded == null) return;
      final url = (uploaded['animation_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url; value['animation_type'] = 'lottie';
        value['animation_tenant_id'] = uploaded['tenant_id'] ?? ''; value['animation_attachment_id'] = 0;
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final custom = value['design'] == 'custom';
    return Theme(
      data: Theme.of(context).copyWith(scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0)),
      child: Scaffold(
        backgroundColor: _designerBackground,
        appBar: AppBar(title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [Padding(padding: const EdgeInsets.only(right: 12), child: Center(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(20)),
            child: const Text('LIVE PREVIEW', style: TextStyle(color: _designerPurple, fontSize: 9, fontWeight: FontWeight.w900)),
          )))],
        ),
        body: Column(children: [
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 18), children: [
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.phone_android_rounded, 'Live preview', 'Changes appear here before you apply them.'),
              livePreview(),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.palette_outlined, 'Confirmation design', 'Choose the layout and success animation.'),
              DropdownButtonFormField<String>(
                value: (value['design'] ?? 'premium').toString(),
                decoration: const InputDecoration(labelText: 'Design', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'premium', child: Text('Premium success card')),
                  DropdownMenuItem(value: 'celebration', child: Text('Celebration')),
                  DropdownMenuItem(value: 'minimal', child: Text('Minimal')),
                  DropdownMenuItem(value: 'custom', child: Text('Custom colours')),
                ],
                onChanged: (next) { if (next != null) update('design', next); },
              ),
              if (custom) ...[
                const SizedBox(height: 12), const Text('Theme colours', style: TextStyle(fontWeight: FontWeight.w800)),
                for (final key in colorKeys) Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
                  controller: colorControllers[key], decoration: InputDecoration(labelText: key.replaceAll('_', ' '), border: const OutlineInputBorder()),
                  onChanged: (next) => update(key, next.trim()),
                )),
              ],
              const SizedBox(height: 8),
              toggle('enabled', 'Show success animation'),
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['title'] = v)),
              const SizedBox(height: 10),
              TextField(controller: description, minLines: 2, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['description'] = v)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: (value['animation_type'] ?? 'lottie').toString(),
                decoration: const InputDecoration(labelText: 'Animation type', border: OutlineInputBorder()),
                items: const [DropdownMenuItem(value: 'lottie', child: Text('Lottie JSON URL')),
                  DropdownMenuItem(value: 'image', child: Text('Image / GIF from Media Library'))],
                onChanged: (next) { if (next != null) update('animation_type', next); },
              ),
              const SizedBox(height: 10),
              TextField(controller: animationUrl, decoration: const InputDecoration(labelText: 'Animation URL', hintText: 'https://…', border: OutlineInputBorder()),
                onChanged: (v) => update('animation_url', v.trim())),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: mediaBusy ? null : uploadLottie, icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Upload Lottie JSON from phone')),
              OutlinedButton.icon(onPressed: mediaBusy ? null : chooseMedia,
                icon: mediaBusy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.photo_library_outlined),
                label: Text(mediaBusy ? 'Opening WordPress Media Library…' : 'Choose image / GIF from WordPress Media Library')),
              toggle('animation_repeat', 'Repeat animation'),
              Row(children: [
                const Expanded(child: Text('Animation height', style: TextStyle(fontWeight: FontWeight.w600))),
                Text((value['animation_height'] ?? 190).toString() + ' px', style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
              ]),
              Slider(value: ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(90.0, 360.0).toDouble(),
                min: 90, max: 360, divisions: 54, onChanged: (next) => update('animation_height', next.round())),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.tune_rounded, 'Order information visibility', 'Switch each row on or off in the confirmation screen.'),
              toggle('show_title', 'Title'), toggle('show_description', 'Description'), toggle('show_order_id', 'Order ID'),
              toggle('show_amount', 'Order amount'), toggle('show_payment_status', 'Payment status'),
              toggle('show_order_status', 'Order status'), toggle('show_payment_method', 'Payment method'),
              toggle('show_customer_name', 'Customer name'), toggle('show_order_date', 'Order date'),
              toggle('show_items', 'Order items'), toggle('show_shipping_address', 'Shipping address'),
              toggle('show_recommended_products', 'Recommended products'),
            ])),
          ])),
          SafeArea(top: false, child: Container(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
            decoration: BoxDecoration(color: _designerSurface, border: Border(top: BorderSide(color: _designerBorder))),
            child: SizedBox(width: double.infinity, height: 48, child: FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(<String, dynamic>{...value}),
              icon: const Icon(Icons.check_rounded), label: const Text('Apply Order Settings', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(backgroundColor: _designerPurple, foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            )),
          )),
        ]),
      ),
    );
  }
}

class _CountdownDateTimeSettings extends StatefulWidget {
  const _CountdownDateTimeSettings({required this.initialValue, required this.onChanged});
  final String initialValue;
  final ValueChanged<String> onChanged;

  @override
  State<_CountdownDateTimeSettings> createState() => _CountdownDateTimeSettingsState();
}

class _CountdownDateTimeSettingsState extends State<_CountdownDateTimeSettings> {
  DateTime? _value;

  @override
  void initState() {
    super.initState();
    _value = DateTime.tryParse(widget.initialValue);
  }

  String _label() {
    final value = _value;
    if (value == null) return 'Select countdown date and time';
    final date = '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
    final time = '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
    return '$date · $time';
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final initial = _value ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (!mounted || time == null) return;
    final next = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!next.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a future date and time.')),
      );
      return;
    }
    setState(() => _value = next);
    widget.onChanged(next.toIso8601String());
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _pick,
    icon: const Icon(Icons.event_available_outlined),
    label: Text(_label()),
  );
}

class _DesignerAppSettingsPage extends StatefulWidget {
  const _DesignerAppSettingsPage({required this.onChooseMedia});
  final Future<Map<String, dynamic>?> Function() onChooseMedia;

  @override
  State<_DesignerAppSettingsPage> createState() => _DesignerAppSettingsPageState();
}

class _DesignerAppSettingsPageState extends State<_DesignerAppSettingsPage> {
  static String get _storageKey => ArkTenantScope.key('designer_splash_config');
  final _durationController = TextEditingController(text: '3');
  String _imageUrl = '';
  int _attachmentId = 0;
  String _fit = 'contain';
  double _imageScale = 1;
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        _imageUrl = (data['image_url'] ?? '').toString();
        _attachmentId = (data['attachment_id'] as num?)?.toInt() ?? 0;
        _enabled = data['enabled'] == true && _imageUrl.isNotEmpty;
        _durationController.text = ((data['duration_seconds'] as num?)?.toInt() ?? 3).toString();
        _imageScale = ((data['image_scale'] as num?)?.toDouble() ?? 1).clamp(.25, 2.0).toDouble();
        _fit = (data['fit'] ?? 'contain').toString();
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final seconds = int.tryParse(_durationController.text.trim());
    if (seconds == null || seconds < 1 || seconds > 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash duration must be between 1 and 15 seconds.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode({
        'enabled': _enabled && _imageUrl.isNotEmpty,
        'image_url': _imageUrl,
        'attachment_id': _attachmentId,
        'duration_seconds': seconds,
        'image_scale': _imageScale,
        'fit': _fit,
      }));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash settings saved on this device.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseImage() async {
    final media = await widget.onChooseMedia();
    if (!mounted || media == null) return;
    final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selected Media Library image has no URL.')),
      );
      return;
    }
    setState(() {
      _imageUrl = url;
      _attachmentId = (media['id'] as num?)?.toInt() ?? int.tryParse((media['id'] ?? '0').toString()) ?? 0;
    });
  }

  void _removeImage() => setState(() {
    _imageUrl = '';
    _attachmentId = 0;
  });

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final fit = switch (_fit) {
      'cover' => BoxFit.cover,
      'fill' => BoxFit.fill,
      _ => BoxFit.contain,
    };
    return Theme(
      data: ThemeData.light().copyWith(scaffoldBackgroundColor: Colors.white),
      child: Scaffold(
        key: const ValueKey('designer-app-settings-page'),
        backgroundColor: Colors.white,
        appBar: AppBar(title: const Text('App Settings')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              elevation: 0,
              color: const Color(0xFFF4F1F8),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Splash Screen · Live Preview', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Container(
                    height: 210,
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: _imageUrl.isEmpty
                        ? const Center(child: Text('Choose a WordPress image or GIF'))
                        : Center(
                            child: Transform.scale(
                              scale: _imageScale,
                              child: Image.network(
                                _imageUrl,
                                fit: fit,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  Text(_imageUrl.isEmpty ? 'No splash image selected' : 'WordPress attachment #$_attachmentId',
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable launch splash screen',
                style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(_imageUrl.isEmpty
                  ? 'Choose an uploaded image first. No built-in app logo will be shown.'
                  : 'Show only this uploaded image before the Home page opens.'),
              value: _enabled && _imageUrl.isNotEmpty,
              onChanged: _imageUrl.isEmpty ? null : (value) => setState(() => _enabled = value),
            ),
            OutlinedButton.icon(
              onPressed: _chooseImage,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose from WordPress Media Library'),
            ),
            if (_imageUrl.isNotEmpty)
              TextButton.icon(
                onPressed: _removeImage,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove splash image'),
              ),
            TextField(
              controller: _durationController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Splash duration (seconds)',
                helperText: '1 to 15 seconds',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _fit,
              decoration: const InputDecoration(labelText: 'Image display size'),
              items: const [
                DropdownMenuItem(value: 'contain', child: Text('Contain · show full image')),
                DropdownMenuItem(value: 'cover', child: Text('Cover · fill screen')),
                DropdownMenuItem(value: 'fill', child: Text('Fill · stretch to screen')),
              ],
              onChanged: (value) => setState(() => _fit = value ?? 'contain'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(child: Text('Image scale')),
              Text('${(_imageScale * 100).round()}%'),
            ]),
            Slider(
              min: .25,
              max: 2,
              divisions: 35,
              value: _imageScale,
              onChanged: (value) => setState(() => _imageScale = value),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: const Text('Save Splash Settings'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerGalleryMediaPreview extends StatefulWidget {
  const _DesignerGalleryMediaPreview({
    super.key, required this.imageUrls, required this.height, required this.radius,
    required this.autoplay, required this.interval, required this.fit,
  });
  final List<String> imageUrls;
  final double height;
  final double radius;
  final bool autoplay;
  final Duration interval;
  final String fit;
  @override
  State<_DesignerGalleryMediaPreview> createState() => _DesignerGalleryMediaPreviewState();
}

class _DesignerGalleryMediaPreviewState extends State<_DesignerGalleryMediaPreview> {
  late final PageController _controller;
  Timer? _timer;
  int _index = 0;
  @override
  void initState() { super.initState(); _controller = PageController(); _restartTimer(); }
  @override
  void didUpdateWidget(covariant _DesignerGalleryMediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoplay != widget.autoplay || oldWidget.interval != widget.interval || oldWidget.imageUrls.length != widget.imageUrls.length) _restartTimer();
  }
  void _restartTimer() {
    _timer?.cancel();
    if (!widget.autoplay || widget.imageUrls.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.imageUrls.length;
      _controller.animateToPage(next, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    });
  }
  @override
  void dispose() { _timer?.cancel(); _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity, height: widget.height,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius.clamp(0, 60).toDouble()),
      child: PageView.builder(
        controller: _controller, itemCount: widget.imageUrls.length,
        onPageChanged: (value) => setState(() => _index = value),
        itemBuilder: (_, index) => Image.network(
          widget.imageUrls[index],
          fit: widget.fit == 'cover' ? BoxFit.cover : BoxFit.contain,
          width: double.infinity, height: double.infinity, gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
        ),
      ),
    ),
  );
}
class _DesignerComponentEditor extends StatefulWidget {
  const _DesignerComponentEditor({
    required this.component,
    required this.onChanged,
    required this.onSave,
    required this.onDelete,
    required this.visualBuilder,
    required this.onChooseMedia,
    required this.pageConfig,
  });

  final DesignerComponent component;
  final VoidCallback onChanged;
  final Future<void> Function() onSave;
  final Future<void> Function() onDelete;
  final Widget Function() visualBuilder;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerComponentEditor> createState() => _DesignerComponentEditorState();
}

class _DesignerComponentEditorState extends State<_DesignerComponentEditor> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _addingChild = false;
  bool _savingNow = false;
  DesignerComponent get item => widget.component;

  Future<bool> _saveOnce() async {
    if (_savingNow) return false;
    setState(() => _savingNow = true);
    try {
      await widget.onSave();
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Component was not closed because save failed: ' + _friendlyDesignerError(error))),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _savingNow = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _title.text = item.title;
    _description.text = (item.properties['description'] ?? '').toString();
  }

  @override
  void dispose() { _title.dispose(); _description.dispose(); super.dispose(); }

  void _change(String key, dynamic value) {
    setState(() {
      item.properties[key] = value;
      // Keep the native Designer model and the published Shopping renderer in sync.
      const aliases = <String, String>{
        'background_color': 'section_background',
        'title_color': 'text_color',
        'height': 'height_px',
        'max_cross_axis_extent': 'max_width_px',
        'border_radius': 'corner_radius',
        'cross_axis_count': 'columns',
        'cross_aspect_ratio': 'card_aspect_ratio',
        'elevation': 'card_depth',
        'fixed_grid_view_count': 'limit',
        'arrows': 'show_arrows',
        'dots': 'show_dots',
        'pause': 'pause_on_interaction',
      };
      final alias = aliases[key];
      if (alias != null) item.properties[alias] = value;
      if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') {
        if (key == 'height') item.properties['promo_card_height'] = (value as num).toDouble().clamp(112, 240);
        if (key == 'promo_card_height') item.properties['height'] = value;
      }
      if (key == 'width') item.properties['width_pct'] = ((value as num).toDouble() * 100);
      if (key == 'autoplay_seconds') item.properties['interval_ms'] = ((value as num).toDouble() * 1000).round();
      if (key == 'fade') item.properties['transition'] = value == true ? 'fade' : 'slide';
      if (key == 'view_fraction') item.properties['card_width'] = value;
      if (key == 'enabled') item.enabled = value == true;
      if (key == 'main_axis_spacing' || key == 'cross_axis_spacing') {
        item.properties['item_gap'] = value;
      }
      if (key == 'parent_category_id') item.properties['category_id'] = value;
      if (key == 'source_id' && item.properties['source'] == 'category') {
        item.properties['category_id'] = value;
      }
      if (key == 'source_id' && item.properties['source'] == 'tag') {
        item.properties['tag_id'] = value;
      }
      if (key == 'show_all_categories') {
        item.properties['limit'] = value == true ? 100 : 8;
        item.properties['fixed_grid_view_count'] = item.properties['limit'];
      }
    });
    widget.onChanged();
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Card(
      elevation: 0,
      color: _designerSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: const BorderSide(color: _designerBorder)),
      child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerPurple)),
        const SizedBox(height: 10),
        ...children,
      ])),
    ),
  );

  Widget _slider(String label, String key, {double min = 0, double max = 300}) {
    final raw = (item.properties[key] as num?)?.toDouble() ?? min;
    final value = raw.clamp(min, max).toDouble();
    final decimals = (min < 0 || max <= 2.5) ? 2 : 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label)),
          Text(key == 'width'
              ? '${(value * 100).round()}%'
              : value.toStringAsFixed(decimals),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        Slider(
          value: value,
          min: min,
          max: max,
          // Pixel dimensions, spacing and elevation are integer-valued in the
          // WordPress schema. Prevent fractional values that PHP sanitizes
          // (for example card_depth 13.30 -> 13) before Publish verification.
          divisions: decimals == 0 ? (max - min).round().clamp(1, 1000) : null,
          activeColor: _designerPurple,
          onChanged: (next) => _change(key, decimals == 0 ? next.roundToDouble() : next),
        ),
      ]),
    );
  }

  Widget _switch(String label, String key) => SwitchListTile(
    contentPadding: EdgeInsets.zero, title: Text(label), activeColor: _designerPurple,
    value: key == 'enabled' ? item.enabled : item.properties[key] == true,
    onChanged: (value) {
      if (key == 'enabled') {
        setState(() {
          item.enabled = value;
          item.properties['visible'] = value;
        });
        widget.onChanged();
      } else {
        _change(key, value);
      }
    },
  );

  Widget _childrenPanel() {
    final children = (item.properties['children'] is List
            ? List<dynamic>.from(item.properties['children'] as List)
            : <dynamic>[])
        .where((value) {
          if (value is! Map) return false;
          final type = (value['type'] ?? 'image').toString().toLowerCase();
          return type == 'image' || type == 'video';
        })
        .toList();

    return _section('Children', [
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('designer-add-child-image'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              final source = (media['source_url'] ?? '').toString().trim();
              if (source.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('The selected media has no usable image URL.')),
                );
                return;
              }
              final updated = List<dynamic>.from(item.properties['children'] is List
                  ? item.properties['children'] as List
                  : const <dynamic>[]);
              final mime = (media['mime_type'] ?? 'image/jpeg').toString();
              updated.removeWhere((value) => value is! Map ||
                  !['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase()));
              updated.add(<String, dynamic>{
                'type': mime.startsWith('video/') ? 'video' : 'image',
                'attachment_id': media['id'],
                'image_url': mime.startsWith('video/') ? '' : source,
                'video_url': mime.startsWith('video/') ? source : '',
                'source_url': source,
                'mime_type': mime,
                'title': '',
                'alt_text': (media['alt_text'] ?? '').toString(),
                'active': true,
              });
              _change('children', updated);
            } catch (error) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not open WordPress Media Library: ' + _friendlyDesignerError(error))),
                );
              }
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
          icon: _addingChild
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add_photo_alternate_outlined),
          label: Text(_addingChild ? 'Opening Media Library…' : 'Add image from Media Library'),
        ),
      ),
      const SizedBox(height: 12),
      if (children.isEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          decoration: BoxDecoration(
            color: _designerField,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _designerBorder),
          ),
          child: const Column(children: [
            Icon(Icons.photo_library_outlined, size: 34, color: _designerMuted),
            SizedBox(height: 8),
            Text('No images added yet', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('Add images from your WordPress Media Library.', textAlign: TextAlign.center,
                style: TextStyle(color: _designerMuted, fontSize: 12)),
          ]),
        )
      else
        ...children.asMap().entries.map((entry) {
          final child = Map<String, dynamic>.from(entry.value as Map);
          final type = (child['type'] ?? 'image').toString().toLowerCase();
          final src = (child['image_url'] ?? child['video_url'] ?? child['source_url'] ?? '').toString();
          final customTitle = (child['title'] ?? '').toString().trim();
          return Card(
            key: ValueKey('designer-child-${item.id}-${entry.key}'),
            color: _designerField,
            elevation: 0,
            child: ListTile(
              onTap: () => _editChild(entry.key),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 58, height: 58,
                  child: src.isEmpty
                      ? const ColoredBox(color: _designerBorder, child: Icon(Icons.image_outlined))
                      : Image.network(src, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerBorder,
                              child: Icon(Icons.broken_image_outlined))),
                ),
              ),
              title: Text(customTitle.isEmpty ? 'Image ${entry.key + 1}' : customTitle,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(type == 'video' ? 'VIDEO' : 'IMAGE'),
              trailing: IconButton(
                tooltip: 'Delete image',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () {
                  final updated = List<dynamic>.from(item.properties['children'] as List? ?? const <dynamic>[]);
                  final matching = updated.where((value) => value is Map &&
                      ['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase())).toList();
                  if (entry.key < matching.length) {
                    final target = matching[entry.key];
                    updated.remove(target);
                    _change('children', updated);
                  }
                },
              ),
            ),
          );
        }),
      if (children.length > 1) ...[
        const SizedBox(height: 10),
        const Text('Reorder images', style: TextStyle(fontWeight: FontWeight.w800)),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          onReorder: (oldIndex, newIndex) {
            final updated = children.map((value) => Map<String, dynamic>.from(value as Map)).toList();
            if (newIndex > oldIndex) newIndex--;
            final moved = updated.removeAt(oldIndex);
            updated.insert(newIndex, moved);
            _change('children', updated);
          },
          children: children.asMap().entries.map((entry) => ListTile(
            key: ValueKey('child-order-${item.id}-${entry.key}'),
            leading: const Icon(Icons.drag_handle),
            title: Text((entry.value is Map && (entry.value as Map)['title']?.toString().trim().isNotEmpty == true)
                ? (entry.value as Map)['title'].toString()
                : 'Image ${entry.key + 1}'),
          )).toList(),
        ),
      ],
    ]);
  }

  Widget _titlePanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Title', [
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Title'),
          onChanged: (value) { item.title = value; widget.onChanged(); setState(() {}); },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Description'),
          onChanged: (value) => _change('description', value),
        ),
        _switch('Show Title', 'show_title'),
        const SizedBox(height: 8),
        const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
            ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
            ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
          ],
          selected: {['left', 'center', 'right'].contains((item.properties['title_text_align'] ?? 'left').toString()) ? (item.properties['title_text_align'] ?? 'left').toString() : 'left'},
          onSelectionChanged: (selection) => _change('title_text_align', selection.first),
        ),
        const SizedBox(height: 10),
        _slider('Title to Content Gap', 'title_bottom_spacing', min: 0, max: 60),
        _switch('Countdown Time', 'countdown_enabled'),
        if (item.properties['countdown_enabled'] == true) ...[
          _CountdownDateTimeSettings(
            initialValue: (item.properties['countdown_time'] ?? '').toString(),
            onChanged: (value) => _change('countdown_time', value),
          ),
          _slider('Countdown Size', 'countdown_size', min: 10, max: 40),
          const Text('Title + Countdown Layout', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
              ButtonSegment(value: 'center', label: Text('Centre'), icon: Icon(Icons.format_align_center)),
              ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ButtonSegment(value: 'stack', label: Text('Stack'), icon: Icon(Icons.view_agenda_outlined)),
            ],
            selected: {(item.properties['title_countdown_layout'] ?? 'left').toString()},
            onSelectionChanged: (selection) => _change('title_countdown_layout', selection.first),
          ),
          const Text('Countdown Position (Stack mode)', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left')),
              ButtonSegment(value: 'center', label: Text('Centre')),
              ButtonSegment(value: 'right', label: Text('Right')),
            ],
            selected: {['left', 'center', 'right'].contains((item.properties['countdown_alignment'] ?? 'left').toString()) ? (item.properties['countdown_alignment'] ?? 'left').toString() : 'left'},
            onSelectionChanged: (selection) => _change('countdown_alignment', selection.first),
          ),
          _colorChoice('Countdown Box Colour', 'countdown_background_color', const ['#51408F', '#202033', '#16734A', '#B23B32', '#1B6CA8', '#FFFFFF']),
          _colorChoice('Countdown Number Colour', 'countdown_text_color', const ['#FFFFFF', '#202033', '#51408F', '#16734A', '#B23B32', '#1B6CA8']),
          _colorChoice('Countdown Label Colour', 'countdown_label_color', const ['#EDE7F8', '#FFFFFF', '#202033', '#51408F', '#FFF0E6', '#E8F6F0']),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hide component when countdown ends'),
            value: item.properties['countdown_auto_hide'] != false,
            onChanged: (value) => _change('countdown_auto_hide', value),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _openTextStyle,
          icon: const Icon(Icons.text_format_rounded),
          label: const Text('Title Text Style'),
        ),
      ]),
    ],
  );

  Widget _openColorPanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Color', [
        _colorChoice('Background Color', 'background_color', const ['#FFFFFF', '#F7F7FA', '#F1ECFF', '#E8F6F0', '#FFF0E6', '#202033']),
        _colorChoice('Title Color', 'title_color', const ['#24212B', '#51408F', '#FFFFFF', '#B23B32', '#16734A']),
        _colorChoice('Text Color', 'text_color', const ['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A']),
      ]),
    ],
  );

  Widget _backgroundImageSettings() {
    final imageUrl = (item.properties['background_image_url'] ?? '').toString();
    final alignment = (item.properties['background_image_alignment'] ?? 'center').toString();
    final fit = (item.properties['background_image_fit'] ?? 'cover').toString();
    final screenWidth = MediaQuery.of(context).size.width;
    final marginWidth = ((item.properties['margin_left'] as num?)?.toDouble() ?? 0) + ((item.properties['margin_right'] as num?)?.toDouble() ?? 0);
    final paddingWidth = ((item.properties['padding_left'] as num?)?.toDouble() ?? 12) + ((item.properties['padding_right'] as num?)?.toDouble() ?? 12);
    final availableWidth = (screenWidth - marginWidth - paddingWidth).clamp(80, screenWidth);
    final widthFactor = ((item.properties['width'] as num?)?.toDouble() ?? 1).clamp(.2, 1.0);
    final maxExtent = (item.properties['max_cross_axis_extent'] as num?)?.toDouble();
    final cardWidth = (availableWidth * widthFactor).clamp(80, maxExtent ?? availableWidth).toDouble();
    final cardHeight = ((item.properties['height'] ?? item.properties['height_px']) as num?)?.toDouble() ?? 180;
    final recommendedWidth = (cardWidth * 2).round();
    final recommendedHeight = (cardHeight * 2).round();
    return _section('Background Image / GIF', [
      const Text(
        'Set an image or animated GIF behind this component. Child cards remain in front.',
        style: TextStyle(color: _designerMuted, fontSize: 12),
      ),
      const SizedBox(height: 8),
      if (imageUrl.isNotEmpty)
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(imageUrl, height: 110, width: double.infinity,
            fit: _designerBackgroundFit(fit),
            alignment: _designerBackgroundAlignment(alignment),
            errorBuilder: (_, __, ___) => const SizedBox(height: 80,
              child: Center(child: Icon(Icons.broken_image_outlined)))),
        ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          icon: const Icon(Icons.wallpaper_outlined),
          label: Text(imageUrl.isEmpty ? 'Choose Background' : 'Change Background'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              _change('background_image_url', media['source_url'] ?? '');
              _change('background_image_mime_type', media['mime_type'] ?? 'image/jpeg');
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
        )),
        if (imageUrl.isNotEmpty) ...[
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Remove background image',
            onPressed: () {
              _change('background_image_url', '');
              _change('background_image_mime_type', '');
            },
            icon: const Icon(Icons.delete_outline, color: Colors.red),
          ),
        ],
      ]),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: const ['top_left','top_center','top_right','center_left','center','center_right','bottom_left','bottom_center','bottom_right'].contains(alignment) ? alignment : 'center',
        decoration: const InputDecoration(labelText: 'Background Image Position'),
        items: const [
          DropdownMenuItem(value: 'top_left', child: Text('Top left')),
          DropdownMenuItem(value: 'top_center', child: Text('Top center')),
          DropdownMenuItem(value: 'top_right', child: Text('Top right')),
          DropdownMenuItem(value: 'center_left', child: Text('Center left')),
          DropdownMenuItem(value: 'center', child: Text('Center')),
          DropdownMenuItem(value: 'center_right', child: Text('Center right')),
          DropdownMenuItem(value: 'bottom_left', child: Text('Bottom left')),
          DropdownMenuItem(value: 'bottom_center', child: Text('Bottom center')),
          DropdownMenuItem(value: 'bottom_right', child: Text('Bottom right')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_alignment', value); },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: const ['cover','contain','fill','fit_width','fit_height'].contains(fit) ? fit : 'cover',
        decoration: const InputDecoration(labelText: 'Background Image Fit'),
        items: const [
          DropdownMenuItem(value: 'cover', child: Text('Cover (fill area)')),
          DropdownMenuItem(value: 'contain', child: Text('Contain (show full image)')),
          DropdownMenuItem(value: 'fill', child: Text('Stretch to fit')),
          DropdownMenuItem(value: 'fit_width', child: Text('Fit width')),
          DropdownMenuItem(value: 'fit_height', child: Text('Fit height')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_fit', value); },
      ),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: _designerField, borderRadius: BorderRadius.circular(10), border: Border.all(color: _designerBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Auto image size suggestion', style: TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
          const SizedBox(height: 4),
          Text('Estimated card size: ' + cardWidth.round().toString() + ' × ' + cardHeight.round().toString() + ' logical px.'),
          Text('Recommended upload: ' + recommendedWidth.toString() + ' × ' + recommendedHeight.toString() + ' px (2× resolution).'),
          const Text('Keep the same aspect ratio to reduce cropping.', style: TextStyle(color: _designerMuted, fontSize: 11)),
        ]),
      ),
    ]);
  }

  Widget _settingsPanel(List<String> layouts) => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Settings', [
        _switch('Component Status', 'enabled'),
        DropdownButtonFormField<String>(
          initialValue: layouts.contains(item.layout) ? item.layout : layouts.first,
          decoration: const InputDecoration(labelText: 'Layout'),
          items: layouts.map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              item.layout = value;
              final prefix = item.type.toLowerCase();
              final suffix = value.toLowerCase().replaceFirst('${prefix} ', '').replaceAll(' ', '_');
              if (item.type == 'More' && value == 'Ads Sliders') {
                item.properties['designer_component_type'] = 'ads_slider';
                item.properties['layout_variant'] = 'slider';
              } else {
                item.properties['designer_component_type'] = '${prefix}_${suffix}';
                item.properties['layout_variant'] = suffix;
              }
              if (item.type == 'Product') {
                if (suffix == 'details') {
                  item.properties['product_detail_component'] = true;
                } else {
                  item.properties.remove('product_detail_component');
                }
              }
              if (item.type == 'Banner') item.properties['type'] = item.properties['designer_component_type'];
              if (item.type == 'Category') item.properties['category_layout'] = suffix;
            });
            widget.onChanged();
          },
        ),
        if (item.type == 'Category') ...[
          _switch('Show All Categories', 'show_all_categories'),
          TextFormField(
            initialValue: (item.properties['parent_category_id'] ?? 0).toString(),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Parent Category ID (0 = all)'),
            onChanged: (value) => _change('parent_category_id', int.tryParse(value) ?? 0),
          ),
        ],
        if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') ...[
          _section('Ads Sliders · Campaign source', [
            _switch('Ads component ON / OFF', 'ads_enabled'),
            const Text('Only published, scheduled and product-eligible campaigns are shown.', style: TextStyle(fontSize: 12, color: _designerMuted)),
            _switch('Use all active campaigns', 'use_all_campaigns'),
            if (item.properties['use_all_campaigns'] != true)
              TextFormField(initialValue: ((item.properties['campaign_ids'] as List?) ?? const []).join(','),
                decoration: const InputDecoration(labelText: 'Campaign IDs (comma separated)', helperText: 'Enter selected WordPress campaign IDs'),
                keyboardType: TextInputType.number,
                onChanged: (value) => _change('campaign_ids', value.split(',').map((part) => int.tryParse(part.trim())).whereType<int>().where((id) => id > 0).toList())),
            _switch('Show Trending Items with ads', 'show_trending_items'),
            DropdownButtonFormField<String>(initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(item.properties['trending_source']) ? item.properties['trending_source'] : 'best_selling',
              decoration: const InputDecoration(labelText: 'Trending product source'),
              items: const [DropdownMenuItem(value:'best_selling',child:Text('Best Selling')),DropdownMenuItem(value:'new_arrivals',child:Text('New Arrivals')),DropdownMenuItem(value:'featured',child:Text('Featured')),DropdownMenuItem(value:'sale',child:Text('On Sale'))],
              onChanged:(value){if(value!=null)_change('trending_source',value);}),
            _slider('Trending product count', 'trending_limit', min: 1, max: 12),
            _switch('Automatic slide', 'promo_autoplay'),
            _switch('Use Promo campaign auto-slide speed', 'use_campaign_speed'),
            _slider('App slide interval (ms)', 'promo_interval_ms', min: 1800, max: 9000),
            _switch('Show navigation arrows', 'show_arrows'),
            _switch('Show slide dots', 'show_dots'),
            DropdownButtonFormField<String>(
              initialValue: const ['contain','cover'].contains(item.properties['promo_image_fit']) ? item.properties['promo_image_fit'] : 'contain',
              decoration: const InputDecoration(labelText: 'Product image fit'),
              items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full product image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill image area'))],
              onChanged: (value) { if (value != null) _change('promo_image_fit', value); },
            ),
            _switch('Show campaign heading', 'show_campaign_heading'),
            _colorChoice('Campaign Heading Colour', 'campaign_heading_color', const ['#51408F','#202033','#16734A','#B23B32','#FFFFFF']),
            _switch('Show product image', 'show_product_image'),
            _switch('Show AD badge', 'show_ad_badge'),
            _switch('Show product title', 'show_product_title'),
            _switch('Show product price', 'show_product_price'),
            _switch('Show discount', 'show_discount'),
            _switch('Show original price', 'show_original_price'),
            _switch('Include random product picks', 'include_random_products'),
            if (item.properties['include_random_products'] == true)
              _slider('Random product count', 'random_product_count', min: 1, max: 12),
          ]),
        ],
        if (item.type == 'Product') ...[
          if (item.layout.toLowerCase().contains('gallery')) ...[
            _section('Product Gallery Settings', [
              _switch('Show image gallery', 'show_gallery'),
              _switch('Automatic image slider', 'gallery_autoplay'),
              if (item.properties['gallery_autoplay'] == true)
                _slider('Image slider interval (seconds)', 'gallery_interval_seconds', min: 1, max: 15),
              _slider('Gallery image height', 'gallery_height', min: 180, max: 700),
              DropdownButtonFormField<String>(
                initialValue: ['contain', 'cover'].contains((item.properties['gallery_fit'] ?? 'contain').toString()) ? (item.properties['gallery_fit'] ?? 'contain').toString() : 'contain',
                decoration: const InputDecoration(labelText: 'Gallery image fit'),
                items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill area'))],
                onChanged: (value) { if (value != null) _change('gallery_fit', value); },
              ),
              _switch('Show image dots', 'show_dots'),
              _switch('Show image number', 'show_image_count'),
              _switch('Allow full-screen zoom', 'allow_zoom'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('details')) ...[
            _section('Product Title & Price', [
              _switch('Show product title', 'show_title'),
              _slider('Title font size', 'title_font_size', min: 14, max: 42),
              _switch('Show price', 'show_price'),
              _switch('Show sale price', 'show_sale_price'),
              _switch('Show regular price', 'show_regular_price'),
              _switch('Show discount percentage', 'show_discount'),
              _slider('Price font size', 'price_font_size', min: 16, max: 40),
            ]),
            _section('Product Actions', [
              _switch('Show Wishlist', 'show_wishlist'),
              _switch('Show Share', 'show_share'),
              _switch('Show Add to Cart', 'show_add_to_cart'),
              _switch('Show Buy Now', 'show_buy_now'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('description')) ...[
            _section('Description Settings', [
              _switch('Show description', 'show_description'),
              _slider('Description text size', 'description_font_size', min: 10, max: 28),
              _slider('Characters before Read more', 'description_max_chars', min: 20, max: 500),
              _switch('Show images inside description', 'show_description_images'),
              TextFormField(initialValue: (item.properties['read_more_label'] ?? 'Read more').toString(), decoration: const InputDecoration(labelText: 'Read more button label'), onChanged: (value) => _change('read_more_label', value)),
              TextFormField(initialValue: (item.properties['read_less_label'] ?? 'Read less').toString(), decoration: const InputDecoration(labelText: 'Read less button label'), onChanged: (value) => _change('read_less_label', value)),
            ]),
          ],
          if (item.layout.toLowerCase().contains('attributes')) ...[
            _section('Product Information Fields', [
              _switch('Show SKU', 'show_sku'),
              _switch('Show Category', 'show_category'),
              _switch('Show Vendor', 'show_vendor'),
              _switch('Show GST / Tax', 'show_gst'),
              _switch('Show Weight', 'show_weight'),
              _switch('Show Stock status and quantity', 'show_stock'),
              _switch('Show product attributes', 'show_attributes'),
            ]),
          ],
          if (!item.layout.toLowerCase().contains('gallery') &&
              !item.layout.toLowerCase().contains('details') &&
              !item.layout.toLowerCase().contains('description') &&
              !item.layout.toLowerCase().contains('attributes')) ...[
            _section('Home Product Card Settings', [
              _switch('Show product image', 'show_product_image'),
              _slider('Product image height', 'product_image_height', min: 72, max: 360),
              _switch('Show product title', 'show_product_title'),
              _switch('Show product price', 'show_product_price'),
              _switch('Show discount percentage', 'show_product_discount'),
              _switch('Show Wishlist button', 'show_wishlist'),
              _switch('Show Share button', 'show_share'),
              _switch('Show Add to Cart button', 'show_add_to_cart'),
            ]),
            DropdownButtonFormField<String>(
              initialValue: (item.properties['source'] ?? 'latest').toString() == 'on_sale'
                  ? 'sale'
                  : (item.properties['source'] ?? 'latest').toString(),
              decoration: const InputDecoration(labelText: 'Product source'),
              items: const [
                DropdownMenuItem(value: 'latest', child: Text('Latest')),
                DropdownMenuItem(value: 'new_arrival', child: Text('New Arrival')),
                DropdownMenuItem(value: 'featured', child: Text('Featured')),
                DropdownMenuItem(value: 'category', child: Text('Category')),
                DropdownMenuItem(value: 'tag', child: Text('Product Tag')),
                DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                DropdownMenuItem(value: 'wishlist', child: Text('Wishlist')),
                DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                DropdownMenuItem(value: 'top_rated', child: Text('Top Rated')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() { item.properties['source'] = value; item.properties['source_id'] = 0; });
                widget.onChanged();
              },
            ),
            if (['category','tag'].contains(item.properties['source']))
              TextFormField(initialValue: (item.properties['source_id'] ?? 0).toString(), keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: '${item.properties['source'] == 'tag' ? 'Tag' : 'Category'} ID'),
                onChanged: (value) => _change('source_id', int.tryParse(value) ?? 0)),
          ],
        ],
      ]),
      _childrenPanel(),
      if (item.layout.toLowerCase().contains('grid') ||
          item.layout.toLowerCase().contains('slider') ||
          item.layout.toLowerCase().contains('scroll'))
        _backgroundImageSettings(),
    ],
  );

  Widget _stylePanel() {
    if (item.type != 'Banner') {
      return ListView(padding: const EdgeInsets.all(14), children: [
        _section('Style', [
          if (item.type == 'More') ...[
            DropdownButtonFormField<String>(
              initialValue: const ['premium','minimal','compact','custom'].contains(item.properties['ads_style']) ? item.properties['ads_style'] : 'premium',
              decoration: const InputDecoration(labelText: 'Ads Card Style'),
              items: const [
                DropdownMenuItem(value: 'premium', child: Text('Premium · soft elevation')),
                DropdownMenuItem(value: 'minimal', child: Text('Minimal · clean flat')),
                DropdownMenuItem(value: 'compact', child: Text('Compact · tight spacing')),
                DropdownMenuItem(value: 'custom', child: Text('Custom · use my values')),
              ],
              onChanged: (value) { if (value != null) _change('ads_style', value); },
            ),
            _slider('Product title font size', 'product_title_font_size', min: 10, max: 24),
            _slider('Product price font size', 'price_font_size', min: 10, max: 26),
            _colorChoice('Promo Card Background', 'promo_card_background', const ['#FFFFFF','#F7F7FA','#F1ECFF','#202033']),
            _colorChoice('AD Badge Background', 'promo_badge_background', const ['#51408F','#16734A','#B23B32','#202033']),
            _colorChoice('AD Badge Text', 'promo_badge_text', const ['#FFFFFF','#202033']),
            _colorChoice('Promo Price Color', 'promo_price_color', const ['#16734A','#51408F','#202033','#B23B32']),
            _colorChoice('Product Title Colour', 'product_title_color', const ['#24212B','#51408F','#FFFFFF','#16734A','#B23B32']),
            _colorChoice('Image Area Background', 'image_background_color', const ['#F5F3F8','#FFFFFF','#EDEAF2','#202033']),
            TextFormField(initialValue: (item.properties['ad_label'] ?? 'Ad').toString(), decoration: const InputDecoration(labelText: 'Ad label'), onChanged: (value) => _change('ad_label', value)),
          ],
          _switch('Italic', 'italic'),
          _slider('Font Size', 'title_font_size', min: 8, max: 72),
          _slider('Letter Spacing', 'letter_spacing', min: 0, max: 20),
          _slider('Word Spacing', 'word_spacing', min: 0, max: 30),
          OutlinedButton.icon(onPressed: _openTextStyle, icon: const Icon(Icons.font_download_outlined), label: Text('Font Family: ${item.properties['font_family'] ?? 'Roboto'}')),
        ]),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(14), children: [
      _section('Banner Style', [
        _switch('Control', 'control'),
        _switch('Autoplay', 'autoplay'),
        if (item.properties['autoplay'] == true) _slider('Autoplay interval (seconds)', 'autoplay_seconds', min: 2, max: 15),
        _slider('View Fraction', 'view_fraction', min: .4, max: 1),
        _switch('Fade', 'fade'),
        _switch('Pause on touch', 'pause'),
        _switch('Dot', 'dots'),
        _switch('Arrow', 'arrows'),
      ]),
    ]);
  }

  Future<void> _showComponentJson() async {
    final json = const JsonEncoder.withIndent('  ').convert(item.toPublishedSection());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(children: [
                const Expanded(child: Text('Live Component JSON', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
                IconButton(
                  tooltip: 'Copy JSON',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    // Clipboard is supplied by Flutter services without a plugin.
                    Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(item.toPublishedSection())));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Component JSON copied')));
                  },
                ),
                IconButton(
                  tooltip: 'Close JSON preview',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SelectableText(json, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openTextStyle() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerTextStylePage(
        properties: Map<String, dynamic>.from(item.properties),
      )),
    );
    if (result != null) {
      setState(() => item.properties.addAll(result));
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final layouts = _GlowHitDesignerPageState._layoutTypes[item.type] ?? const <String>['Existing section'];
    return Theme(
      data: ThemeData(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light, surface: _designerSurface),
        scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
        cardTheme: const CardThemeData(color: _designerSurface, surfaceTintColor: Colors.transparent),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _designerField,
          labelStyle: const TextStyle(color: _designerMuted),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _designerBorder)),
        ),
      ),
      child: DefaultTabController(
        length: 7,
        child: Scaffold(
          backgroundColor: _designerBackground,
          appBar: AppBar(
            title: Text(item.type, maxLines: 1, overflow: TextOverflow.ellipsis),
            titleSpacing: 12,
            actions: [
              IconButton(
                tooltip: 'View live component JSON',
                icon: const Icon(Icons.data_object_rounded),
                onPressed: _showComponentJson,
              ),
              IconButton(
                tooltip: 'Delete component',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () async { await widget.onDelete(); if (context.mounted) Navigator.pop(context); },
              ),
              TextButton(
                onPressed: _savingNow ? null : () async {
                  final saved = await _saveOnce();
                  if (saved && context.mounted) Navigator.pop(context);
                },
                child: Text(_savingNow ? 'Saving…' : 'Done'),
              ),
            ],
          ),
          body: Column(children: [
            // Full-width editing canvas: render with the same viewport width as
            // Shopping Home. Avoid FittedBox(scaleDown), which shrank components
            // to their intrinsic width and left the preview surrounded by blank bars.
            Expanded(
              flex: 5,
              child: ColoredBox(
                color: _designerBackground,
                child: LayoutBuilder(
                  builder: (context, constraints) => SizedBox(
                    width: constraints.maxWidth,
                    child: ClipRect(child: widget.visualBuilder()),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: _designerPurple,
              unselectedLabelColor: _designerMuted,
              indicatorColor: _designerPurple,
              tabs: [
                Tab(text: 'Color'),
                Tab(text: 'Title'),
                Tab(text: 'Padding'),
                Tab(text: 'Margin'),
                Tab(text: 'Dimension'),
                Tab(text: 'Settings'),
                Tab(text: 'Style'),
              ],
            ),
            Expanded(
              flex: 6,
              child: TabBarView(children: [
                _openColorPanel(),
                _titlePanel(),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Padding', [
                    _slider('Top', 'padding_top'), _slider('Bottom', 'padding_bottom'),
                    _slider('Right', 'padding_right'), _slider('Left', 'padding_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Margin', [
                    _slider('Top', 'margin_top'), _slider('Bottom', 'margin_bottom'),
                    _slider('Right', 'margin_right'), _slider('Left', 'margin_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Dimension', [
                    _slider('Height', 'height', min: 40, max: 500),
                    _slider('Width', 'width', min: .05, max: 1),
                    if (item.properties['designer_component_type'] == 'ads_slider') ...[
                      const Divider(),
                      const Text('Ads Card Dimensions', style: TextStyle(fontWeight: FontWeight.w800)),
                      _slider('Horizontal card width (px)', 'promo_card_width', min: 260, max: 1200),
                      _slider('Horizontal card height (px)', 'promo_card_height', min: 112, max: 240),
                      _slider('Product image width (px)', 'promo_image_size', min: 72, max: 220),
                      _slider('Card inner horizontal padding', 'card_padding_horizontal', min: 0, max: 40),
                      _slider('Card inner vertical padding', 'card_padding_vertical', min: 0, max: 40),
                      _slider('Campaign card gap', 'cross_axis_spacing', min: 0, max: 32),
                    ],
                    _slider('Max Cross Axis Extent', 'max_cross_axis_extent', min: 80, max: 600),
                    _slider('Main Axis Spacing', 'main_axis_spacing', max: 60),
                    _slider('Cross Axis Spacing', 'cross_axis_spacing', max: 60),
                    _slider('Horizontal Side Gap', 'horizontal_spacing', max: 48),
                    _slider('Border Radius', 'border_radius', max: 60),
                    _switch('Horizontal', 'horizontal'),
                    _slider('Cross Axis Count', 'cross_axis_count', min: 1, max: 6),
                    _slider('Cross Aspect Ratio', 'cross_aspect_ratio', min: .4, max: 2.5),
                    _slider('Elevation', 'elevation', max: 20),
                    _slider('Fixed Grid View Count', 'fixed_grid_view_count', min: 1, max: 40),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: const ['stretch', 'left', 'center', 'right'].contains((item.properties['alignment'] ?? 'center').toString())
                          ? (item.properties['alignment'] ?? 'center').toString()
                          : 'center',
                      decoration: const InputDecoration(labelText: 'Section Alignment'),
                      items: const [
                        DropdownMenuItem(value: 'stretch', child: Text('Full Width / Stretch')),
                        DropdownMenuItem(value: 'left', child: Text('Left')),
                        DropdownMenuItem(value: 'center', child: Text('Center')),
                        DropdownMenuItem(value: 'right', child: Text('Right')),
                      ],
                      onChanged: (value) { if (value != null) _change('alignment', value); },
                    ),
                  ]),
                ]),
                _settingsPanel(layouts),
                _stylePanel(),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _editChild(int index) async {
    final rows = item.properties['children'] is List ? List<dynamic>.from(item.properties['children'] as List) : <dynamic>[];
    if (index < 0 || index >= rows.length || rows[index] is! Map) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerChildEditPage(
        child: Map<String, dynamic>.from(rows[index] as Map),
        onChooseMedia: widget.onChooseMedia,
        pageConfig: Map<String, dynamic>.from(widget.pageConfig),
      )),
    );
    if (result == null) return;
    if (result['_delete'] == true) {
      rows.removeAt(index);
    } else {
      rows[index] = result;
    }
    _change('children', rows);
  }

  Future<void> _pickCustomColor(String key) async {
    final current = (item.properties[key] ?? '#FFFFFF').toString();
    final controller = TextEditingController(text: current);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Custom color'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'HEX color',
                hintText: '#RRGGBB or #AARRGGBB',
                prefixIcon: Icon(Icons.color_lens_outlined),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Enter any HEX color, including transparency with 8 digits.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Apply')),
        ],
      ),
    );
    controller.dispose();
    if (selected == null || !mounted) return;
    final normalized = selected.toUpperCase();
    if (!RegExp(r'^#(?:[0-9A-F]{6}|[0-9A-F]{8})
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectImage() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      setState(() {
        child['type'] = 'image';
        child['attachment_id'] = media['id'];
        child['image_url'] = url;
        child['video_url'] = '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? 'image/jpeg';
        child['alt_text'] = media['alt_text'] ?? '';
        // Media Library titles are metadata only. The user may enter a title
        // manually, but selecting/replacing an image always clears it.
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = (child['image_url'] ?? child['source_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: imageUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : Image.network(imageUrl, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerField,
                              child: Center(child: Icon(Icons.broken_image_outlined, size: 42)))),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectImage,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
).hasMatch(normalized)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use HEX format #RRGGBB or #AARRGGBB.')),
      );
      return;
    }
    _change(key, normalized);
  }

  Widget _colorChoice(String title, String key, List<String> choices) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: choices.map((hex) => InkWell(
        onTap: () => _change(key, hex),
        child: Container(width: 32, height: 32, decoration: BoxDecoration(
          color: Color(int.parse(hex.substring(1), radix: 16) | (hex.length == 9 ? 0 : 0xFF000000)),
          shape: BoxShape.circle,
          border: Border.all(color: item.properties[key] == hex ? _designerPurple : Colors.grey.shade400, width: item.properties[key] == hex ? 3 : 1),
        )),
      )).toList()),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _pickCustomColor(key),
          icon: const Icon(Icons.colorize_rounded, size: 18),
          label: const Text('Choose custom color'),
        ),
      ),
    ]),
  );
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectImage() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      setState(() {
        child['type'] = 'image';
        child['attachment_id'] = media['id'];
        child['image_url'] = url;
        child['video_url'] = '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? 'image/jpeg';
        child['alt_text'] = media['alt_text'] ?? '';
        // Media Library titles are metadata only. The user may enter a title
        // manually, but selecting/replacing an image always clears it.
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = (child['image_url'] ?? child['source_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: imageUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : Image.network(imageUrl, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerField,
                              child: Center(child: Icon(Icons.broken_image_outlined, size: 42)))),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectImage,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
, caseSensitive: false).hasMatch(url);
      normalized['media_type'] = isVideo ? 'video' : 'image';
      normalized['media_url'] = url;
      return normalized;
    }).toList();
    final fallbackImage = (properties['image_url'] ?? properties['background_image_url'] ?? '').toString();
    if (imageChildren.isEmpty && fallbackImage.isNotEmpty) {
      imageChildren.add({'image_url': fallbackImage, 'title': component.title, 'active': true});
    }
    final layoutSpec = DesignerLayoutSpec.fromMap(
      properties,
      defaultMaxCrossAxisExtent: component.type == 'Category'
          ? 180
          : component.type == 'Product'
              ? 174
              : null,
    );
    final height = layoutSpec.height;
    final columns = layoutSpec.crossAxisCount;
    final gap = layoutSpec.crossAxisSpacing;
    final mainGap = layoutSpec.mainAxisSpacing;
    final radius = layoutSpec.borderRadius;
    final childElevation = layoutSpec.elevation;
    final maxChildWidth = layoutSpec.maxCrossAxisExtent ?? (component.type == 'Category' ? 180 : component.type == 'Product' ? 174 : double.infinity);
    final margin = mediaOnly ? EdgeInsets.zero : layoutSpec.margin;
    final padding = mediaOnly ? EdgeInsets.zero : layoutSpec.padding;
    final isBanner = component.type == 'Banner';
    final isAdsSlider = component.type == 'More' && properties['designer_component_type'] == 'ads_slider';
    final isProduct = component.type == 'Product';
    final isCategory = component.type == 'Category';
    final layout = component.layout.toLowerCase();
    final productPreviewLayout = resolveNativeProductPreviewLayout(properties, layout);
    final isSlider = layout.contains('slider');
    final isScroll = layout.contains('scroll') || isSlider;
    final isList = layout.contains('list');
    final previewLimit = layoutSpec.fixedGridViewCount;
    final productSource = (properties['source'] ?? 'latest').toString();
    final sourceId = ((properties['source_id'] ?? properties['category_id'] ?? properties['tag_id']) as num?)?.toInt() ?? 0;
    final productItems = previewProducts.where((product) {
      if (productSource == 'featured') return product['is_featured'] == true;
      if (productSource == 'on_sale' || productSource == 'sale') return product['on_sale'] == true;
      if (productSource == 'category' && sourceId > 0) {
        final ids = product['categories'] is List
            ? (product['categories'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'tag' && sourceId > 0) {
        final ids = product['tags'] is List
            ? (product['tags'] as List).whereType<Map>().map((entry) => (entry['id'] as num?)?.toInt()).toList()
            : <int?>[];
        return ids.contains(sourceId);
      }
      if (productSource == 'wishlist') return false;
      return true;
    }).toList();
    // Never substitute all products when a selected source/filter has no
    // matches; the Designer preview must show the same selection as Home.
    final visibleProductItems = productItems.take(previewLimit).toList();
    final parentCategoryId = ((properties['parent_category_id'] ?? properties['category_id']) as num?)?.toInt() ?? 0;
    final categoryPreviewLimit = properties['show_all_categories'] == true ? 100 : previewLimit;
    final categoryItems = previewCategories.where((category) {
      if (properties['show_all_categories'] == true || parentCategoryId <= 0) return true;
      return (category['parent'] as num?)?.toInt() == parentCategoryId;
    }).take(categoryPreviewLimit).toList();

    // Media-only property preview: show actual Banner, Product and
    // Category images without decorative card shells, labels, prices or actions.
    Widget imageTile(
      Map<String, dynamic> child, {
      double? tileWidth,
      String fit = 'contain',
    }) {
      final url = <dynamic>[
        child['media_url'], child['video_url'], child['image_url'],
        child['source_url'], child['url'], child['src'],
      ].map((value) => (value ?? '').toString().trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => '');
      final rawKind = (child['type'] ?? child['media_type'] ?? child['mime_type'] ?? '').toString().toLowerCase();
      final isVideo = rawKind == 'video' || rawKind.startsWith('video/') ||
          RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?$', caseSensitive: false).hasMatch(url);
      return SizedBox(
        width: tileWidth,
        height: height.clamp(40, 500).toDouble(),
        child: DesignerBannerMedia(
          url: url,
          mediaType: isVideo ? 'video' : 'image',
          fit: fit,
          autoplay: child['autoplay'] == true || properties['autoplay_video'] == true,
          loop: child['loop'] != false,
        ),
      );
    }

        Widget productTile(Map<String, dynamic> product, {double? tileWidth}) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final first = images.isNotEmpty && images.first is Map
          ? Map<String, dynamic>.from(images.first as Map)
          : <String, dynamic>{};
      final imageUrl = (first['thumbnail'] ?? first['src'] ?? '').toString();
      final imageHeight = ((properties['product_image_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
      final prices = product['prices'] is Map ? product['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final currency = (prices['currency_symbol'] ?? '₹').toString();
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final priceText = prices.isEmpty
          ? (product['price_html'] ?? product['price'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '$currency${(rawPrice / divisor).toStringAsFixed(minor)}';
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final discount = regularRaw > saleRaw && regularRaw > 0 ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final showImage = properties['show_product_image'] != false;
      final showTitle = properties['show_product_title'] != false;
      final showPrice = properties['show_product_price'] != false;
      final showDiscount = properties['show_product_discount'] != false;
      final showWishlist = properties['show_wishlist'] != false;
      final showShare = properties['show_share'] != false;
      final showAddToCart = properties['show_add_to_cart'] != false;
      if (mediaOnly) {
        return SizedBox(
          width: tileWidth,
          height: imageHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty
                ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(
                    imageUrl,
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    cacheWidth: imageCacheWidth,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                  ),
          ),
        );
      }
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (showImage) SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 32).toDouble()),
            child: imageUrl.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 34))
                : Image.network(imageUrl, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
          )),
          if (showTitle) Padding(padding: const EdgeInsets.fromLTRB(8, 7, 8, 2), child: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
          if (showPrice) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text(priceText, style: const TextStyle(fontWeight: FontWeight.w800, color: _designerPurple))),
          if (showDiscount && discount > 0) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), child: Text('$discount% OFF', style: const TextStyle(color: Color(0xFF16734A), fontSize: 11, fontWeight: FontWeight.w700))),
          if (showWishlist || showShare || showAddToCart) Padding(padding: const EdgeInsets.fromLTRB(6, 2, 6, 7), child: Wrap(spacing: 4, runSpacing: 2, children: [
            if (showWishlist) IconButton(tooltip: 'Wishlist preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 18)),
            if (showShare) IconButton(tooltip: 'Share preview', visualDensity: VisualDensity.compact, onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 18)),
            if (showAddToCart) OutlinedButton(onPressed: onEdit, style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact), child: const Text('ADD TO CART', style: TextStyle(fontSize: 10))),
          ])),
        ]),
      );
    }

    Widget categoryTile(Map<String, dynamic> category, {double? tileWidth}) {
      final image = category['image'] is Map ? Map<String, dynamic>.from(category['image'] as Map) : <String, dynamic>{};
      final url = (image['src'] ?? category['image_url'] ?? category['thumbnail'] ?? '').toString();
      final imageHeight = height.clamp(40, 500).toDouble();
      final showTitle = properties['show_category_title'] != false && properties['show_title'] != false;
      final showCount = properties['show_category_count'] == true;
      final name = (category['name'] ?? 'Category').toString();
      final count = (category['count'] as num?)?.toInt();
      return SizedBox(
        width: tileWidth,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: imageHeight, child: ClipRRect(
            borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
            child: url.isEmpty ? const Center(child: Icon(Icons.category_outlined, size: 32))
                : Image.network(url, width: double.infinity, height: double.infinity, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined))),
          )),
          if (!mediaOnly && showTitle) Padding(padding: const EdgeInsets.only(top: 6, left: 6, right: 6), child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(color: titleColor, fontSize: (properties['category_title_font_size'] as num?)?.toDouble() ?? 12, fontWeight: FontWeight.w600))),
          if (!mediaOnly && showCount && count != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('$count items', textAlign: TextAlign.center, style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 10))),
        ]),
      );
    }

    Widget productRolePreview() {
      if (previewProducts.isEmpty) {
        return SizedBox(
          height: height.clamp(120, 500).toDouble(),
          child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              previewCatalogLoading ? 'Loading live product preview…' :
                  (previewCatalogError ?? 'No WooCommerce product is available for preview.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12),
            ),
            if (!previewCatalogLoading)
              TextButton.icon(
                onPressed: _loadPreviewCatalog,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry preview data'),
              ),
          ])),
        );
      }
      if (productPreviewLayout.contains('gallery') && properties['show_gallery'] == false) {
        return const SizedBox.shrink();
      }
      final sample = <String, dynamic>{...previewProducts.first, ...previewProductMetadata};
      final sampleImages = sample['images'] is List ? sample['images'] as List : const [];
      final imageUrls = sampleImages.whereType<Map>()
          .map((image) => (image['thumbnail'] ?? image['src'] ?? '').toString())
          .where((url) => url.isNotEmpty).toList();
      if (mediaOnly) {
        final previewHeight = ((properties['gallery_height'] as num?)?.toDouble() ?? height).clamp(72, 500).toDouble();
        if (imageUrls.length > 1) {
          return _DesignerGalleryMediaPreview(
            key: ValueKey('designer-gallery-media-' + component.id),
            imageUrls: imageUrls,
            height: previewHeight,
            radius: radius,
            autoplay: (properties['auto_slide'] ?? properties['gallery_autoplay']) == true,
            interval: Duration(milliseconds: ((properties['auto_slide_interval_ms'] as num?)?.toInt() ?? ((((properties['gallery_interval_seconds'] as num?)?.toDouble() ?? 3) * 1000).round())).clamp(1000, 15000)),
            fit: (properties['gallery_fit'] ?? 'contain').toString(),
          );
        }
        return SizedBox(
          width: double.infinity,
          height: previewHeight,
          child: imageUrls.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 42))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
                  child: Image.network(imageUrls.first, width: double.infinity, height: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
                ),
        );
      }
      final prices = sample['prices'] is Map ? sample['prices'] as Map : const {};
      final minor = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      final divisor = minor == 0 ? 1 : (minor == 1 ? 10 : 100);
      final rawPrice = double.tryParse((prices['price'] ?? '').toString()) ?? 0;
      final amount = prices.isEmpty
          ? (sample['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '')
          : '${prices['currency_symbol'] ?? '₹'}${(rawPrice / divisor).toStringAsFixed(minor)}';
      final sampleName = (sample['name'] ?? 'Product title').toString();
      final regularRaw = double.tryParse((prices['regular_price'] ?? '').toString()) ?? 0;
      final saleRaw = double.tryParse((prices['sale_price'] ?? '').toString()) ?? rawPrice;
      final regularAmount = regularRaw > 0
          ? '${prices['currency_symbol'] ?? '₹'}${(regularRaw / divisor).toStringAsFixed(minor)}'
          : '';
      final discountPercent = regularRaw > saleRaw && regularRaw > 0
          ? (((regularRaw - saleRaw) * 100) / regularRaw).round() : 0;
      final description = decodeDesignerHtmlEntities(
        (sample['description'] ?? sample['short_description'] ?? '')
            .toString().replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ').trim(),
      );
      final descriptionLimit = ((properties['description_max_chars'] as num?)?.toInt() ?? 100).clamp(20, 2000).toInt();
      final galleryFit = (properties['gallery_fit'] ?? 'contain').toString() == 'cover'
          ? BoxFit.cover : BoxFit.contain;
      // Product-page roles are independent sections. Do not wrap Gallery,
      // Description, Attributes and other roles in one shared card surface.
      final previewCard = Container(
        key: ValueKey('designer-native-product-role-preview-$productPreviewLayout'),
        width: double.infinity,
        padding: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: bg == Colors.white ? Colors.transparent : bg,
          borderRadius: BorderRadius.circular(radius.clamp(0, 28).toDouble()),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (productPreviewLayout.contains('gallery')) ...[
            SizedBox(
              height: (properties['gallery_height'] as num?)?.toDouble() ?? height.clamp(140, 360).toDouble(),
              width: double.infinity,
              child: imageUrls.isEmpty
                  ? const Icon(Icons.image_outlined, size: 48)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(radius.clamp(0, 24).toDouble()),
                      child: Image.network(imageUrls.first, fit: galleryFit,
                        cacheWidth: imageCacheWidth, gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        loadingBuilder: (context, child, progress) => progress == null ? child : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 48)),
                    ),
            ),
            if (properties['show_dots'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 8), child: Center(
                child: Text(List.generate(imageUrls.length, (index) => index == 0 ? '●' : '○').join('  '),
                  style: TextStyle(color: _designerPurple.withValues(alpha: .8))),
              )),
            if (properties['show_image_count'] != false && imageUrls.length > 1)
              Padding(padding: const EdgeInsets.only(top: 4), child: Center(child: Text('1 / ${imageUrls.length}', style: const TextStyle(color: _designerMuted, fontSize: 11)))),
          ] else if (productPreviewLayout.contains('description')) ...[
            if (properties['show_description'] != false) ...[
              Text((properties['section_title'] ?? 'Product description').toString(),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
              const SizedBox(height: 7),
              Text(description.isEmpty ? 'Product description from WooCommerce' :
                  (description.length > descriptionLimit
                      ? '${description.substring(0, descriptionLimit)}…'
                      : description),
                style: TextStyle(fontSize: (properties['description_font_size'] as num?)?.toDouble() ?? 14, height: 1.45, color: titleColor)),
              if (description.length > ((properties['description_max_chars'] as num?)?.toInt() ?? 100))
                Text((properties['read_more_label'] ?? 'Read more').toString(),
                  style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
            ],
            if (properties['show_description_images'] != false)
              for (final match in RegExp(r'''<img[^>]+src=["']([^"']+)["']''', caseSensitive: false).allMatches((sample['description'] ?? '').toString()))
                if ((match.group(1) ?? '').startsWith('http'))
                  Padding(padding: const EdgeInsets.only(top: 8), child: Image.network(match.group(1)!,
                    height: 100, width: double.infinity, fit: BoxFit.contain, cacheWidth: imageCacheWidth,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink())),
          ] else if (productPreviewLayout.contains('attributes')) ...[
            Text((properties['section_title'] ?? 'Product information').toString(), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            for (final entry in <MapEntry<String, String>>[
              if (properties['show_sku'] != false && (sample['sku'] ?? '').toString().trim().isNotEmpty)
                MapEntry('SKU', sample['sku'].toString()),
              if (properties['show_vendor'] != false)
                MapEntry(
                  'Vendor',
                  <dynamic>[
                    sample['vendor'], sample['vendor_name'], sample['store_name'],
                    if (sample['store'] is Map) (sample['store'] as Map)['name'],
                  ].map((value) => (value ?? '').toString().trim())
                      .firstWhere((value) => value.isNotEmpty, orElse: () => ''),
                ),
              if (properties['show_category'] != false)
                MapEntry(
                  'Category',
                  (sample['categories'] as List? ?? const [])
                      .whereType<Map>().map((e) => (e['name'] ?? '').toString())
                      .where((value) => value.isNotEmpty).join(', '),
                ),
              if (properties['show_gst'] != false)
                MapEntry(
                  'GST',
                  sample['gst_rate'] != null
                      ? '${sample['gst_rate']}%'
                      : ((sample['tax_rates'] as List? ?? const []).isNotEmpty
                          ? (sample['tax_rates'] as List).whereType<Map>()
                              .map((tax) => '${tax['label'] ?? 'Tax'} ${tax['rate'] ?? 0}%').join(' + ')
                          : 'Not configured'),
                ),
              if (properties['show_weight'] != false &&
                  (sample['weight'] ?? '').toString().trim().isNotEmpty)
                MapEntry('Weight', '${sample['weight']} ${sample['weight_unit'] ?? ''}'.trim()),
              if (properties['show_stock'] != false)
                MapEntry('Stock', (sample['stock_label'] ?? sample['stock_status'] ?? '').toString()),
              if (properties['show_attributes'] != false)
                for (final attribute in (sample['attributes'] as List? ?? const []).whereType<Map>())
                  if ((attribute['name'] ?? '').toString().trim().isNotEmpty)
                    MapEntry(
                      attribute['name'].toString(),
                      ((attribute['options'] as List? ?? const [])
                          .map((value) => value is Map
                              ? (value['name'] ?? value['value'] ?? '').toString()
                              : value.toString())
                          .where((value) => value.trim().isNotEmpty).join(', ')),
                    ),
            ])
              if (entry.value.trim().isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 7), child: Row(children: [
                  SizedBox(width: 82, child: Text(entry.key, style: const TextStyle(color: _designerMuted))),
                  Expanded(child: Text(entry.value, style: TextStyle(fontWeight: FontWeight.w600, color: titleColor))),
                ])),
          ] else if (productPreviewLayout.contains('delivery')) ...[
            Text((properties['section_title'] ?? 'Delivery information').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text((properties['delivery_subtitle'] ?? 'Check delivery availability at your address.').toString(),
              style: TextStyle(color: titleColor, fontSize: 13)),
          ] else if (productPreviewLayout.contains('reviews')) ...[
            Text((properties['section_title'] ?? 'Ratings and reviews').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text('★ ${sample['average_rating'] ?? '—'}  ·  ${sample['review_count'] ?? 0} reviews',
              style: TextStyle(color: titleColor, fontSize: 14)),
          ] else if (productPreviewLayout.contains('offers')) ...[
            Text((properties['section_title'] ?? 'Offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(discountPercent > 0 ? '$discountPercent% OFF · $amount' : 'Offers from the store',
              style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
          ] else if (productPreviewLayout.contains('recommended')) ...[
            Text((properties['section_title'] ?? 'Recommended offers').toString(),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: titleColor)),
            const SizedBox(height: 6),
            Text(sampleName, style: TextStyle(color: titleColor, fontWeight: FontWeight.w700)),
            Text(amount, style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
          ] else if (productPreviewLayout == 'title') ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
          ] else if (productPreviewLayout == 'price') ...[
            if (properties['show_price'] != false)
              Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
          ] else ...[
            if (properties['show_title'] != false)
              Text(sampleName, style: TextStyle(fontSize: (properties['title_font_size'] as num?)?.toDouble() ?? 22, fontWeight: FontWeight.w800, color: titleColor)),
            const SizedBox(height: 8),
            if (properties['show_price'] != false)
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                if (properties['show_sale_price'] != false ||
                    regularAmount.isEmpty || regularAmount == amount)
                  Text(amount, style: TextStyle(color: _designerPurple, fontSize: (properties['price_font_size'] as num?)?.toDouble() ?? 24, fontWeight: FontWeight.w800)),
                if (properties['show_regular_price'] != false && regularAmount.isNotEmpty && regularAmount != amount)
                  Text(regularAmount, style: TextStyle(
                    color: _designerMuted,
                    decoration: properties['show_sale_price'] != false
                        ? TextDecoration.lineThrough : TextDecoration.none,
                  )),
                if (properties['show_discount'] != false && discountPercent > 0)
                  Text('$discountPercent% OFF', style: const TextStyle(color: Color(0xFF16734A), fontWeight: FontWeight.w800)),
              ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (properties['show_wishlist'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.favorite_border, size: 16), label: const Text('Wishlist')),
              if (properties['show_share'] != false)
                OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.share_outlined, size: 16), label: const Text('Share')),
              if (properties['show_add_to_cart'] != false)
                FilledButton.tonal(onPressed: onEdit, child: const Text('ADD TO CART')),
              if (properties['show_buy_now'] != false)
                FilledButton(onPressed: onEdit, child: const Text('BUY NOW')),
            ]),
          ],
        ]),
      );
      return InkWell(onTap: onEdit, child: previewCard);
    }

    Widget content;
    if (isAdsSlider) {
      Map<String, dynamic> toPreviewAdProduct(Map<String, dynamic> product) {
        final priceData = product['prices'] is Map ? Map<String, dynamic>.from(product['prices'] as Map) : <String,dynamic>{};
        final minor = (priceData['currency_minor_unit'] as num?)?.toInt() ?? 2;
        final divisor = minor == 0 ? 1.0 : minor == 1 ? 10.0 : minor == 2 ? 100.0 : 1000.0;
        String amount(String key) {
          final raw = priceData[key] ?? product[key];
          final parsed = double.tryParse((raw ?? '').toString().replaceAll(',', ''));
          if (parsed != null) return (parsed / divisor).toStringAsFixed(minor.clamp(0, 3));
          return '';
        }
        final images = product['images'] is List ? product['images'] as List : const [];
        final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
        final regular = amount('regular_price');
        final sale = amount('sale_price');
        final current = amount('price');
        final discount = double.tryParse(regular) != null && double.tryParse(sale) != null &&
            double.parse(regular) > double.parse(sale)
            ? (((double.parse(regular) - double.parse(sale)) / double.parse(regular)) * 100).round()
            : 0;
        final htmlPrice = decodeDesignerHtmlEntities(
          (product['price_html'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\\s+'), ' ').trim(),
        );
        return <String,dynamic>{
          'id': product['id'], 'name': product['name'],
          'image': firstImage['thumbnail'] ?? firstImage['src'] ?? product['image'] ?? '',
          'price': current.isNotEmpty ? current : htmlPrice,
          'regular_price': regular, 'sale_price': sale,
          'currency_symbol': priceData['currency_symbol'] ?? product['currency_symbol'] ?? '₹',
          'price_html': htmlPrice,
          'discount_percent': discount,
          'permalink': product['permalink'] ?? '',
        };
      }
      final productSamples = selectedPage == 'Product'
          ? pages[selectedPage]!.where((entry) => entry.type == 'Product')
              .expand((entry) => (entry.properties['sample_products'] is List
                  ? entry.properties['sample_products'] as List
                  : <dynamic>[]))
              .whereType<Map>()
              .map((entry) => Map<String,dynamic>.from(entry))
              .toList()
          : <Map<String,dynamic>>[];
      final currentProductSample = productSamples.isEmpty ? null : productSamples.first;
      final previewSource = previewProducts.isNotEmpty
          ? previewProducts
          : (currentProductSample == null ? <Map<String,dynamic>>[] : <Map<String,dynamic>>[currentProductSample]);
      final previewItems = previewSource.map((product) => toPreviewAdProduct(Map<String,dynamic>.from(product))).toList();
      final previewCampaigns = <Map<String,dynamic>>[{
        'campaign_id': 0,
        'id': 0,
        'heading': (properties['title'] ?? component.title).toString(),
        'products': previewItems.take(4).toList(),
      }];
      content = AdsSliderComponent(
        key: ValueKey('designer-ads-preview-${component.id}'),
        config: <String,dynamic>{...properties, 'title': component.title, 'ads_enabled': true},
        campaigns: previewItems.isEmpty ? const <Map<String,dynamic>>[] : previewCampaigns,
        trendingProducts: properties['show_trending_items'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        customProducts: properties['show_custom_products'] == true ? previewItems.take(4).toList() : const <Map<String,dynamic>>[],
        randomProducts: properties['include_random_products'] == true ? previewItems.reversed.take(4).toList() : const <Map<String,dynamic>>[],
        preview: true,
        applySectionLayout: false,
      );
    } else if (mediaOnly) {
      // The Properties live preview is intentionally media-only: no title,
      // product-card surface, category label, elevation or decorative shell.
      if (isBanner) {
        final mediaSlides = (imageChildren.isNotEmpty
            ? imageChildren
            : <Map<String, dynamic>>[if (fallbackImage.isNotEmpty) <String, dynamic>{'image_url': fallbackImage}])
            .map((slide) => <String, dynamic>{...slide, 'title': '', 'subtitle': '', 'button_label': ''})
            .toList();
        if (isSlider && mediaSlides.length > 1) {
          content = ArkDesignerBannerCarousel(
            key: ValueKey('designer-media-banner-${component.id}'),
            slides: mediaSlides,
            height: height.clamp(40, 500).toDouble(),
            radius: radius,
            autoplay: properties['autoplay'] != false,
            interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
            pauseOnInteraction: properties['pause'] != false,
            showDots: properties['control'] != false && properties['dots'] != false,
            showArrows: properties['control'] != false && properties['arrows'] == true,
            fade: properties['fade'] == true,
            viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
            elevation: 0,
            onTap: null,
          );
        } else {
          content = mediaSlides.isEmpty
              ? SizedBox(height: height, child: const Center(child: Icon(Icons.image_outlined)))
              : imageTile(mediaSlides.first, tileWidth: double.infinity);
        }
      } else if (isProduct && selectedPage == 'Product') {
        content = productRolePreview();
      } else if (isProduct && visibleProductItems.isNotEmpty) {
        content = productTile(visibleProductItems.first, tileWidth: double.infinity);
      } else if (isCategory && categoryItems.isNotEmpty) {
        content = categoryTile(categoryItems.first, tileWidth: double.infinity);
      } else if (imageChildren.isNotEmpty) {
        content = imageTile(imageChildren.first, tileWidth: double.infinity);
      } else {
        content = SizedBox(height: height.clamp(72, 500).toDouble(), child: const Center(child: Icon(Icons.image_outlined, size: 42)));
      }
    } else if (isBanner) {
      final slides = imageChildren.isEmpty ? <Map<String, dynamic>>[{'image_url': '', 'title': ''}] : imageChildren;
      if (isSlider) {
        content = LayoutBuilder(builder: (context, constraints) {
          final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
          return Align(alignment: Alignment.centerLeft, child: SizedBox(
            width: childWidth,
            height: height.clamp(40, 500).toDouble(),
            child: ArkDesignerBannerCarousel(
          slides: slides,
          height: height.clamp(40, 500).toDouble(),
          radius: radius,
          autoplay: properties['autoplay'] != false,
          interval: Duration(milliseconds: (((properties['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000).round().clamp(1000, 30000).toInt()),
          pauseOnInteraction: properties['pause'] != false,
          showDots: properties['dots'] != false && properties['control'] != false,
          showArrows: properties['arrows'] == true && properties['control'] != false,
          fade: properties['fade'] == true,
          viewFraction: ((properties['view_fraction'] as num?)?.toDouble() ?? .9).clamp(.4, 1).toDouble(),
          elevation: childElevation.clamp(0, 20).toDouble(),
          onTap: onEdit,
        )));
        });
      } else if (isScroll) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: height.clamp(40, 500).toDouble(),
          child: ListView.separated(
            scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
            itemCount: slides.length,
            separatorBuilder: (_, __) => layoutSpec.horizontal
                ? SizedBox(width: gap)
                : SizedBox(height: mainGap),
            itemBuilder: (_, index) => imageTile(
              slides[index],
              tileWidth: layoutSpec.childTileWidthFor(
                constraints.maxWidth,
                fallbackMaxCrossAxisExtent: maxChildWidth,
              ),
            ),
          ),
        ));
      } else if (isList) {
        content = LayoutBuilder(builder: (context, constraints) => SizedBox(
          height: (height.clamp(40, 500) * slides.length +
              mainGap * (slides.length > 0 ? slides.length - 1 : 0)).clamp(40, 7200).toDouble(),
          child: ListView.separated(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: slides.length,
            separatorBuilder: (_, __) => SizedBox(height: mainGap),
            itemBuilder: (_, index) => Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
                height: height.clamp(40, 500).toDouble(),
                child: imageTile(slides[index]),
              ),
            ),
          ),
        ));
      } else {
        final shown = slides.take(previewLimit).toList();
        final bannerAspect = layoutSpec.crossAspectRatio.clamp(.4, 3).toDouble();
        // Keep the Designer banner tile extent consistent with the live Home
        // renderer; the old 1.2 multiplier made the preview too tall.
        final bannerChildHeight = designerBannerGridChildExtent(height, bannerAspect);
        content = GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: shown.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns.clamp(1, 6).toInt(),
            crossAxisSpacing: gap.toDouble(),
            mainAxisSpacing: mainGap.toDouble(),
            mainAxisExtent: bannerChildHeight,
          ),
          itemBuilder: (_, index) => LayoutBuilder(
            builder: (context, constraints) {
              final mediaWidth = designerBannerGridChildWidth(
                availableWidth: constraints.maxWidth,
                mediaHeight: bannerChildHeight,
                aspectRatio: bannerAspect,
                widthFactor: layoutSpec.widthFactor,
                maxCrossAxisExtent: maxChildWidth,
              );
              final radius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
              return Material(
                color: _color((properties['card_background'] ?? properties['tile_background'] ?? '#FFFFFF').toString()),
                elevation: childElevation.clamp(0, 24).toDouble(),
                shadowColor: Colors.black.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onEdit,
                  child: Center(
                    child: SizedBox(
                      width: mediaWidth,
                      height: bannerChildHeight,
                      child: imageTile(
                        shown[index],
                        tileWidth: mediaWidth,
                        fit: (properties['image_fit'] ?? 'contain').toString(),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
    } else if (isProduct && selectedPage == 'Product') {
      // Product-page grid/list/slider entries use the current product context,
      // matching the single-product data model of ProductDetailsPage.
      content = productRolePreview();
    } else if (isProduct || isCategory) {
      final count = isProduct ? visibleProductItems.length : categoryItems.length;
      final cardHeight = isProduct ? productCardPreviewHeight(properties, height) : height.clamp(40, 500).toDouble();
      final gridAspect = layoutSpec.crossAspectRatio;
      final gridChildHeight = isProduct ? cardHeight : (cardHeight * (.9 / gridAspect)).clamp(40, 700).toDouble();
      final cardWidth = layoutSpec.maxCrossAxisExtent ?? (isProduct ? 174 : 180);
      Widget tile(int index, {double? width}) => isProduct
          ? productTile(visibleProductItems[index], tileWidth: width)
          : categoryTile(categoryItems[index], tileWidth: width);
      Widget dimensionedGridChild(int index) => LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : cardWidth;
          final childWidth = layoutSpec.childTileWidthFor(cellWidth, fallbackMaxCrossAxisExtent: cardWidth);
          return Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: childWidth,
              height: gridChildHeight,
              child: tile(index, width: childWidth),
            ),
          );
        },
      );
      if (count == 0) {
        final emptyMessage = previewCatalogLoading
            ? (isProduct ? 'Loading live products…' : 'Loading live categories…')
            : previewCatalogError ??
                (isProduct ? 'No products match this component source.' : 'No categories match this component.');
        content = SizedBox(
          height: cardHeight,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(emptyMessage, textAlign: TextAlign.center,
                style: TextStyle(color: titleColor.withValues(alpha: .7), fontSize: 12)),
              if (!previewCatalogLoading)
                TextButton.icon(
                  onPressed: _loadPreviewCatalog,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry preview data'),
                ),
            ]),
          ),
        );
      } else if (isScroll) {
        content = SizedBox(height: cardHeight, child: ListView.separated(
          scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
          itemCount: count,
          separatorBuilder: (_, __) => layoutSpec.horizontal ? SizedBox(width: gap) : SizedBox(height: mainGap),
          itemBuilder: (_, index) => tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
        ));
      } else if (isCategory && layout.contains('list_tile')) {
        content = Column(
          children: categoryItems.map((category) {
            final image = category['image'] is Map
                ? Map<String, dynamic>.from(category['image'] as Map)
                : <String, dynamic>{};
            final url = (image['src'] ?? '').toString();
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: url.isNotEmpty
                  ? SizedBox(
                      width: 52,
                      height: 52,
                      child: Image.network(
                        url,
                        fit: BoxFit.cover,
                        cacheWidth: imageCacheWidth,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => const Icon(Icons.category_outlined),
                      ),
                    )
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            );
          }).toList(),
        );
      } else if (isList) {
        content = SizedBox(height: (cardHeight * count + mainGap * (count > 0 ? count - 1 : 0)).clamp(cardHeight, 900).toDouble(), child: ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: count,
          separatorBuilder: (_, __) => SizedBox(height: mainGap),
          itemBuilder: (_, index) => Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth),
              height: cardHeight,
              child: tile(index, width: layoutSpec.childTileWidthFor(cardWidth, fallbackMaxCrossAxisExtent: maxChildWidth)),
            ),
          ),
        ));
      } else {
        final visibleCount = count.clamp(1, 40).toInt();
        content = SizedBox(height: (gridChildHeight * ((visibleCount / columns.clamp(1, 6).toInt()).ceil()) + mainGap * 2).clamp(gridChildHeight, 4000).toDouble(), 
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visibleCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns.clamp(1, 6).toInt(),
              crossAxisSpacing: gap.toDouble(),
              mainAxisSpacing: mainGap.toDouble(),
              mainAxisExtent: gridChildHeight,
            ),
            itemBuilder: (_, index) => dimensionedGridChild(index),
          ));
      }
    } else {
      content = SizedBox(
        height: height.clamp(40, 500).toDouble(),
        child: imageChildren.isNotEmpty
            ? imageTile(imageChildren.first)
            : Center(child: _componentIcon(component.type, size: 34)),
      );
    }

    final title = mediaOnly || (properties['show_title'] == false) ? '' : component.title;
    final countdownEnabled = properties['countdown_enabled'] == true;
    final countdownExpiry = DateTime.tryParse((properties['countdown_time'] ?? '').toString());
    final titleFontSize = compact ? 12.0 : (properties['title_font_size'] as num?)?.toDouble() ?? 18.0;
    final titleAlignment = switch ((properties['title_text_align'] ?? properties['title_alignment'] ?? 'left').toString().toLowerCase()) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: onEdit == null || (isBanner && isSlider) ? null : (event) {
        _componentPointerDown[event.pointer] = event.position;
      },
      onPointerUp: onEdit == null || (isBanner && isSlider) ? null : (event) {
        final start = _componentPointerDown.remove(event.pointer);
        if (start != null && (event.position - start).distance < 12) {
          onEdit();
        }
      },
      onPointerCancel: (event) => _componentPointerDown.remove(event.pointer),
      child: Opacity(
        opacity: component.enabled ? 1 : .38,
        child: LayoutBuilder(builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width - 24;
        final sectionAvailableWidth = (availableWidth - margin.horizontal).clamp(0, availableWidth).toDouble();
        // Width controls the complete component shell on every page. Child
        // Max Cross Axis Extent remains an independent per-item constraint.
        // Banner Grid Width belongs to the child media viewport; keep the
        // outer section/card grid full-width and stable like the storefront.
        final sectionWidthFactor = isBanner && layout.contains('grid')
            ? 1.0
            : layoutSpec.widthFactor;
        final sectionWidth = (sectionAvailableWidth * sectionWidthFactor)
            .clamp(0, sectionAvailableWidth).toDouble();
        final sectionAlignment = designerSectionAlignment(properties['alignment']);
        return Align(
          alignment: sectionAlignment,
          child: Container(
            width: sectionWidth,
            constraints: (isBanner && layout.contains('grid'))
                ? null
                : ((properties.containsKey('height') || properties.containsKey('height_px'))
                    ? BoxConstraints(minHeight: layoutSpec.height)
                    : null),
            margin: margin,
            padding: padding,
            decoration: BoxDecoration(
              color: mediaOnly || (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? Colors.transparent
                  : bg,
              image: (properties['background_image_url'] ?? '').toString().isNotEmpty
                  ? DecorationImage(
                      image: NetworkImage(properties['background_image_url'].toString()),
                      fit: _designerBackgroundFit(properties['background_image_fit']),
                      alignment: _designerBackgroundAlignment(properties['background_image_alignment']),
                    )
                  : null,
              // Section shell remains neutral; radius and elevation belong to child cards.
              borderRadius: BorderRadius.zero,
              boxShadow: const [],
            ),
            // Keep the component at its authored dimensions. When the editor's
            // available viewport is shorter than the component, scroll the preview
            // instead of shrinking it or overflowing the RenderFlex.
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!mediaOnly && (title.isNotEmpty || (countdownEnabled && countdownExpiry != null)))
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: ((properties['title_bottom_spacing'] as num?)?.toDouble() ?? 4).clamp(0, 60).toDouble(),
                      ),
                      child: (properties['title_countdown_layout'] ?? 'left').toString() == 'stack'
                          ? Column(
                              crossAxisAlignment: titleAlignment == TextAlign.center
                                  ? CrossAxisAlignment.center
                                  : titleAlignment == TextAlign.right
                                      ? CrossAxisAlignment.end
                                      : CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (title.isNotEmpty)
                                  GestureDetector(
                                    onTap: isBanner && isSlider ? onEdit : null,
                                    child: Align(
                                      alignment: titleAlignment == TextAlign.center
                                          ? Alignment.center
                                          : titleAlignment == TextAlign.right
                                              ? Alignment.centerRight
                                              : Alignment.centerLeft,
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: Text(
                                          title,
                                        maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (countdownEnabled && countdownExpiry != null) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: switch ((properties['countdown_alignment'] ?? 'left').toString()) {
                                      'center' => Alignment.center,
                                      'right' => Alignment.centerRight,
                                      _ => Alignment.centerLeft,
                                    },
                                    child: DesignerCountdownCard(
                                      target: countdownExpiry,
                                      size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                      backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                      textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                      labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                    ),
                                  ),
                                ],
                              ],
                            )
                          : Row(
                              mainAxisAlignment: switch ((properties['title_countdown_layout'] ?? 'left').toString()) {
                                'center' => MainAxisAlignment.center,
                                'right' => MainAxisAlignment.end,
                                _ => MainAxisAlignment.start,
                              },
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (title.isNotEmpty)
                                  Flexible(
                                    fit: FlexFit.loose,
                                    child: GestureDetector(
                                      onTap: isBanner && isSlider ? onEdit : null,
                                      child: Align(
                                        alignment: titleAlignment == TextAlign.center
                                            ? Alignment.center
                                            : titleAlignment == TextAlign.right
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                        child: Text(
                                          title,
                                          maxLines: ((properties['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: _designerFontStyle(
                                          (properties['font_family'] ?? 'Roboto').toString(),
                                          TextStyle(
                                            color: titleColor,
                                            backgroundColor: _color((properties['title_background_color'] ?? '#00000000').toString()),
                                            fontSize: titleFontSize,
                                            fontWeight: (properties['title_font_weight'] ?? 'bold') == 'normal'
                                                ? FontWeight.normal
                                                : (properties['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                            fontFamily: (properties['font_family'] ?? 'Roboto').toString(),
                                            fontStyle: properties['italic'] == true ? FontStyle.italic : FontStyle.normal,
                                            letterSpacing: (properties['letter_spacing'] as num?)?.toDouble() ?? 0,
                                            wordSpacing: (properties['word_spacing'] as num?)?.toDouble() ?? 0,
                                          ),
                                        ),
                                      ),
                                      ),
                                    ),
                                  ),
                                if (title.isNotEmpty && countdownEnabled && countdownExpiry != null)
                                  const SizedBox(width: 8),
                                if (countdownEnabled && countdownExpiry != null)
                                  DesignerCountdownCard(
                                    target: countdownExpiry,
                                    size: (properties['countdown_size'] as num?)?.toDouble() ?? 18,
                                    backgroundColor: _color((properties['countdown_background_color'] ?? '#51408F').toString()),
                                    textColor: _color((properties['countdown_text_color'] ?? '#FFFFFF').toString()),
                                    labelColor: _color((properties['countdown_label_color'] ?? '#EDE7F8').toString()),
                                  ),
                              ],
                            ),
                    ),
                  content,
                ],
              ),
            ),
          ),
        );
        }),
      ),
    );
  }

  Color _color(String input) {
    if (input.toLowerCase() == 'transparent') return Colors.transparent;
    final value = input.replaceFirst('#', '');
    final parsed = int.tryParse(value, radix: 16);
    return Color(parsed == null ? 0xFFF0ECF8 : (value.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  bool _componentEditorOpen = false;

  Future<void> _editComponent(DesignerComponent item) async {
    if (!shouldOpenDesignerComponentEditor(_componentEditorOpen)) return;
    _componentEditorOpen = true;
    try {
      await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerComponentEditor(
        component: item,
        onChanged: () { if (mounted) setState(() {}); },
        onSave: () async {
          final saved = await _persist();
          if (!saved) {
            throw StateError(error ?? 'WordPress did not confirm this component save.');
          }
        },
        onDelete: () => _removeComponent(item),
        // Use the exact full storefront renderer in the editor canvas. The media-only
        // path deliberately hides title, card chrome and section spacing, which
        // made the Properties preview disagree with the published component.
        visualBuilder: () => _componentVisual(item),
        onChooseMedia: _chooseMedia,
        pageConfig: Map<String, dynamic>.from(wordpressConfig),
      )));
    } finally {
      _componentEditorOpen = false;
    }
  }

  Future<void> _openTemplates() async {
    final action = await showModalBottomSheet<String>(
      context: context, showDragHandle: true,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Templates', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
        ListTile(leading: const Icon(Icons.dashboard_customize_rounded), title: const Text('Save current page as template'),
          onTap: () => Navigator.pop(ctx, 'save')),
        ListTile(leading: const Icon(Icons.collections_bookmark_rounded), title: const Text('Use a starter template'),
          onTap: () => Navigator.pop(ctx, 'starter')),
      ])),
    );
    if (action == 'save') {
      final nameController = TextEditingController();
      final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Save template'),
        content: TextField(controller: nameController, autofocus: true, decoration: const InputDecoration(labelText: 'Template name')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, nameController.text.trim()), child: const Text('Save'))],
      ));
      nameController.dispose();
      if (name != null && name.isNotEmpty) {
        templates[name] = currentComponents.map((e) => e.toJson()).toList();
        await _persist();
      }
    } else if (action == 'starter') {
      final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('Choose a starter template'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Fashion storefront'), child: const Text('Fashion storefront')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Deals storefront'), child: const Text('Deals storefront')),
        ],
      ));
      if (name != null) {
        setState(() {
          currentComponents
            ..clear()
            ..addAll(_defaultComponents['Home']!.map((e) => DesignerComponent(id: _id(), type: e['type'] as String, title: e['title'] as String, layout: e['layout'] as String)));
        });
        await _persist();
      }
    }
  }

  Future<void> _openMyTemplates() async {
    if (templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No saved templates yet. Use Templates → Save current page as template.')));
      return;
    }
    final name = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
      title: const Text('My Templates'),
      children: templates.keys.map((name) => SimpleDialogOption(onPressed: () => Navigator.pop(ctx, name.toString()), child: Text(name.toString()))).toList(),
    ));
    if (name != null && templates[name] is List) {
      setState(() {
        pages[selectedPage] = (templates[name] as List).whereType<Map>().map((item) =>
          DesignerComponent.fromJson(Map<String, dynamic>.from(item))).toList();
        selectedId = pages[selectedPage]!.firstOrNull?.id;
      });
      await _persist();
    }
  }

  Future<void> _openReorder() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerReorderPage(
      components: currentComponents,
      onReorder: _reorder,
      iconBuilder: _componentIcon,
      previewBuilder: _componentVisual,
    )));
  }

  Future<void> _saveNavigationLocal(DesignerNavigationConfig value) async {
    navigationConfig = value.clone();
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _saveAppBarLocal(DesignerAppBarConfig value) async {
    appBarConfig = DesignerAppBarConfig(json: value.toJson());
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _openAppBarBuilder() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerAppBarBuilderPage(
      initialConfig: appBarConfig,
      availablePages: _floatingActionPages(),
      onUpload: _uploadGalleryMedia,
      onChooseMedia: _chooseMedia,
      onSave: _saveAppBarLocal,
    )));
  }

  Future<void> _openNavigationBar() async {
    final availablePages = _floatingActionPages();
    await Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => DesignerNavigationBarPage(
        initialConfig: navigationConfig,
        availablePages: availablePages,
        onSave: (value) => _saveNavigationLocal(value),
      ),
    ));
  }

  List<Map<String, String>> _floatingActionPages() {
    return designerPageDestinations(wordpressConfig)
        .map((page) => <String, String>{
          'key': page['key'].toString(),
          'title': page['title'].toString(),
        }).toList();
  }

  Future<void> _saveFloatingActionLocal(String pageKey, Map<String, dynamic>? value) async {
    if (value == null) {
      floatingActions.remove(pageKey);
    } else {
      floatingActions[pageKey] = Map<String, dynamic>.from(value);
    }
    final prefs = await SharedPreferences.getInstance();
    final localData = <String, dynamic>{
      'schema': 'ark-glowhit-designer/v1',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'pages': pages.map((key, value) => MapEntry(key, value.map((e) => e.toJson()).toList())),
      'templates': templates,
      'navigation_bar': navigationConfig.toJson(),
      'app_bar': appBarConfig.toJson(),
      'floating_actions': floatingActions,
    };
    await prefs.setString(_storageKey, const JsonEncoder.withIndent('  ').convert(localData));
    if (mounted) setState(() {});
  }

  Future<void> _openFloatingActionPages() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => DesignerFloatingActionPagesPage(
      availablePages: _floatingActionPages(),
      configuredActions: floatingActions,
      onEdit: (page) async {
        final pageKey = page['key']!;
        final initial = floatingActions[pageKey] is Map
            ? Map<String, dynamic>.from(floatingActions[pageKey] as Map)
            : <String, dynamic>{
                'enabled': true, 'icon_family': 'Material', 'icon': 'add',
                'icon_color': '#FFFFFF', 'background_color': '#5B3A9E',
                'size': 56, 'margin_bottom': 16, 'margin_right': 16,
                'link_type': 'in_app', 'link_value': 'page:home', 'tooltip': page['title'] ?? '',
              };
        final result = await Navigator.push<Map<String, dynamic>?>(context, MaterialPageRoute(
          builder: (_) => DesignerFloatingActionSettingsPage(
            pageTitle: page['title']!,
            initialConfig: initial,
            availablePages: _floatingActionPages(),
          ),
        ));
        if (result != null) await _saveFloatingActionLocal(pageKey, result);
      },
      onRemove: (pageKey) => _saveFloatingActionLocal(pageKey, null),
    )));
  }

  void _openProductSettingsFromMenu() {
    setState(() => selectedPage = 'Product');
    DesignerComponent? productComponent;
    for (final component in currentComponents) {
      if (component.type == 'Product' && component.properties['product_detail_component'] == true) {
        productComponent = component;
        break;
      }
    }
    final selectedProductComponent = productComponent;
    if (selectedProductComponent != null) {
      setState(() => selectedId = selectedProductComponent.id);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Product page opened. Add a Product Details component to edit its settings.')));
    }
    Navigator.of(context).pop();
  }

  Map<String, dynamic> _currentAdsSlidersSettings() {
    final raw = wordpressConfig['ads_sliders_settings'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{'version': 1, 'pages': <String, dynamic>{}};
  }

  List<Map<String, String>> _activeAdsSliderPages() {
    final result = <Map<String, String>>[];
    for (final page in _pages) {
      final active = (pages[page] ?? const <DesignerComponent>[]).any((component) =>
          component.enabled && component.properties['designer_component_type'] == 'ads_slider');
      if (active) result.add({'key': _wordpressPageKey(page), 'title': page});
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> _searchAdsSliderProducts(String search) async {
    final query = search.trim();
    if (query.length < 2) return <Map<String, dynamic>>[];
    final uri = ArkTenantScope.storeUri('wp-json/wc/store/v1/products', query: {'search': query, 'per_page': '12'});
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception('Product search failed (HTTP ${response.statusCode}).');
    final decoded = jsonDecode(response.body);
    if (decoded is! List) return <Map<String, dynamic>>[];
    return decoded.whereType<Map>().map((product) {
      final images = product['images'] is List ? product['images'] as List : const [];
      final firstImage = images.isNotEmpty && images.first is Map ? images.first as Map : const {};
      return <String, dynamic>{
        'id': product['id'], 'name': product['name'] ?? 'Product',
        'image': firstImage['thumbnail'] ?? firstImage['src'] ?? '',
        'price_html': product['price_html'] ?? '',
      };
    }).where((product) => (product['id'] as num?)?.toInt() != null).toList();
  }

  Future<List<Map<String, dynamic>>> _loadAdsSliderCampaigns() async {
    final uri = ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-native/v1/ads-sliders'));
    final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300 || decoded is! Map) {
      throw Exception('Could not load WordPress Ads campaigns (HTTP ${response.statusCode}).');
    }
    final rows = decoded['campaigns'];
    return rows is List ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : <Map<String, dynamic>>[];
  }

  Future<void> _openDesignerSettings() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _DesignerSettingsPage(
      onOpenProductSettings: _openProductSettingsFromMenu,
      adsSlidersSettings: _currentAdsSlidersSettings(),
      activeAdsSliderPages: _activeAdsSliderPages(),
      onAdsSlidersSettingsChanged: (value) => setState(() => wordpressConfig['ads_sliders_settings'] = value),
      loadAdsCampaigns: _loadAdsSliderCampaigns,
      searchAdsProducts: _searchAdsSliderProducts,
      saving: saving,
      publishing: publishing,
      navigationConfig: navigationConfig,
      appBarConfig: appBarConfig,
      floatingActions: floatingActions,
      orderConfirmation: _currentOrderConfirmationConfig(),
      onOrderConfirmationChanged: (value) {
        setState(() => wordpressConfig['order_confirmation'] = value);
      },
      onOpenAppBar: _openAppBarBuilder,
      onOpenFloatingActions: _openFloatingActionPages,
      onOpenNavigation: _openNavigationBar,
      onReorder: _openReorder,
      onTemplates: _openTemplates,
      onMyTemplates: _openMyTemplates,
      onSaveDraft: () => _persist(),
      onPublish: () => _persist(publish: true),
      onChooseMedia: _chooseMedia,
      onUploadLottie: _uploadOrderLottie,
    )));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0),
        dividerColor: _designerBorder,
      ),
      child: Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        title: const Text('ARK Designer', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Designer settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _openDesignerSettings,
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Row(children: [
            const Icon(Icons.edit_note_rounded, color: _designerPurple),
            const SizedBox(width: 8),
            const Text('Edit page', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(width: 12),
            Expanded(child: DropdownButtonFormField<String>(
              initialValue: selectedPage,
              decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11)),
              items: <DropdownMenuItem<String>>[
                for (final page in _builtInPages)
                  DropdownMenuItem(value: page, child: Text(page)),
                const DropdownMenuItem(
                  value: '__add_custom_page__',
                  child: Text('+ Add New Page'),
                ),
                for (final page in _customPages)
                  DropdownMenuItem(value: page, child: Text(page)),
              ],
              onChanged: (value) {
                if (value == '__add_custom_page__') {
                  _addCustomPage();
                } else if (value != null) {
                  _selectPage(value);
                }
              },
            )),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Manage custom pages',
              onPressed: saving || publishing ? null : _manageCustomPages,
              icon: const Icon(Icons.edit_note_rounded),
            ),
          ]),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7E8),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0xFFEBD4A9)),
              ),
              child: Row(children: [
                const Icon(Icons.cloud_off_rounded, color: Color(0xFF9B6A1D), size: 20),
                const SizedBox(width: 9),
                Expanded(child: Text(error!, style: const TextStyle(color: Color(0xFF815719), fontSize: 12))),
                TextButton(
                  onPressed: loading || saving || publishing ? null : () {
                    // Retry is an idempotent publish/read-back reconciliation,
                    // not another reload of the unchanged pending local snapshot.
                    _persist(publish: true);
                  },
                  child: const Text('Retry & Publish'),
                ),
              ]),
            ),
          ),
        Expanded(
          child: currentComponents.isEmpty
              ? const Center(child: Text('No components on this page. Tap Add component.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
                  itemCount: currentComponents.length,
                  itemBuilder: (context, index) {
                    final component = currentComponents[index];
                    return _componentVisual(component, onEdit: () => _editComponent(component));
                  },
                ),
        ),
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 10),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: saving || publishing ? null : _showComponentPicker,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add component'),
            ),
          ),
        )),
      ]),
      ),
    );
  }
}

class _DesignerSettingsPage extends StatefulWidget {
  const _DesignerSettingsPage({
    required this.saving,
    required this.publishing,
    required this.navigationConfig,
    required this.appBarConfig,
    required this.floatingActions,
    required this.orderConfirmation,
    required this.onOrderConfirmationChanged,
    required this.onOpenAppBar,
    required this.onOpenFloatingActions,
    required this.onOpenNavigation,
    required this.onOpenProductSettings,
    required this.adsSlidersSettings,
    required this.activeAdsSliderPages,
    required this.onAdsSlidersSettingsChanged,
    required this.loadAdsCampaigns,
    required this.searchAdsProducts,
    required this.onReorder,
    required this.onTemplates,
    required this.onMyTemplates,
    required this.onSaveDraft,
    required this.onPublish,
    required this.onChooseMedia,
    required this.onUploadLottie,
  });
  final bool saving;
  final bool publishing;
  final DesignerNavigationConfig navigationConfig;
  final DesignerAppBarConfig appBarConfig;
  final Map<String, dynamic> floatingActions;
  final Map<String, dynamic> orderConfirmation;
  final ValueChanged<Map<String, dynamic>> onOrderConfirmationChanged;
  final VoidCallback onOpenAppBar;
  final VoidCallback onOpenFloatingActions;
  final VoidCallback onOpenNavigation;
  final VoidCallback onOpenProductSettings;
  final Map<String, dynamic> adsSlidersSettings;
  final List<Map<String, String>> activeAdsSliderPages;
  final ValueChanged<Map<String, dynamic>> onAdsSlidersSettingsChanged;
  final Future<List<Map<String, dynamic>>> Function() loadAdsCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchAdsProducts;
  final VoidCallback onReorder;
  final VoidCallback onTemplates;
  final VoidCallback onMyTemplates;
  final Future<void> Function() onSaveDraft;
  final Future<void> Function() onPublish;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;

  @override
  State<_DesignerSettingsPage> createState() => _DesignerSettingsPageState();
}

class _DesignerSettingsPageState extends State<_DesignerSettingsPage> {
  bool busy = false;
  bool publishingAction = false;

  Future<void> _run(Future<void> Function() action, {required bool publish}) async {
    if (busy) return;
    setState(() { busy = true; publishingAction = publish; });
    try {
      await action();
    } finally {
      if (mounted) setState(() { busy = false; publishingAction = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = busy || widget.saving || widget.publishing;
    return Scaffold(
      appBar: AppBar(title: const Text('Designer Settings')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Publish & Sync', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Save your current design as a draft or publish the configuration to the connected WordPress store.'),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: working ? null : () => _run(widget.onSaveDraft, publish: false),
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save Draft'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: working ? null : () => _run(widget.onPublish, publish: true),
                        icon: const Icon(Icons.publish_rounded),
                        label: const Text('Publish JSON'),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.reorder_rounded),
                      title: const Text('Reorder Components'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onReorder,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.dashboard_customize_rounded),
                      title: const Text('Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onTemplates,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.collections_bookmark_rounded),
                      title: const Text('My Templates'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: working ? null : widget.onMyTemplates,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.shopping_bag_outlined, color: _designerPurple),
                  title: const Text('Product Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Gallery, price, description, SKU, vendor, GST, stock and buttons'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenProductSettings,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.campaign_rounded, color: _designerPurple),
                  title: const Text('Ads Sliders Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.activeAdsSliderPages.length} active page(s) · campaigns, trending products and page controls'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _AdsSlidersSettingsPage(
                        initial: widget.adsSlidersSettings,
                        activePages: widget.activeAdsSliderPages,
                        loadCampaigns: widget.loadAdsCampaigns,
                        searchProducts: widget.searchAdsProducts,
                      )),
                    );
                    if (result != null) widget.onAdsSlidersSettingsChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.receipt_long_rounded, color: _designerPurple),
                  title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.orderConfirmation['design'] ?? 'premium'} · confirmation page, animation and order details'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : () async {
                    final result = await Navigator.of(context).push<Map<String, dynamic>>(
                      MaterialPageRoute(builder: (_) => _OrderConfirmationSettingsPage(
                        initial: widget.orderConfirmation,
                        onChooseMedia: widget.onChooseMedia,
                        onUploadLottie: widget.onUploadLottie,
                      )),
                    );
                    if (result != null) widget.onOrderConfirmationChanged(result);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.view_quilt_rounded, color: _designerPurple),
                  title: const Text('App Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.appBarConfig.preset} · 12 designs · live preview and voice search'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenAppBar,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.add_circle_outline_rounded, color: _designerPurple),
                  title: const Text('Floating Action Button', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${widget.floatingActions.length} page(s) configured · choose pages, icons and links'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenFloatingActions,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: const Icon(Icons.navigation, color: _designerPurple),
                  title: const Text('Navigation Bar', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Edit buttons, links, icons, colours and live preview'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: working ? null : widget.onOpenNavigation,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: const Icon(Icons.phone_android_rounded),
                  title: const Text('App Settings', style: TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _DesignerAppSettingsPage(onChooseMedia: widget.onChooseMedia),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (working)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 42, height: 42, child: CircularProgressIndicator(strokeWidth: 4)),
                          const SizedBox(height: 14),
                          Text(publishingAction || widget.publishing ? 'Publishing…' : 'Saving draft…'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AdsSlidersSettingsPage extends StatefulWidget {
  const _AdsSlidersSettingsPage({
    required this.initial,
    required this.activePages,
    required this.loadCampaigns,
    required this.searchProducts,
  });
  final Map<String, dynamic> initial;
  final List<Map<String, String>> activePages;
  final Future<List<Map<String, dynamic>>> Function() loadCampaigns;
  final Future<List<Map<String, dynamic>>> Function(String query) searchProducts;

  @override
  State<_AdsSlidersSettingsPage> createState() => _AdsSlidersSettingsPageState();
}

class _AdsSlidersSettingsPageState extends State<_AdsSlidersSettingsPage> {
  late Map<String, dynamic> value;
  late Map<String, dynamic> pages;
  late Future<List<Map<String, dynamic>>> campaignsFuture;
  final Map<String, TextEditingController> _productSearchControllers = <String, TextEditingController>{};
  final Map<String, Timer> _productSearchDebounces = <String, Timer>{};
  final Map<String, List<Map<String, dynamic>>> _productSearchResults = <String, List<Map<String, dynamic>>>{};
  final Map<String, bool> _productSearchLoading = <String, bool>{};
  final Map<String, String> _productSearchError = <String, String>{};

  @override
  void initState() {
    super.initState();
    value = Map<String, dynamic>.from(widget.initial);
    final raw = value['pages'];
    pages = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    campaignsFuture = widget.loadCampaigns();
  }

  Widget _adsSourcePill(IconData icon, String label) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white24)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white, size: 20),
        const SizedBox(height: 4),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
      ]),
    ),
  );

  Map<String, dynamic> _page(String key) {
    final raw = pages[key];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{
      'enabled': true,
      'campaign_ids': <int>[],
      'include_trending': false,
      'trending_source': 'best_selling',
      'trending_limit': 4,
      'show_custom_products': false,
      'custom_product_ids': <int>[],
      'include_random_products': false,
      'random_product_count': 4,
    };
  }

  void _update(String key, Map<String, dynamic> config) {
    setState(() => pages[key] = config);
  }

  void _queueProductSearch(String pageKey, String query) {
    _productSearchDebounces[pageKey]?.cancel();
    if (query.trim().length < 2) {
      setState(() {
        _productSearchResults[pageKey] = <Map<String, dynamic>>[];
        _productSearchError[pageKey] = '';
        _productSearchLoading[pageKey] = false;
      });
      return;
    }
    _productSearchDebounces[pageKey] = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() { _productSearchLoading[pageKey] = true; _productSearchError[pageKey] = ''; });
      try {
        final rows = await widget.searchProducts(query);
        if (mounted) setState(() => _productSearchResults[pageKey] = rows);
      } catch (error) {
        if (mounted) setState(() {
          _productSearchResults[pageKey] = <Map<String, dynamic>>[];
          _productSearchError[pageKey] = error.toString();
        });
      } finally {
        if (mounted) setState(() => _productSearchLoading[pageKey] = false);
      }
    });
  }

  @override
  void dispose() {
    for (final timer in _productSearchDebounces.values) { timer.cancel(); }
    for (final controller in _productSearchControllers.values) { controller.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ads Sliders Settings'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, <String, dynamic>{
              ...value, 'version': 1, 'pages': pages,
            }),
            child: const Text('Done'),
          ),
        ],
      ),
      body: widget.activePages.isEmpty
          ? const Center(child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('Add an Ads Sliders component to a page first. That page will appear here automatically.', textAlign: TextAlign.center),
            ))
          : FutureBuilder<List<Map<String, dynamic>>>(
              future: campaignsFuture,
              builder: (context, snapshot) {
                final campaigns = snapshot.data ?? const <Map<String, dynamic>>[];
                return ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFF51408F), Color(0xFF8168BD)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Build your product strip', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 5),
                        const Text('Choose a source for each page. Promo campaigns keep their WordPress targeting rules.', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        const SizedBox(height: 12),
                        Row(children: [
                          _adsSourcePill(Icons.campaign_rounded, 'Campaigns'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.touch_app_rounded, 'Your picks'),
                          const SizedBox(width: 7),
                          _adsSourcePill(Icons.shuffle_rounded, 'Random'),
                        ]),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    const Text('Choose which products appear on each active page.', style: TextStyle(color: _designerMuted)),
                    const SizedBox(height: 12),
                    if (snapshot.connectionState == ConnectionState.waiting)
                      const LinearProgressIndicator(),
                    if (snapshot.hasError)
                      Card(child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('Campaigns could not be loaded'),
                        subtitle: Text(snapshot.error.toString()),
                        trailing: IconButton(icon: const Icon(Icons.refresh),
                          onPressed: () => setState(() => campaignsFuture = widget.loadCampaigns())),
                      )),
                    if (snapshot.hasData && campaigns.isEmpty)
                      const Card(child: ListTile(
                        leading: Icon(Icons.campaign_outlined),
                        title: Text('No active campaigns'),
                        subtitle: Text('Publish an enabled Promo Campaign in WordPress. Its date schedule and product targeting will be applied automatically.'),
                      )),
                    for (final page in widget.activePages) ...[
                      Builder(builder: (context) {
                        final key = page['key'] ?? '';
                        final title = page['title'] ?? key;
                        final config = _page(key);
                        final selected = (config['campaign_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final customSelected = (config['custom_product_ids'] as List? ?? const [])
                            .map((e) => int.tryParse(e.toString()) ?? 0)
                            .where((e) => e > 0).toSet();
                        final useAll = config['use_all_campaigns'] != false;
                        final productSearchController = _productSearchControllers.putIfAbsent(key, TextEditingController.new);
                        final productSearchResults = _productSearchResults[key] ?? const <Map<String, dynamic>>[];
                        final productSearchLoading = _productSearchLoading[key] == true;
                        final productSearchError = _productSearchError[key] ?? '';
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                                Switch(value: config['enabled'] != false, onChanged: (enabled) {
                                  config['enabled'] = enabled; _update(key, config);
                                }),
                              ]),
                              Text(config['enabled'] == false ? 'Ads are disabled on this page.' : 'Ads are active on this page.',
                                  style: const TextStyle(fontSize: 12, color: _designerMuted)),
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Use all active campaigns'),
                                subtitle: const Text('WordPress still applies category/product targets and schedule.'),
                                value: useAll,
                                onChanged: (enabled) {
                                  config['use_all_campaigns'] = enabled;
                                  if (enabled) config['campaign_ids'] = <int>[];
                                  _update(key, config);
                                },
                              ),
                              if (!useAll) ...[
                                const Text('Choose campaigns', style: TextStyle(fontWeight: FontWeight.w700)),
                                if (campaigns.isEmpty)
                                  const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Text('No campaigns available to select.')),
                                for (final campaign in campaigns)
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: selected.contains(int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0),
                                    title: Text((campaign['title'] ?? campaign['heading'] ?? 'Campaign').toString()),
                                    subtitle: Text('Campaign #${campaign['campaign_id'] ?? '—'} · ${((campaign['products'] is List) ? (campaign['products'] as List).length : 0)} products'),
                                    onChanged: (checked) {
                                      final id = int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0;
                                      if (id <= 0) return;
                                      if (checked == true) selected.add(id); else selected.remove(id);
                                      config['campaign_ids'] = selected.toList()..sort();
                                      _update(key, config);
                                    },
                                  ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Show Trending Items with Ads'),
                                subtitle: const Text('Append a separate Trending-labelled product selection.'),
                                value: config['include_trending'] == true,
                                onChanged: (enabled) { config['include_trending'] = enabled; _update(key, config); },
                              ),
                              if (config['include_trending'] == true) ...[
                                DropdownButtonFormField<String>(
                                  initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(config['trending_source'])
                                      ? config['trending_source'] : 'best_selling',
                                  decoration: const InputDecoration(labelText: 'Trending source'),
                                  items: const [
                                    DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                                    DropdownMenuItem(value: 'new_arrivals', child: Text('New Arrivals')),
                                    DropdownMenuItem(value: 'featured', child: Text('Featured')),
                                    DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                                  ],
                                  onChanged: (source) { if (source != null) { config['trending_source'] = source; _update(key, config); } },
                                ),
                                const SizedBox(height: 8),
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['trending_limit'] as num?)?.toInt())
                                      ? (config['trending_limit'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Number of trending products'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['trending_limit'] = count; _update(key, config); } },
                                ),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.playlist_add_rounded, color: _designerPurple),
                                title: const Text('Add your own products'),
                                subtitle: const Text('Search WooCommerce and choose specific products for this page.'),
                                value: config['show_custom_products'] == true,
                                onChanged: (enabled) {
                                  config['show_custom_products'] = enabled;
                                  _update(key, config);
                                },
                              ),
                              if (config['show_custom_products'] == true) ...[
                                TextField(
                                  controller: productSearchController,
                                  decoration: InputDecoration(
                                    labelText: 'Search products to add',
                                    hintText: 'Enter product name…',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: productSearchController.text.isEmpty ? null : IconButton(
                                      tooltip: 'Clear search',
                                      onPressed: () {
                                        productSearchController.clear();
                                        _queueProductSearch(key, '');
                                      },
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onChanged: (query) => _queueProductSearch(key, query),
                                ),
                                if (productSearchLoading) const Padding(
                                  padding: EdgeInsets.all(8), child: LinearProgressIndicator(),
                                ),
                                if (productSearchError.isNotEmpty)
                                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(productSearchError, style: const TextStyle(color: Colors.red))),
                                if (customSelected.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text('${customSelected.length} selected product(s)', style: const TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
                                  Wrap(spacing: 6, runSpacing: 6, children: customSelected.map((id) => InputChip(
                                    label: Text('Product #$id'),
                                    onDeleted: () {
                                      customSelected.remove(id);
                                      config['custom_product_ids'] = customSelected.toList()..sort();
                                      _update(key, config);
                                    },
                                  )).toList()),
                                ],
                                if (productSearchResults.isNotEmpty)
                                  ...productSearchResults.map((product) {
                                    final id = (product['id'] as num?)?.toInt() ?? 0;
                                    final image = (product['image'] ?? '').toString();
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      value: customSelected.contains(id),
                                      secondary: image.startsWith('http')
                                          ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(image, width: 48, height: 48, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.shopping_bag_outlined)))
                                          : const Icon(Icons.shopping_bag_outlined),
                                      title: Text((product['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                                      subtitle: Text('WooCommerce product #$id'),
                                      onChanged: (checked) {
                                        if (checked == true) {
                                          customSelected.add(id);
                                        } else {
                                          customSelected.remove(id);
                                        }
                                        config['custom_product_ids'] = customSelected.toList()..sort();
                                        _update(key, config);
                                      },
                                    );
                                  }),
                                if (productSearchController.text.trim().length >= 2 && !productSearchLoading && productSearchResults.isEmpty && productSearchError.isEmpty)
                                  const Padding(padding: EdgeInsets.all(8), child: Text('No products found. Try another product name.')),
                              ],
                              const Divider(height: 18),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                secondary: const Icon(Icons.shuffle_rounded, color: _designerPurple),
                                title: const Text('Add random products'),
                                subtitle: const Text('Mix extra random visible WooCommerce products into this slider.'),
                                value: config['include_random_products'] == true,
                                onChanged: (enabled) { config['include_random_products'] = enabled; _update(key, config); },
                              ),
                              if (config['include_random_products'] == true)
                                DropdownButtonFormField<int>(
                                  initialValue: [2,4,6,8,10,12].contains((config['random_product_count'] as num?)?.toInt())
                                      ? (config['random_product_count'] as num).toInt() : 4,
                                  decoration: const InputDecoration(labelText: 'Random product count'),
                                  items: [2,4,6,8,10,12].map((count) => DropdownMenuItem(value: count, child: Text('$count products'))).toList(),
                                  onChanged: (count) { if (count != null) { config['random_product_count'] = count; _update(key, config); } },
                                ),
                            ]),
                          ),
                        );
                      }),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, <String, dynamic>{
                        ...value, 'version': 1, 'pages': pages,
                      }),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Save Ads Settings'),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _OrderConfirmationSettingsPage extends StatefulWidget {
  const _OrderConfirmationSettingsPage({required this.initial, required this.onChooseMedia, required this.onUploadLottie});
  final Map<String, dynamic> initial;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Future<Map<String, dynamic>?> Function() onUploadLottie;
  @override
  State<_OrderConfirmationSettingsPage> createState() => _OrderConfirmationSettingsPageState();
}

class _OrderConfirmationSettingsPageState extends State<_OrderConfirmationSettingsPage> {
  late Map<String, dynamic> value;
  late final TextEditingController title;
  late final TextEditingController description;
  late final TextEditingController animationUrl;
  late final Map<String, TextEditingController> colorControllers;
  bool mediaBusy = false;
  static const colorKeys = <String>['background_color','surface_color','primary_color','accent_color','text_color','muted_color'];

  @override
  void initState() {
    super.initState();
    value = <String, dynamic>{..._defaultOrderConfirmationConfig, ...widget.initial};
    title = TextEditingController(text: (value['title'] ?? '').toString());
    description = TextEditingController(text: (value['description'] ?? '').toString());
    animationUrl = TextEditingController(text: (value['animation_url'] ?? '').toString());
    colorControllers = {for (final key in colorKeys) key: TextEditingController(text: (value[key] ?? '').toString())};
  }

  @override
  void dispose() {
    title.dispose(); description.dispose(); animationUrl.dispose();
    for (final c in colorControllers.values) { c.dispose(); }
    super.dispose();
  }

  void update(String key, dynamic next) => setState(() => value[key] = next);

  Color previewColor(String key, Color fallback) {
    final raw = (value[key] ?? '').toString().trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)) return fallback;
    return Color(0xFF000000 | int.parse(raw, radix: 16));
  }

  Widget sectionHeading(IconData icon, String heading, String detail) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(children: [
      Container(width: 38, height: 38, decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: _designerPurple)),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(heading, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerText)),
        Text(detail, style: const TextStyle(fontSize: 12, color: _designerMuted)),
      ])),
    ]),
  );

  Widget previewAnimation(Color accent) {
    final url = (value['animation_url'] ?? '').toString().trim();
    final height = ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(70.0, 180.0).toDouble();
    if (value['enabled'] == false) return SizedBox(height: 60, child: Icon(Icons.animation_outlined, color: accent, size: 40));
    if (url.isEmpty) return SizedBox(height: height, child: Icon(Icons.verified_rounded, color: accent, size: 72));
    if (value['animation_type'] == 'image') {
      return SizedBox(height: height, width: double.infinity, child: Image.network(url, key: UniqueKey(), fit: BoxFit.contain,
        gaplessPlayback: true, errorBuilder: (_, __, ___) => Icon(Icons.broken_image_outlined, color: accent, size: 40)));
    }
    return SizedBox(height: height, width: double.infinity, child: Lottie.network(url, key: UniqueKey(),
      fit: BoxFit.contain, repeat: value['animation_repeat'] != false,
      errorBuilder: (_, __, ___) => Icon(Icons.animation_outlined, color: accent, size: 40)));
  }

  Widget previewRow(String key, String label, String sample, Color textColor, Color muted) {
    if (value[key] == false) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(color: muted, fontSize: 11))),
      Flexible(child: Text(sample, textAlign: TextAlign.end, style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w700))),
    ]));
  }

  Widget livePreview() {
    final bg = previewColor('background_color', const Color(0xFFF5F7FB));
    final surface = previewColor('surface_color', Colors.white);
    final primary = previewColor('primary_color', _designerPurple);
    final accent = previewColor('accent_color', const Color(0xFF16A05A));
    final textColor = previewColor('text_color', const Color(0xFF202733));
    final muted = previewColor('muted_color', const Color(0xFF727985));
    final minimal = value['design'] == 'minimal';
    final celebration = value['design'] == 'celebration';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18), border: Border.all(color: _designerBorder)),
      child: Column(children: [
        if (!minimal) Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.verified_user_rounded, color: accent, size: 17), const SizedBox(width: 7),
            Expanded(child: Text(celebration ? 'GREAT NEWS!' : 'ORDER CONFIRMED', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w900))),
            if (value['show_order_id'] != false) Text('#602', style: TextStyle(color: primary, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(height: 6),
        if (value['enabled'] != false) previewAnimation(accent),
        if (value['show_title'] != false) Text(title.text.isEmpty ? 'Order placed successfully!' : title.text,
          textAlign: TextAlign.center, style: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.w900)),
        if (value['show_description'] != false) Padding(padding: const EdgeInsets.only(top: 5, bottom: 8),
          child: Text(description.text.isEmpty ? 'Thank you! Your order has been sent to the store.' : description.text,
            textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11))),
        Container(width: double.infinity, padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('ORDER SUMMARY', style: TextStyle(color: textColor, fontSize: 10, fontWeight: FontWeight.w900)),
            previewRow('show_order_id','Order ID','#602',textColor,muted),
            previewRow('show_amount','Order amount','₹739.00',textColor,muted),
            previewRow('show_payment_status','Payment status','SUCCESS',textColor,muted),
            previewRow('show_order_status','Order status','ON-HOLD',textColor,muted),
            previewRow('show_payment_method','Payment method','Cash on delivery',textColor,muted),
            previewRow('show_customer_name','Customer','Customer name',textColor,muted),
            previewRow('show_order_date','Order date','23/12/2026',textColor,muted),
            previewRow('show_shipping_address','Shipping address','Delivery address',textColor,muted),
            previewRow('show_items','Order items','Wireless Headset × 1',textColor,muted),
          ])),
        if (value['show_recommended_products'] != false) Padding(padding: const EdgeInsets.only(top: 8),
          child: Align(alignment: Alignment.centerLeft, child: Text('You may also like · Product cards',
            style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w800)))),
      ]),
    );
  }

  Widget card(Widget child) => Card(color: _designerSurface, elevation: 0, margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: _designerBorder)),
    child: Padding(padding: const EdgeInsets.all(15), child: child));

  Widget toggle(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero, dense: true, title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
    value: value[key] != false, onChanged: (next) => update(key, next), activeColor: _designerPurple,
  );

  Future<void> chooseMedia() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url;
        value['animation_attachment_id'] = (media['id'] ?? 0) is num ? media['id'] : int.tryParse((media['id'] ?? '0').toString()) ?? 0;
        value['animation_type'] = 'image';
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  Future<void> uploadLottie() async {
    if (mediaBusy) return;
    setState(() => mediaBusy = true);
    try {
      final uploaded = await widget.onUploadLottie();
      if (!mounted || uploaded == null) return;
      final url = (uploaded['animation_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      animationUrl.text = url;
      setState(() {
        value['animation_url'] = url; value['animation_type'] = 'lottie';
        value['animation_tenant_id'] = uploaded['tenant_id'] ?? ''; value['animation_attachment_id'] = 0;
      });
    } finally { if (mounted) setState(() => mediaBusy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final custom = value['design'] == 'custom';
    return Theme(
      data: Theme.of(context).copyWith(scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText, elevation: 0)),
      child: Scaffold(
        backgroundColor: _designerBackground,
        appBar: AppBar(title: const Text('Order Setting', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [Padding(padding: const EdgeInsets.only(right: 12), child: Center(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: _designerPurple.withOpacity(.1), borderRadius: BorderRadius.circular(20)),
            child: const Text('LIVE PREVIEW', style: TextStyle(color: _designerPurple, fontSize: 9, fontWeight: FontWeight.w900)),
          )))],
        ),
        body: Column(children: [
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 18), children: [
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.phone_android_rounded, 'Live preview', 'Changes appear here before you apply them.'),
              livePreview(),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.palette_outlined, 'Confirmation design', 'Choose the layout and success animation.'),
              DropdownButtonFormField<String>(
                value: (value['design'] ?? 'premium').toString(),
                decoration: const InputDecoration(labelText: 'Design', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'premium', child: Text('Premium success card')),
                  DropdownMenuItem(value: 'celebration', child: Text('Celebration')),
                  DropdownMenuItem(value: 'minimal', child: Text('Minimal')),
                  DropdownMenuItem(value: 'custom', child: Text('Custom colours')),
                ],
                onChanged: (next) { if (next != null) update('design', next); },
              ),
              if (custom) ...[
                const SizedBox(height: 12), const Text('Theme colours', style: TextStyle(fontWeight: FontWeight.w800)),
                for (final key in colorKeys) Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
                  controller: colorControllers[key], decoration: InputDecoration(labelText: key.replaceAll('_', ' '), border: const OutlineInputBorder()),
                  onChanged: (next) => update(key, next.trim()),
                )),
              ],
              const SizedBox(height: 8),
              toggle('enabled', 'Show success animation'),
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['title'] = v)),
              const SizedBox(height: 10),
              TextField(controller: description, minLines: 2, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => value['description'] = v)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: (value['animation_type'] ?? 'lottie').toString(),
                decoration: const InputDecoration(labelText: 'Animation type', border: OutlineInputBorder()),
                items: const [DropdownMenuItem(value: 'lottie', child: Text('Lottie JSON URL')),
                  DropdownMenuItem(value: 'image', child: Text('Image / GIF from Media Library'))],
                onChanged: (next) { if (next != null) update('animation_type', next); },
              ),
              const SizedBox(height: 10),
              TextField(controller: animationUrl, decoration: const InputDecoration(labelText: 'Animation URL', hintText: 'https://…', border: OutlineInputBorder()),
                onChanged: (v) => update('animation_url', v.trim())),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: mediaBusy ? null : uploadLottie, icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Upload Lottie JSON from phone')),
              OutlinedButton.icon(onPressed: mediaBusy ? null : chooseMedia,
                icon: mediaBusy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.photo_library_outlined),
                label: Text(mediaBusy ? 'Opening WordPress Media Library…' : 'Choose image / GIF from WordPress Media Library')),
              toggle('animation_repeat', 'Repeat animation'),
              Row(children: [
                const Expanded(child: Text('Animation height', style: TextStyle(fontWeight: FontWeight.w600))),
                Text((value['animation_height'] ?? 190).toString() + ' px', style: const TextStyle(color: _designerPurple, fontWeight: FontWeight.w800)),
              ]),
              Slider(value: ((value['animation_height'] as num?)?.toDouble() ?? 190).clamp(90.0, 360.0).toDouble(),
                min: 90, max: 360, divisions: 54, onChanged: (next) => update('animation_height', next.round())),
            ])),
            const SizedBox(height: 12),
            card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              sectionHeading(Icons.tune_rounded, 'Order information visibility', 'Switch each row on or off in the confirmation screen.'),
              toggle('show_title', 'Title'), toggle('show_description', 'Description'), toggle('show_order_id', 'Order ID'),
              toggle('show_amount', 'Order amount'), toggle('show_payment_status', 'Payment status'),
              toggle('show_order_status', 'Order status'), toggle('show_payment_method', 'Payment method'),
              toggle('show_customer_name', 'Customer name'), toggle('show_order_date', 'Order date'),
              toggle('show_items', 'Order items'), toggle('show_shipping_address', 'Shipping address'),
              toggle('show_recommended_products', 'Recommended products'),
            ])),
          ])),
          SafeArea(top: false, child: Container(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
            decoration: BoxDecoration(color: _designerSurface, border: Border(top: BorderSide(color: _designerBorder))),
            child: SizedBox(width: double.infinity, height: 48, child: FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(<String, dynamic>{...value}),
              icon: const Icon(Icons.check_rounded), label: const Text('Apply Order Settings', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(backgroundColor: _designerPurple, foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            )),
          )),
        ]),
      ),
    );
  }
}

class _CountdownDateTimeSettings extends StatefulWidget {
  const _CountdownDateTimeSettings({required this.initialValue, required this.onChanged});
  final String initialValue;
  final ValueChanged<String> onChanged;

  @override
  State<_CountdownDateTimeSettings> createState() => _CountdownDateTimeSettingsState();
}

class _CountdownDateTimeSettingsState extends State<_CountdownDateTimeSettings> {
  DateTime? _value;

  @override
  void initState() {
    super.initState();
    _value = DateTime.tryParse(widget.initialValue);
  }

  String _label() {
    final value = _value;
    if (value == null) return 'Select countdown date and time';
    final date = '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
    final time = '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
    return '$date · $time';
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final initial = _value ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (!mounted || time == null) return;
    final next = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!next.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a future date and time.')),
      );
      return;
    }
    setState(() => _value = next);
    widget.onChanged(next.toIso8601String());
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _pick,
    icon: const Icon(Icons.event_available_outlined),
    label: Text(_label()),
  );
}

class _DesignerAppSettingsPage extends StatefulWidget {
  const _DesignerAppSettingsPage({required this.onChooseMedia});
  final Future<Map<String, dynamic>?> Function() onChooseMedia;

  @override
  State<_DesignerAppSettingsPage> createState() => _DesignerAppSettingsPageState();
}

class _DesignerAppSettingsPageState extends State<_DesignerAppSettingsPage> {
  static String get _storageKey => ArkTenantScope.key('designer_splash_config');
  final _durationController = TextEditingController(text: '3');
  String _imageUrl = '';
  int _attachmentId = 0;
  String _fit = 'contain';
  double _imageScale = 1;
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        _imageUrl = (data['image_url'] ?? '').toString();
        _attachmentId = (data['attachment_id'] as num?)?.toInt() ?? 0;
        _enabled = data['enabled'] == true && _imageUrl.isNotEmpty;
        _durationController.text = ((data['duration_seconds'] as num?)?.toInt() ?? 3).toString();
        _imageScale = ((data['image_scale'] as num?)?.toDouble() ?? 1).clamp(.25, 2.0).toDouble();
        _fit = (data['fit'] ?? 'contain').toString();
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final seconds = int.tryParse(_durationController.text.trim());
    if (seconds == null || seconds < 1 || seconds > 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash duration must be between 1 and 15 seconds.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode({
        'enabled': _enabled && _imageUrl.isNotEmpty,
        'image_url': _imageUrl,
        'attachment_id': _attachmentId,
        'duration_seconds': seconds,
        'image_scale': _imageScale,
        'fit': _fit,
      }));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Splash settings saved on this device.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseImage() async {
    final media = await widget.onChooseMedia();
    if (!mounted || media == null) return;
    final url = (media['source_url'] ?? media['url'] ?? '').toString().trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selected Media Library image has no URL.')),
      );
      return;
    }
    setState(() {
      _imageUrl = url;
      _attachmentId = (media['id'] as num?)?.toInt() ?? int.tryParse((media['id'] ?? '0').toString()) ?? 0;
    });
  }

  void _removeImage() => setState(() {
    _imageUrl = '';
    _attachmentId = 0;
  });

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final fit = switch (_fit) {
      'cover' => BoxFit.cover,
      'fill' => BoxFit.fill,
      _ => BoxFit.contain,
    };
    return Theme(
      data: ThemeData.light().copyWith(scaffoldBackgroundColor: Colors.white),
      child: Scaffold(
        key: const ValueKey('designer-app-settings-page'),
        backgroundColor: Colors.white,
        appBar: AppBar(title: const Text('App Settings')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              elevation: 0,
              color: const Color(0xFFF4F1F8),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Splash Screen · Live Preview', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Container(
                    height: 210,
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: _imageUrl.isEmpty
                        ? const Center(child: Text('Choose a WordPress image or GIF'))
                        : Center(
                            child: Transform.scale(
                              scale: _imageScale,
                              child: Image.network(
                                _imageUrl,
                                fit: fit,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  Text(_imageUrl.isEmpty ? 'No splash image selected' : 'WordPress attachment #$_attachmentId',
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable launch splash screen',
                style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(_imageUrl.isEmpty
                  ? 'Choose an uploaded image first. No built-in app logo will be shown.'
                  : 'Show only this uploaded image before the Home page opens.'),
              value: _enabled && _imageUrl.isNotEmpty,
              onChanged: _imageUrl.isEmpty ? null : (value) => setState(() => _enabled = value),
            ),
            OutlinedButton.icon(
              onPressed: _chooseImage,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose from WordPress Media Library'),
            ),
            if (_imageUrl.isNotEmpty)
              TextButton.icon(
                onPressed: _removeImage,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove splash image'),
              ),
            TextField(
              controller: _durationController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Splash duration (seconds)',
                helperText: '1 to 15 seconds',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _fit,
              decoration: const InputDecoration(labelText: 'Image display size'),
              items: const [
                DropdownMenuItem(value: 'contain', child: Text('Contain · show full image')),
                DropdownMenuItem(value: 'cover', child: Text('Cover · fill screen')),
                DropdownMenuItem(value: 'fill', child: Text('Fill · stretch to screen')),
              ],
              onChanged: (value) => setState(() => _fit = value ?? 'contain'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(child: Text('Image scale')),
              Text('${(_imageScale * 100).round()}%'),
            ]),
            Slider(
              min: .25,
              max: 2,
              divisions: 35,
              value: _imageScale,
              onChanged: (value) => setState(() => _imageScale = value),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: const Text('Save Splash Settings'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerGalleryMediaPreview extends StatefulWidget {
  const _DesignerGalleryMediaPreview({
    super.key, required this.imageUrls, required this.height, required this.radius,
    required this.autoplay, required this.interval, required this.fit,
  });
  final List<String> imageUrls;
  final double height;
  final double radius;
  final bool autoplay;
  final Duration interval;
  final String fit;
  @override
  State<_DesignerGalleryMediaPreview> createState() => _DesignerGalleryMediaPreviewState();
}

class _DesignerGalleryMediaPreviewState extends State<_DesignerGalleryMediaPreview> {
  late final PageController _controller;
  Timer? _timer;
  int _index = 0;
  @override
  void initState() { super.initState(); _controller = PageController(); _restartTimer(); }
  @override
  void didUpdateWidget(covariant _DesignerGalleryMediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoplay != widget.autoplay || oldWidget.interval != widget.interval || oldWidget.imageUrls.length != widget.imageUrls.length) _restartTimer();
  }
  void _restartTimer() {
    _timer?.cancel();
    if (!widget.autoplay || widget.imageUrls.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.imageUrls.length;
      _controller.animateToPage(next, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    });
  }
  @override
  void dispose() { _timer?.cancel(); _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity, height: widget.height,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius.clamp(0, 60).toDouble()),
      child: PageView.builder(
        controller: _controller, itemCount: widget.imageUrls.length,
        onPageChanged: (value) => setState(() => _index = value),
        itemBuilder: (_, index) => Image.network(
          widget.imageUrls[index],
          fit: widget.fit == 'cover' ? BoxFit.cover : BoxFit.contain,
          width: double.infinity, height: double.infinity, gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
        ),
      ),
    ),
  );
}
class _DesignerComponentEditor extends StatefulWidget {
  const _DesignerComponentEditor({
    required this.component,
    required this.onChanged,
    required this.onSave,
    required this.onDelete,
    required this.visualBuilder,
    required this.onChooseMedia,
    required this.pageConfig,
  });

  final DesignerComponent component;
  final VoidCallback onChanged;
  final Future<void> Function() onSave;
  final Future<void> Function() onDelete;
  final Widget Function() visualBuilder;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerComponentEditor> createState() => _DesignerComponentEditorState();
}

class _DesignerComponentEditorState extends State<_DesignerComponentEditor> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _addingChild = false;
  bool _savingNow = false;
  DesignerComponent get item => widget.component;

  Future<bool> _saveOnce() async {
    if (_savingNow) return false;
    setState(() => _savingNow = true);
    try {
      await widget.onSave();
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Component was not closed because save failed: ' + _friendlyDesignerError(error))),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _savingNow = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _title.text = item.title;
    _description.text = (item.properties['description'] ?? '').toString();
  }

  @override
  void dispose() { _title.dispose(); _description.dispose(); super.dispose(); }

  void _change(String key, dynamic value) {
    setState(() {
      item.properties[key] = value;
      // Keep the native Designer model and the published Shopping renderer in sync.
      const aliases = <String, String>{
        'background_color': 'section_background',
        'title_color': 'text_color',
        'height': 'height_px',
        'max_cross_axis_extent': 'max_width_px',
        'border_radius': 'corner_radius',
        'cross_axis_count': 'columns',
        'cross_aspect_ratio': 'card_aspect_ratio',
        'elevation': 'card_depth',
        'fixed_grid_view_count': 'limit',
        'arrows': 'show_arrows',
        'dots': 'show_dots',
        'pause': 'pause_on_interaction',
      };
      final alias = aliases[key];
      if (alias != null) item.properties[alias] = value;
      if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') {
        if (key == 'height') item.properties['promo_card_height'] = (value as num).toDouble().clamp(112, 240);
        if (key == 'promo_card_height') item.properties['height'] = value;
      }
      if (key == 'width') item.properties['width_pct'] = ((value as num).toDouble() * 100);
      if (key == 'autoplay_seconds') item.properties['interval_ms'] = ((value as num).toDouble() * 1000).round();
      if (key == 'fade') item.properties['transition'] = value == true ? 'fade' : 'slide';
      if (key == 'view_fraction') item.properties['card_width'] = value;
      if (key == 'enabled') item.enabled = value == true;
      if (key == 'main_axis_spacing' || key == 'cross_axis_spacing') {
        item.properties['item_gap'] = value;
      }
      if (key == 'parent_category_id') item.properties['category_id'] = value;
      if (key == 'source_id' && item.properties['source'] == 'category') {
        item.properties['category_id'] = value;
      }
      if (key == 'source_id' && item.properties['source'] == 'tag') {
        item.properties['tag_id'] = value;
      }
      if (key == 'show_all_categories') {
        item.properties['limit'] = value == true ? 100 : 8;
        item.properties['fixed_grid_view_count'] = item.properties['limit'];
      }
    });
    widget.onChanged();
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Card(
      elevation: 0,
      color: _designerSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: const BorderSide(color: _designerBorder)),
      child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _designerPurple)),
        const SizedBox(height: 10),
        ...children,
      ])),
    ),
  );

  Widget _slider(String label, String key, {double min = 0, double max = 300}) {
    final raw = (item.properties[key] as num?)?.toDouble() ?? min;
    final value = raw.clamp(min, max).toDouble();
    final decimals = (min < 0 || max <= 2.5) ? 2 : 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label)),
          Text(key == 'width'
              ? '${(value * 100).round()}%'
              : value.toStringAsFixed(decimals),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        Slider(
          value: value,
          min: min,
          max: max,
          // Pixel dimensions, spacing and elevation are integer-valued in the
          // WordPress schema. Prevent fractional values that PHP sanitizes
          // (for example card_depth 13.30 -> 13) before Publish verification.
          divisions: decimals == 0 ? (max - min).round().clamp(1, 1000) : null,
          activeColor: _designerPurple,
          onChanged: (next) => _change(key, decimals == 0 ? next.roundToDouble() : next),
        ),
      ]),
    );
  }

  Widget _switch(String label, String key) => SwitchListTile(
    contentPadding: EdgeInsets.zero, title: Text(label), activeColor: _designerPurple,
    value: key == 'enabled' ? item.enabled : item.properties[key] == true,
    onChanged: (value) {
      if (key == 'enabled') {
        setState(() {
          item.enabled = value;
          item.properties['visible'] = value;
        });
        widget.onChanged();
      } else {
        _change(key, value);
      }
    },
  );

  Widget _childrenPanel() {
    final children = (item.properties['children'] is List
            ? List<dynamic>.from(item.properties['children'] as List)
            : <dynamic>[])
        .where((value) {
          if (value is! Map) return false;
          final type = (value['type'] ?? 'image').toString().toLowerCase();
          return type == 'image' || type == 'video';
        })
        .toList();

    return _section('Children', [
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('designer-add-child-image'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              final source = (media['source_url'] ?? '').toString().trim();
              if (source.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('The selected media has no usable image URL.')),
                );
                return;
              }
              final updated = List<dynamic>.from(item.properties['children'] is List
                  ? item.properties['children'] as List
                  : const <dynamic>[]);
              final mime = (media['mime_type'] ?? 'image/jpeg').toString();
              updated.removeWhere((value) => value is! Map ||
                  !['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase()));
              updated.add(<String, dynamic>{
                'type': mime.startsWith('video/') ? 'video' : 'image',
                'attachment_id': media['id'],
                'image_url': mime.startsWith('video/') ? '' : source,
                'video_url': mime.startsWith('video/') ? source : '',
                'source_url': source,
                'mime_type': mime,
                'title': '',
                'alt_text': (media['alt_text'] ?? '').toString(),
                'active': true,
              });
              _change('children', updated);
            } catch (error) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not open WordPress Media Library: ' + _friendlyDesignerError(error))),
                );
              }
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
          icon: _addingChild
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add_photo_alternate_outlined),
          label: Text(_addingChild ? 'Opening Media Library…' : 'Add image from Media Library'),
        ),
      ),
      const SizedBox(height: 12),
      if (children.isEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          decoration: BoxDecoration(
            color: _designerField,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _designerBorder),
          ),
          child: const Column(children: [
            Icon(Icons.photo_library_outlined, size: 34, color: _designerMuted),
            SizedBox(height: 8),
            Text('No images added yet', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('Add images from your WordPress Media Library.', textAlign: TextAlign.center,
                style: TextStyle(color: _designerMuted, fontSize: 12)),
          ]),
        )
      else
        ...children.asMap().entries.map((entry) {
          final child = Map<String, dynamic>.from(entry.value as Map);
          final type = (child['type'] ?? 'image').toString().toLowerCase();
          final src = (child['image_url'] ?? child['video_url'] ?? child['source_url'] ?? '').toString();
          final customTitle = (child['title'] ?? '').toString().trim();
          return Card(
            key: ValueKey('designer-child-${item.id}-${entry.key}'),
            color: _designerField,
            elevation: 0,
            child: ListTile(
              onTap: () => _editChild(entry.key),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 58, height: 58,
                  child: src.isEmpty
                      ? const ColoredBox(color: _designerBorder, child: Icon(Icons.image_outlined))
                      : Image.network(src, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerBorder,
                              child: Icon(Icons.broken_image_outlined))),
                ),
              ),
              title: Text(customTitle.isEmpty ? 'Image ${entry.key + 1}' : customTitle,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(type == 'video' ? 'VIDEO' : 'IMAGE'),
              trailing: IconButton(
                tooltip: 'Delete image',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () {
                  final updated = List<dynamic>.from(item.properties['children'] as List? ?? const <dynamic>[]);
                  final matching = updated.where((value) => value is Map &&
                      ['image', 'video'].contains((value['type'] ?? 'image').toString().toLowerCase())).toList();
                  if (entry.key < matching.length) {
                    final target = matching[entry.key];
                    updated.remove(target);
                    _change('children', updated);
                  }
                },
              ),
            ),
          );
        }),
      if (children.length > 1) ...[
        const SizedBox(height: 10),
        const Text('Reorder images', style: TextStyle(fontWeight: FontWeight.w800)),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          onReorder: (oldIndex, newIndex) {
            final updated = children.map((value) => Map<String, dynamic>.from(value as Map)).toList();
            if (newIndex > oldIndex) newIndex--;
            final moved = updated.removeAt(oldIndex);
            updated.insert(newIndex, moved);
            _change('children', updated);
          },
          children: children.asMap().entries.map((entry) => ListTile(
            key: ValueKey('child-order-${item.id}-${entry.key}'),
            leading: const Icon(Icons.drag_handle),
            title: Text((entry.value is Map && (entry.value as Map)['title']?.toString().trim().isNotEmpty == true)
                ? (entry.value as Map)['title'].toString()
                : 'Image ${entry.key + 1}'),
          )).toList(),
        ),
      ],
    ]);
  }

  Widget _titlePanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Title', [
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Title'),
          onChanged: (value) { item.title = value; widget.onChanged(); setState(() {}); },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Description'),
          onChanged: (value) => _change('description', value),
        ),
        _switch('Show Title', 'show_title'),
        const SizedBox(height: 8),
        const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
            ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
            ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
          ],
          selected: {['left', 'center', 'right'].contains((item.properties['title_text_align'] ?? 'left').toString()) ? (item.properties['title_text_align'] ?? 'left').toString() : 'left'},
          onSelectionChanged: (selection) => _change('title_text_align', selection.first),
        ),
        const SizedBox(height: 10),
        _slider('Title to Content Gap', 'title_bottom_spacing', min: 0, max: 60),
        _switch('Countdown Time', 'countdown_enabled'),
        if (item.properties['countdown_enabled'] == true) ...[
          _CountdownDateTimeSettings(
            initialValue: (item.properties['countdown_time'] ?? '').toString(),
            onChanged: (value) => _change('countdown_time', value),
          ),
          _slider('Countdown Size', 'countdown_size', min: 10, max: 40),
          const Text('Title + Countdown Layout', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
              ButtonSegment(value: 'center', label: Text('Centre'), icon: Icon(Icons.format_align_center)),
              ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ButtonSegment(value: 'stack', label: Text('Stack'), icon: Icon(Icons.view_agenda_outlined)),
            ],
            selected: {(item.properties['title_countdown_layout'] ?? 'left').toString()},
            onSelectionChanged: (selection) => _change('title_countdown_layout', selection.first),
          ),
          const Text('Countdown Position (Stack mode)', style: TextStyle(fontWeight: FontWeight.w700)),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'left', label: Text('Left')),
              ButtonSegment(value: 'center', label: Text('Centre')),
              ButtonSegment(value: 'right', label: Text('Right')),
            ],
            selected: {['left', 'center', 'right'].contains((item.properties['countdown_alignment'] ?? 'left').toString()) ? (item.properties['countdown_alignment'] ?? 'left').toString() : 'left'},
            onSelectionChanged: (selection) => _change('countdown_alignment', selection.first),
          ),
          _colorChoice('Countdown Box Colour', 'countdown_background_color', const ['#51408F', '#202033', '#16734A', '#B23B32', '#1B6CA8', '#FFFFFF']),
          _colorChoice('Countdown Number Colour', 'countdown_text_color', const ['#FFFFFF', '#202033', '#51408F', '#16734A', '#B23B32', '#1B6CA8']),
          _colorChoice('Countdown Label Colour', 'countdown_label_color', const ['#EDE7F8', '#FFFFFF', '#202033', '#51408F', '#FFF0E6', '#E8F6F0']),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hide component when countdown ends'),
            value: item.properties['countdown_auto_hide'] != false,
            onChanged: (value) => _change('countdown_auto_hide', value),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _openTextStyle,
          icon: const Icon(Icons.text_format_rounded),
          label: const Text('Title Text Style'),
        ),
      ]),
    ],
  );

  Widget _openColorPanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Color', [
        _colorChoice('Background Color', 'background_color', const ['#FFFFFF', '#F7F7FA', '#F1ECFF', '#E8F6F0', '#FFF0E6', '#202033']),
        _colorChoice('Title Color', 'title_color', const ['#24212B', '#51408F', '#FFFFFF', '#B23B32', '#16734A']),
        _colorChoice('Text Color', 'text_color', const ['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A']),
      ]),
    ],
  );

  Widget _backgroundImageSettings() {
    final imageUrl = (item.properties['background_image_url'] ?? '').toString();
    final alignment = (item.properties['background_image_alignment'] ?? 'center').toString();
    final fit = (item.properties['background_image_fit'] ?? 'cover').toString();
    final screenWidth = MediaQuery.of(context).size.width;
    final marginWidth = ((item.properties['margin_left'] as num?)?.toDouble() ?? 0) + ((item.properties['margin_right'] as num?)?.toDouble() ?? 0);
    final paddingWidth = ((item.properties['padding_left'] as num?)?.toDouble() ?? 12) + ((item.properties['padding_right'] as num?)?.toDouble() ?? 12);
    final availableWidth = (screenWidth - marginWidth - paddingWidth).clamp(80, screenWidth);
    final widthFactor = ((item.properties['width'] as num?)?.toDouble() ?? 1).clamp(.2, 1.0);
    final maxExtent = (item.properties['max_cross_axis_extent'] as num?)?.toDouble();
    final cardWidth = (availableWidth * widthFactor).clamp(80, maxExtent ?? availableWidth).toDouble();
    final cardHeight = ((item.properties['height'] ?? item.properties['height_px']) as num?)?.toDouble() ?? 180;
    final recommendedWidth = (cardWidth * 2).round();
    final recommendedHeight = (cardHeight * 2).round();
    return _section('Background Image / GIF', [
      const Text(
        'Set an image or animated GIF behind this component. Child cards remain in front.',
        style: TextStyle(color: _designerMuted, fontSize: 12),
      ),
      const SizedBox(height: 8),
      if (imageUrl.isNotEmpty)
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(imageUrl, height: 110, width: double.infinity,
            fit: _designerBackgroundFit(fit),
            alignment: _designerBackgroundAlignment(alignment),
            errorBuilder: (_, __, ___) => const SizedBox(height: 80,
              child: Center(child: Icon(Icons.broken_image_outlined)))),
        ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          icon: const Icon(Icons.wallpaper_outlined),
          label: Text(imageUrl.isEmpty ? 'Choose Background' : 'Change Background'),
          onPressed: _addingChild ? null : () async {
            setState(() => _addingChild = true);
            try {
              final media = await widget.onChooseMedia();
              if (!mounted || media == null) return;
              _change('background_image_url', media['source_url'] ?? '');
              _change('background_image_mime_type', media['mime_type'] ?? 'image/jpeg');
            } finally {
              if (mounted) setState(() => _addingChild = false);
            }
          },
        )),
        if (imageUrl.isNotEmpty) ...[
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Remove background image',
            onPressed: () {
              _change('background_image_url', '');
              _change('background_image_mime_type', '');
            },
            icon: const Icon(Icons.delete_outline, color: Colors.red),
          ),
        ],
      ]),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: const ['top_left','top_center','top_right','center_left','center','center_right','bottom_left','bottom_center','bottom_right'].contains(alignment) ? alignment : 'center',
        decoration: const InputDecoration(labelText: 'Background Image Position'),
        items: const [
          DropdownMenuItem(value: 'top_left', child: Text('Top left')),
          DropdownMenuItem(value: 'top_center', child: Text('Top center')),
          DropdownMenuItem(value: 'top_right', child: Text('Top right')),
          DropdownMenuItem(value: 'center_left', child: Text('Center left')),
          DropdownMenuItem(value: 'center', child: Text('Center')),
          DropdownMenuItem(value: 'center_right', child: Text('Center right')),
          DropdownMenuItem(value: 'bottom_left', child: Text('Bottom left')),
          DropdownMenuItem(value: 'bottom_center', child: Text('Bottom center')),
          DropdownMenuItem(value: 'bottom_right', child: Text('Bottom right')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_alignment', value); },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: const ['cover','contain','fill','fit_width','fit_height'].contains(fit) ? fit : 'cover',
        decoration: const InputDecoration(labelText: 'Background Image Fit'),
        items: const [
          DropdownMenuItem(value: 'cover', child: Text('Cover (fill area)')),
          DropdownMenuItem(value: 'contain', child: Text('Contain (show full image)')),
          DropdownMenuItem(value: 'fill', child: Text('Stretch to fit')),
          DropdownMenuItem(value: 'fit_width', child: Text('Fit width')),
          DropdownMenuItem(value: 'fit_height', child: Text('Fit height')),
        ],
        onChanged: (value) { if (value != null) _change('background_image_fit', value); },
      ),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: _designerField, borderRadius: BorderRadius.circular(10), border: Border.all(color: _designerBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Auto image size suggestion', style: TextStyle(fontWeight: FontWeight.w700, color: _designerPurple)),
          const SizedBox(height: 4),
          Text('Estimated card size: ' + cardWidth.round().toString() + ' × ' + cardHeight.round().toString() + ' logical px.'),
          Text('Recommended upload: ' + recommendedWidth.toString() + ' × ' + recommendedHeight.toString() + ' px (2× resolution).'),
          const Text('Keep the same aspect ratio to reduce cropping.', style: TextStyle(color: _designerMuted, fontSize: 11)),
        ]),
      ),
    ]);
  }

  Widget _settingsPanel(List<String> layouts) => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      _section('Settings', [
        _switch('Component Status', 'enabled'),
        DropdownButtonFormField<String>(
          initialValue: layouts.contains(item.layout) ? item.layout : layouts.first,
          decoration: const InputDecoration(labelText: 'Layout'),
          items: layouts.map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              item.layout = value;
              final prefix = item.type.toLowerCase();
              final suffix = value.toLowerCase().replaceFirst('${prefix} ', '').replaceAll(' ', '_');
              if (item.type == 'More' && value == 'Ads Sliders') {
                item.properties['designer_component_type'] = 'ads_slider';
                item.properties['layout_variant'] = 'slider';
              } else {
                item.properties['designer_component_type'] = '${prefix}_${suffix}';
                item.properties['layout_variant'] = suffix;
              }
              if (item.type == 'Product') {
                if (suffix == 'details') {
                  item.properties['product_detail_component'] = true;
                } else {
                  item.properties.remove('product_detail_component');
                }
              }
              if (item.type == 'Banner') item.properties['type'] = item.properties['designer_component_type'];
              if (item.type == 'Category') item.properties['category_layout'] = suffix;
            });
            widget.onChanged();
          },
        ),
        if (item.type == 'Category') ...[
          _switch('Show All Categories', 'show_all_categories'),
          TextFormField(
            initialValue: (item.properties['parent_category_id'] ?? 0).toString(),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Parent Category ID (0 = all)'),
            onChanged: (value) => _change('parent_category_id', int.tryParse(value) ?? 0),
          ),
        ],
        if (item.type == 'More' && item.properties['designer_component_type'] == 'ads_slider') ...[
          _section('Ads Sliders · Campaign source', [
            _switch('Ads component ON / OFF', 'ads_enabled'),
            const Text('Only published, scheduled and product-eligible campaigns are shown.', style: TextStyle(fontSize: 12, color: _designerMuted)),
            _switch('Use all active campaigns', 'use_all_campaigns'),
            if (item.properties['use_all_campaigns'] != true)
              TextFormField(initialValue: ((item.properties['campaign_ids'] as List?) ?? const []).join(','),
                decoration: const InputDecoration(labelText: 'Campaign IDs (comma separated)', helperText: 'Enter selected WordPress campaign IDs'),
                keyboardType: TextInputType.number,
                onChanged: (value) => _change('campaign_ids', value.split(',').map((part) => int.tryParse(part.trim())).whereType<int>().where((id) => id > 0).toList())),
            _switch('Show Trending Items with ads', 'show_trending_items'),
            DropdownButtonFormField<String>(initialValue: const ['best_selling','new_arrivals','featured','sale'].contains(item.properties['trending_source']) ? item.properties['trending_source'] : 'best_selling',
              decoration: const InputDecoration(labelText: 'Trending product source'),
              items: const [DropdownMenuItem(value:'best_selling',child:Text('Best Selling')),DropdownMenuItem(value:'new_arrivals',child:Text('New Arrivals')),DropdownMenuItem(value:'featured',child:Text('Featured')),DropdownMenuItem(value:'sale',child:Text('On Sale'))],
              onChanged:(value){if(value!=null)_change('trending_source',value);}),
            _slider('Trending product count', 'trending_limit', min: 1, max: 12),
            _switch('Automatic slide', 'promo_autoplay'),
            _switch('Use Promo campaign auto-slide speed', 'use_campaign_speed'),
            _slider('App slide interval (ms)', 'promo_interval_ms', min: 1800, max: 9000),
            _switch('Show navigation arrows', 'show_arrows'),
            _switch('Show slide dots', 'show_dots'),
            DropdownButtonFormField<String>(
              initialValue: const ['contain','cover'].contains(item.properties['promo_image_fit']) ? item.properties['promo_image_fit'] : 'contain',
              decoration: const InputDecoration(labelText: 'Product image fit'),
              items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full product image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill image area'))],
              onChanged: (value) { if (value != null) _change('promo_image_fit', value); },
            ),
            _switch('Show campaign heading', 'show_campaign_heading'),
            _colorChoice('Campaign Heading Colour', 'campaign_heading_color', const ['#51408F','#202033','#16734A','#B23B32','#FFFFFF']),
            _switch('Show product image', 'show_product_image'),
            _switch('Show AD badge', 'show_ad_badge'),
            _switch('Show product title', 'show_product_title'),
            _switch('Show product price', 'show_product_price'),
            _switch('Show discount', 'show_discount'),
            _switch('Show original price', 'show_original_price'),
            _switch('Include random product picks', 'include_random_products'),
            if (item.properties['include_random_products'] == true)
              _slider('Random product count', 'random_product_count', min: 1, max: 12),
          ]),
        ],
        if (item.type == 'Product') ...[
          if (item.layout.toLowerCase().contains('gallery')) ...[
            _section('Product Gallery Settings', [
              _switch('Show image gallery', 'show_gallery'),
              _switch('Automatic image slider', 'gallery_autoplay'),
              if (item.properties['gallery_autoplay'] == true)
                _slider('Image slider interval (seconds)', 'gallery_interval_seconds', min: 1, max: 15),
              _slider('Gallery image height', 'gallery_height', min: 180, max: 700),
              DropdownButtonFormField<String>(
                initialValue: ['contain', 'cover'].contains((item.properties['gallery_fit'] ?? 'contain').toString()) ? (item.properties['gallery_fit'] ?? 'contain').toString() : 'contain',
                decoration: const InputDecoration(labelText: 'Gallery image fit'),
                items: const [DropdownMenuItem(value: 'contain', child: Text('Contain · full image')), DropdownMenuItem(value: 'cover', child: Text('Cover · fill area'))],
                onChanged: (value) { if (value != null) _change('gallery_fit', value); },
              ),
              _switch('Show image dots', 'show_dots'),
              _switch('Show image number', 'show_image_count'),
              _switch('Allow full-screen zoom', 'allow_zoom'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('details')) ...[
            _section('Product Title & Price', [
              _switch('Show product title', 'show_title'),
              _slider('Title font size', 'title_font_size', min: 14, max: 42),
              _switch('Show price', 'show_price'),
              _switch('Show sale price', 'show_sale_price'),
              _switch('Show regular price', 'show_regular_price'),
              _switch('Show discount percentage', 'show_discount'),
              _slider('Price font size', 'price_font_size', min: 16, max: 40),
            ]),
            _section('Product Actions', [
              _switch('Show Wishlist', 'show_wishlist'),
              _switch('Show Share', 'show_share'),
              _switch('Show Add to Cart', 'show_add_to_cart'),
              _switch('Show Buy Now', 'show_buy_now'),
            ]),
          ],
          if (item.layout.toLowerCase().contains('description')) ...[
            _section('Description Settings', [
              _switch('Show description', 'show_description'),
              _slider('Description text size', 'description_font_size', min: 10, max: 28),
              _slider('Characters before Read more', 'description_max_chars', min: 20, max: 500),
              _switch('Show images inside description', 'show_description_images'),
              TextFormField(initialValue: (item.properties['read_more_label'] ?? 'Read more').toString(), decoration: const InputDecoration(labelText: 'Read more button label'), onChanged: (value) => _change('read_more_label', value)),
              TextFormField(initialValue: (item.properties['read_less_label'] ?? 'Read less').toString(), decoration: const InputDecoration(labelText: 'Read less button label'), onChanged: (value) => _change('read_less_label', value)),
            ]),
          ],
          if (item.layout.toLowerCase().contains('attributes')) ...[
            _section('Product Information Fields', [
              _switch('Show SKU', 'show_sku'),
              _switch('Show Category', 'show_category'),
              _switch('Show Vendor', 'show_vendor'),
              _switch('Show GST / Tax', 'show_gst'),
              _switch('Show Weight', 'show_weight'),
              _switch('Show Stock status and quantity', 'show_stock'),
              _switch('Show product attributes', 'show_attributes'),
            ]),
          ],
          if (!item.layout.toLowerCase().contains('gallery') &&
              !item.layout.toLowerCase().contains('details') &&
              !item.layout.toLowerCase().contains('description') &&
              !item.layout.toLowerCase().contains('attributes')) ...[
            _section('Home Product Card Settings', [
              _switch('Show product image', 'show_product_image'),
              _slider('Product image height', 'product_image_height', min: 72, max: 360),
              _switch('Show product title', 'show_product_title'),
              _switch('Show product price', 'show_product_price'),
              _switch('Show discount percentage', 'show_product_discount'),
              _switch('Show Wishlist button', 'show_wishlist'),
              _switch('Show Share button', 'show_share'),
              _switch('Show Add to Cart button', 'show_add_to_cart'),
            ]),
            DropdownButtonFormField<String>(
              initialValue: (item.properties['source'] ?? 'latest').toString() == 'on_sale'
                  ? 'sale'
                  : (item.properties['source'] ?? 'latest').toString(),
              decoration: const InputDecoration(labelText: 'Product source'),
              items: const [
                DropdownMenuItem(value: 'latest', child: Text('Latest')),
                DropdownMenuItem(value: 'new_arrival', child: Text('New Arrival')),
                DropdownMenuItem(value: 'featured', child: Text('Featured')),
                DropdownMenuItem(value: 'category', child: Text('Category')),
                DropdownMenuItem(value: 'tag', child: Text('Product Tag')),
                DropdownMenuItem(value: 'sale', child: Text('On Sale')),
                DropdownMenuItem(value: 'wishlist', child: Text('Wishlist')),
                DropdownMenuItem(value: 'best_selling', child: Text('Best Selling')),
                DropdownMenuItem(value: 'top_rated', child: Text('Top Rated')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() { item.properties['source'] = value; item.properties['source_id'] = 0; });
                widget.onChanged();
              },
            ),
            if (['category','tag'].contains(item.properties['source']))
              TextFormField(initialValue: (item.properties['source_id'] ?? 0).toString(), keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: '${item.properties['source'] == 'tag' ? 'Tag' : 'Category'} ID'),
                onChanged: (value) => _change('source_id', int.tryParse(value) ?? 0)),
          ],
        ],
      ]),
      _childrenPanel(),
      if (item.layout.toLowerCase().contains('grid') ||
          item.layout.toLowerCase().contains('slider') ||
          item.layout.toLowerCase().contains('scroll'))
        _backgroundImageSettings(),
    ],
  );

  Widget _stylePanel() {
    if (item.type != 'Banner') {
      return ListView(padding: const EdgeInsets.all(14), children: [
        _section('Style', [
          if (item.type == 'More') ...[
            DropdownButtonFormField<String>(
              initialValue: const ['premium','minimal','compact','custom'].contains(item.properties['ads_style']) ? item.properties['ads_style'] : 'premium',
              decoration: const InputDecoration(labelText: 'Ads Card Style'),
              items: const [
                DropdownMenuItem(value: 'premium', child: Text('Premium · soft elevation')),
                DropdownMenuItem(value: 'minimal', child: Text('Minimal · clean flat')),
                DropdownMenuItem(value: 'compact', child: Text('Compact · tight spacing')),
                DropdownMenuItem(value: 'custom', child: Text('Custom · use my values')),
              ],
              onChanged: (value) { if (value != null) _change('ads_style', value); },
            ),
            _slider('Product title font size', 'product_title_font_size', min: 10, max: 24),
            _slider('Product price font size', 'price_font_size', min: 10, max: 26),
            _colorChoice('Promo Card Background', 'promo_card_background', const ['#FFFFFF','#F7F7FA','#F1ECFF','#202033']),
            _colorChoice('AD Badge Background', 'promo_badge_background', const ['#51408F','#16734A','#B23B32','#202033']),
            _colorChoice('AD Badge Text', 'promo_badge_text', const ['#FFFFFF','#202033']),
            _colorChoice('Promo Price Color', 'promo_price_color', const ['#16734A','#51408F','#202033','#B23B32']),
            _colorChoice('Product Title Colour', 'product_title_color', const ['#24212B','#51408F','#FFFFFF','#16734A','#B23B32']),
            _colorChoice('Image Area Background', 'image_background_color', const ['#F5F3F8','#FFFFFF','#EDEAF2','#202033']),
            TextFormField(initialValue: (item.properties['ad_label'] ?? 'Ad').toString(), decoration: const InputDecoration(labelText: 'Ad label'), onChanged: (value) => _change('ad_label', value)),
          ],
          _switch('Italic', 'italic'),
          _slider('Font Size', 'title_font_size', min: 8, max: 72),
          _slider('Letter Spacing', 'letter_spacing', min: 0, max: 20),
          _slider('Word Spacing', 'word_spacing', min: 0, max: 30),
          OutlinedButton.icon(onPressed: _openTextStyle, icon: const Icon(Icons.font_download_outlined), label: Text('Font Family: ${item.properties['font_family'] ?? 'Roboto'}')),
        ]),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(14), children: [
      _section('Banner Style', [
        _switch('Control', 'control'),
        _switch('Autoplay', 'autoplay'),
        if (item.properties['autoplay'] == true) _slider('Autoplay interval (seconds)', 'autoplay_seconds', min: 2, max: 15),
        _slider('View Fraction', 'view_fraction', min: .4, max: 1),
        _switch('Fade', 'fade'),
        _switch('Pause on touch', 'pause'),
        _switch('Dot', 'dots'),
        _switch('Arrow', 'arrows'),
      ]),
    ]);
  }

  Future<void> _showComponentJson() async {
    final json = const JsonEncoder.withIndent('  ').convert(item.toPublishedSection());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(children: [
                const Expanded(child: Text('Live Component JSON', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
                IconButton(
                  tooltip: 'Copy JSON',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    // Clipboard is supplied by Flutter services without a plugin.
                    Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(item.toPublishedSection())));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Component JSON copied')));
                  },
                ),
                IconButton(
                  tooltip: 'Close JSON preview',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SelectableText(json, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openTextStyle() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerTextStylePage(
        properties: Map<String, dynamic>.from(item.properties),
      )),
    );
    if (result != null) {
      setState(() => item.properties.addAll(result));
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final layouts = _GlowHitDesignerPageState._layoutTypes[item.type] ?? const <String>['Existing section'];
    return Theme(
      data: ThemeData(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple, brightness: Brightness.light, surface: _designerSurface),
        scaffoldBackgroundColor: _designerBackground,
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
        cardTheme: const CardThemeData(color: _designerSurface, surfaceTintColor: Colors.transparent),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _designerField,
          labelStyle: const TextStyle(color: _designerMuted),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _designerBorder)),
        ),
      ),
      child: DefaultTabController(
        length: 7,
        child: Scaffold(
          backgroundColor: _designerBackground,
          appBar: AppBar(
            title: Text(item.type, maxLines: 1, overflow: TextOverflow.ellipsis),
            titleSpacing: 12,
            actions: [
              IconButton(
                tooltip: 'View live component JSON',
                icon: const Icon(Icons.data_object_rounded),
                onPressed: _showComponentJson,
              ),
              IconButton(
                tooltip: 'Delete component',
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                onPressed: () async { await widget.onDelete(); if (context.mounted) Navigator.pop(context); },
              ),
              TextButton(
                onPressed: _savingNow ? null : () async {
                  final saved = await _saveOnce();
                  if (saved && context.mounted) Navigator.pop(context);
                },
                child: Text(_savingNow ? 'Saving…' : 'Done'),
              ),
            ],
          ),
          body: Column(children: [
            // Full-width editing canvas: render with the same viewport width as
            // Shopping Home. Avoid FittedBox(scaleDown), which shrank components
            // to their intrinsic width and left the preview surrounded by blank bars.
            Expanded(
              flex: 5,
              child: ColoredBox(
                color: _designerBackground,
                child: LayoutBuilder(
                  builder: (context, constraints) => SizedBox(
                    width: constraints.maxWidth,
                    child: ClipRect(child: widget.visualBuilder()),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: _designerPurple,
              unselectedLabelColor: _designerMuted,
              indicatorColor: _designerPurple,
              tabs: [
                Tab(text: 'Color'),
                Tab(text: 'Title'),
                Tab(text: 'Padding'),
                Tab(text: 'Margin'),
                Tab(text: 'Dimension'),
                Tab(text: 'Settings'),
                Tab(text: 'Style'),
              ],
            ),
            Expanded(
              flex: 6,
              child: TabBarView(children: [
                _openColorPanel(),
                _titlePanel(),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Padding', [
                    _slider('Top', 'padding_top'), _slider('Bottom', 'padding_bottom'),
                    _slider('Right', 'padding_right'), _slider('Left', 'padding_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Margin', [
                    _slider('Top', 'margin_top'), _slider('Bottom', 'margin_bottom'),
                    _slider('Right', 'margin_right'), _slider('Left', 'margin_left'),
                  ]),
                ]),
                ListView(padding: const EdgeInsets.all(14), children: [
                  _section('Dimension', [
                    _slider('Height', 'height', min: 40, max: 500),
                    _slider('Width', 'width', min: .05, max: 1),
                    if (item.properties['designer_component_type'] == 'ads_slider') ...[
                      const Divider(),
                      const Text('Ads Card Dimensions', style: TextStyle(fontWeight: FontWeight.w800)),
                      _slider('Horizontal card width (px)', 'promo_card_width', min: 260, max: 1200),
                      _slider('Horizontal card height (px)', 'promo_card_height', min: 112, max: 240),
                      _slider('Product image width (px)', 'promo_image_size', min: 72, max: 220),
                      _slider('Card inner horizontal padding', 'card_padding_horizontal', min: 0, max: 40),
                      _slider('Card inner vertical padding', 'card_padding_vertical', min: 0, max: 40),
                      _slider('Campaign card gap', 'cross_axis_spacing', min: 0, max: 32),
                    ],
                    _slider('Max Cross Axis Extent', 'max_cross_axis_extent', min: 80, max: 600),
                    _slider('Main Axis Spacing', 'main_axis_spacing', max: 60),
                    _slider('Cross Axis Spacing', 'cross_axis_spacing', max: 60),
                    _slider('Horizontal Side Gap', 'horizontal_spacing', max: 48),
                    _slider('Border Radius', 'border_radius', max: 60),
                    _switch('Horizontal', 'horizontal'),
                    _slider('Cross Axis Count', 'cross_axis_count', min: 1, max: 6),
                    _slider('Cross Aspect Ratio', 'cross_aspect_ratio', min: .4, max: 2.5),
                    _slider('Elevation', 'elevation', max: 20),
                    _slider('Fixed Grid View Count', 'fixed_grid_view_count', min: 1, max: 40),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: const ['stretch', 'left', 'center', 'right'].contains((item.properties['alignment'] ?? 'center').toString())
                          ? (item.properties['alignment'] ?? 'center').toString()
                          : 'center',
                      decoration: const InputDecoration(labelText: 'Section Alignment'),
                      items: const [
                        DropdownMenuItem(value: 'stretch', child: Text('Full Width / Stretch')),
                        DropdownMenuItem(value: 'left', child: Text('Left')),
                        DropdownMenuItem(value: 'center', child: Text('Center')),
                        DropdownMenuItem(value: 'right', child: Text('Right')),
                      ],
                      onChanged: (value) { if (value != null) _change('alignment', value); },
                    ),
                  ]),
                ]),
                _settingsPanel(layouts),
                _stylePanel(),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _editChild(int index) async {
    final rows = item.properties['children'] is List ? List<dynamic>.from(item.properties['children'] as List) : <dynamic>[];
    if (index < 0 || index >= rows.length || rows[index] is! Map) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => _DesignerChildEditPage(
        child: Map<String, dynamic>.from(rows[index] as Map),
        onChooseMedia: widget.onChooseMedia,
        pageConfig: Map<String, dynamic>.from(widget.pageConfig),
      )),
    );
    if (result == null) return;
    if (result['_delete'] == true) {
      rows.removeAt(index);
    } else {
      rows[index] = result;
    }
    _change('children', rows);
  }

  Future<void> _pickCustomColor(String key) async {
    final current = (item.properties[key] ?? '#FFFFFF').toString();
    final controller = TextEditingController(text: current);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Custom color'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'HEX color',
                hintText: '#RRGGBB or #AARRGGBB',
                prefixIcon: Icon(Icons.color_lens_outlined),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Enter any HEX color, including transparency with 8 digits.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Apply')),
        ],
      ),
    );
    controller.dispose();
    if (selected == null || !mounted) return;
    final normalized = selected.toUpperCase();
    if (!RegExp(r'^#(?:[0-9A-F]{6}|[0-9A-F]{8})
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectImage() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      setState(() {
        child['type'] = 'image';
        child['attachment_id'] = media['id'];
        child['image_url'] = url;
        child['video_url'] = '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? 'image/jpeg';
        child['alt_text'] = media['alt_text'] ?? '';
        // Media Library titles are metadata only. The user may enter a title
        // manually, but selecting/replacing an image always clears it.
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = (child['image_url'] ?? child['source_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: imageUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : Image.network(imageUrl, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerField,
                              child: Center(child: Icon(Icons.broken_image_outlined, size: 42)))),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectImage,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
).hasMatch(normalized)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use HEX format #RRGGBB or #AARRGGBB.')),
      );
      return;
    }
    _change(key, normalized);
  }

  Widget _colorChoice(String title, String key, List<String> choices) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: choices.map((hex) => InkWell(
        onTap: () => _change(key, hex),
        child: Container(width: 32, height: 32, decoration: BoxDecoration(
          color: Color(int.parse(hex.substring(1), radix: 16) | (hex.length == 9 ? 0 : 0xFF000000)),
          shape: BoxShape.circle,
          border: Border.all(color: item.properties[key] == hex ? _designerPurple : Colors.grey.shade400, width: item.properties[key] == hex ? 3 : 1),
        )),
      )).toList()),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _pickCustomColor(key),
          icon: const Icon(Icons.colorize_rounded, size: 18),
          label: const Text('Choose custom color'),
        ),
      ),
    ]),
  );
}

class _DesignerTextStylePage extends StatefulWidget {
  const _DesignerTextStylePage({required this.properties});
  final Map<String, dynamic> properties;

  @override
  State<_DesignerTextStylePage> createState() => _DesignerTextStylePageState();
}

class _DesignerTextStylePageState extends State<_DesignerTextStylePage> {
  late Map<String, dynamic> values;

  static const _textColors = <String>['#24212B', '#FFFFFF', '#7650B8', '#B23B32', '#16734A', '#1B6CA8'];
  static const _backgroundColors = <String>['#FFFFFF', '#F1EFF5', '#202033', '#FFF0E6', '#E8F6F0', '#00000000'];

  @override
  void initState() {
    super.initState();
    values = Map<String, dynamic>.from(widget.properties);
  }

  Color _color(String hex) {
    final raw = hex.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16) ?? 0xFF24212B;
    if (raw.length == 8) return Color(parsed);
    return Color(0xFF000000 | parsed);
  }

  void _set(String key, dynamic value) => setState(() => values[key] = value);

  Widget _swatches(String title, String key, List<String> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: colors.map((hex) => InkWell(
          onTap: () => _set(key, hex),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: _color(hex),
              shape: BoxShape.circle,
              border: Border.all(color: values[key] == hex ? _designerPurple : _designerBorder, width: values[key] == hex ? 3 : 1),
            ),
          ),
        )).toList()),
      ]),
    );
  }

  Widget _slider(String label, String key, {double min = 0, double max = 60, double fallback = 0}) {
    final value = ((values[key] as num?)?.toDouble() ?? fallback).clamp(min, max);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(children: [
        Row(children: [Expanded(child: Text(label)), Text(value.toStringAsFixed(1))]),
        Slider(
          value: value, min: min, max: max, activeColor: _designerPurple,
          onChanged: (next) => _set(key, next),
        ),
      ]),
    );
  }

  Future<void> _searchFont() async {
    const fonts = <String>[
      'Roboto', 'ABeeZee', 'Abel', 'Abhaya Libre', 'Aboreto', 'Abril Fatface',
      'Abyssinica SIL', 'Afacad', 'Alegreya', 'Anton', 'Archivo', 'Barlow',
      'Bebas Neue', 'Bitter', 'Cabin', 'Cairo', 'Comfortaa', 'DM Sans',
      'Dancing Script', 'Exo 2', 'Fira Sans', 'Georgia', 'Inter', 'Lato',
      'Merriweather', 'Montserrat', 'Nunito', 'Open Sans', 'Oswald',
      'Playfair Display', 'Poppins', 'Raleway', 'Roboto Condensed', 'Ubuntu'
    ];
    final controller = TextEditingController();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _designerSurface,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final query = controller.text.toLowerCase();
        final filtered = fonts.where((font) => font.toLowerCase().contains(query)).toList();
        return SafeArea(child: SizedBox(
          height: MediaQuery.of(ctx).size.height * .84,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: controller,
                onChanged: (_) => refresh(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search Font'),
              ),
            ),
            Expanded(child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => ListTile(
                title: Text('Almost before we knew it', style: TextStyle(fontFamily: filtered[index], fontSize: 19)),
                subtitle: Text(filtered[index]),
                onTap: () => Navigator.pop(ctx, filtered[index]),
              ),
            )),
          ]),
        ));
      }),
    );
    controller.dispose();
    if (selected != null) _set('font_family', selected);
  }

  @override
  Widget build(BuildContext context) {
    final textColor = _color((values['title_color'] ?? '#24212B').toString());
    final background = _color((values['title_background_color'] ?? '#00000000').toString());
    final fontSize = (values['title_font_size'] as num?)?.toDouble() ?? 24;
    return Theme(
      data: ThemeData.light().copyWith(
        scaffoldBackgroundColor: _designerBackground,
        colorScheme: ColorScheme.fromSeed(seedColor: _designerPurple),
        appBarTheme: const AppBarTheme(backgroundColor: _designerSurface, foregroundColor: _designerText),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Text Style'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, values), child: const Text('DONE')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 170),
              alignment: Alignment.center,
              color: background,
              child: Text(
                'Sample Text',
                textAlign: TextAlign.center,
                style: _designerFontStyle(
                  (values['font_family'] ?? 'Roboto').toString(),
                  TextStyle(
                  color: textColor,
                  backgroundColor: background,
                  fontSize: fontSize,
                  fontWeight: (values['title_font_weight'] ?? 'normal') == 'bold' ? FontWeight.bold
                      : (values['title_font_weight'] ?? 'normal') == 'medium' ? FontWeight.w500 : FontWeight.normal,
                  fontStyle: values['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  fontFamily: (values['font_family'] ?? 'Roboto').toString(),
                  letterSpacing: (values['letter_spacing'] as num?)?.toDouble() ?? 0,
                  wordSpacing: (values['word_spacing'] as num?)?.toDouble() ?? 0,
                )),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Title alignment', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left)),
                ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center)),
                ButtonSegment(value: 'right', label: Text('Right'), icon: Icon(Icons.format_align_right)),
              ],
              selected: {['left', 'center', 'right'].contains((values['title_text_align'] ?? 'left').toString()) ? (values['title_text_align'] ?? 'left').toString() : 'left'},
              onSelectionChanged: (selection) => _set('title_text_align', selection.first),
            ),
            const SizedBox(height: 16),
            _swatches('Color', 'title_color', _textColors),
            _swatches('Background Color', 'title_background_color', _backgroundColors),
            DropdownButtonFormField<String>(
              initialValue: (values['title_font_weight'] ?? 'normal').toString(),
              decoration: const InputDecoration(labelText: 'Font weight'),
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('Normal')),
                DropdownMenuItem(value: 'medium', child: Text('Medium')),
                DropdownMenuItem(value: 'bold', child: Text('Bold')),
              ],
              onChanged: (value) { if (value != null) _set('title_font_weight', value); },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Italic'),
              value: values['italic'] == true,
              onChanged: (value) => _set('italic', value),
            ),
            _slider('Font Size', 'title_font_size', min: 8, max: 72, fallback: 24),
            _slider('Letter Spacing', 'letter_spacing', max: 20),
            _slider('Word Spacing', 'word_spacing', max: 30),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font Family'),
              subtitle: Text((values['font_family'] ?? 'Roboto').toString()),
              trailing: const Icon(Icons.chevron_right),
              onTap: _searchFont,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesignerChildEditPage extends StatefulWidget {
  const _DesignerChildEditPage({
    required this.child,
    required this.onChooseMedia,
    required this.pageConfig,
  });
  final Map<String, dynamic> child;
  final Future<Map<String, dynamic>?> Function() onChooseMedia;
  final Map<String, dynamic> pageConfig;

  @override
  State<_DesignerChildEditPage> createState() => _DesignerChildEditPageState();
}

class _DesignerChildEditPageState extends State<_DesignerChildEditPage> {
  late Map<String, dynamic> child;
  late final TextEditingController title;
  bool selectingImage = false;

  @override
  void initState() {
    super.initState();
    child = Map<String, dynamic>.from(widget.child);
    title = TextEditingController(text: (child['title'] ?? '').toString());
  }

  @override
  void dispose() { title.dispose(); super.dispose(); }

  Future<void> _selectImage() async {
    if (selectingImage) return;
    setState(() => selectingImage = true);
    try {
      final media = await widget.onChooseMedia();
      if (!mounted || media == null) return;
      final url = (media['source_url'] ?? '').toString().trim();
      if (url.isEmpty) return;
      setState(() {
        child['type'] = 'image';
        child['attachment_id'] = media['id'];
        child['image_url'] = url;
        child['video_url'] = '';
        child['source_url'] = url;
        child['mime_type'] = media['mime_type'] ?? 'image/jpeg';
        child['alt_text'] = media['alt_text'] ?? '';
        // Media Library titles are metadata only. The user may enter a title
        // manually, but selecting/replacing an image always clears it.
        child['title'] = '';
        title.clear();
      });
    } finally {
      if (mounted) setState(() => selectingImage = false);
    }
  }

  Future<void> _chooseLink() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose child destination', style: TextStyle(fontWeight: FontWeight.w800))),
          for (final entry in designerPageDestinations(widget.pageConfig))
            ListTile(
              leading: const Icon(Icons.radio_button_unchecked),
              title: Text(entry['title'].toString()),
              onTap: () => Navigator.pop(ctx, 'page:${entry['key']}'),
            ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined),
            title: const Text('Product by ID'),
            onTap: () => Navigator.pop(ctx, '__product_id__'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Remove link'),
            onTap: () => Navigator.pop(ctx, '__clear__'),
          ),
        ]),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == '__clear__') {
      setState(() {
        child.remove('link_type');
        child.remove('link_value');
      });
      return;
    }
    if (selected == '__product_id__') {
      final controller = TextEditingController();
      final id = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Product ID'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'WooCommerce product ID'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      controller.dispose();
      final productId = int.tryParse(id ?? '');
      if (productId == null || productId < 1) return;
      setState(() {
        child['link_type'] = 'in_app';
        child['link_value'] = 'product:$productId';
      });
      return;
    }
    setState(() {
      child['link_type'] = 'in_app';
      child['link_value'] = selected;
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = (child['image_url'] ?? child['source_url'] ?? '').toString();
    return Scaffold(
      backgroundColor: _designerBackground,
      appBar: AppBar(
        title: const Text('Child'),
        backgroundColor: _designerSurface,
        foregroundColor: _designerText,
        actions: [
          IconButton(
            tooltip: 'Delete child',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(context, <String, dynamic>{'_delete': true}),
          ),
          TextButton(onPressed: () {
            child['title'] = title.text.trim();
            Navigator.pop(context, child);
          }, child: const Text('SAVE')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: _designerSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _designerBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: imageUrl.isEmpty
                      ? const ColoredBox(color: _designerField,
                          child: Center(child: Icon(Icons.image_outlined, size: 42, color: _designerMuted)))
                      : Image.network(imageUrl, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: _designerField,
                              child: Center(child: Icon(Icons.broken_image_outlined, size: 42)))),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: selectingImage ? null : _selectImage,
                icon: selectingImage
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.photo_library_outlined),
                label: Text(selectingImage ? 'Opening Media Library…' : 'Choose image'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'Leave blank to show no title',
                ),
                onChanged: (value) => child['title'] = value,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _chooseLink,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  (child['link_value'] ?? '').toString().isEmpty
                      ? 'Add link destination'
                      : 'Link: ${child['link_value']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          tileColor: _designerSurface,
          title: const Text('Status'),
          value: child['active'] != false,
          onChanged: (value) => setState(() => child['active'] = value),
        ),
      ]),
    );
  }
}

class _DesignerReorderPage extends StatelessWidget {
  const _DesignerReorderPage({required this.components, required this.onReorder, required this.iconBuilder, required this.previewBuilder});
  final List<DesignerComponent> components;
  final Future<void> Function(int, int) onReorder;
  final Icon Function(String, {double size}) iconBuilder;
  final Widget Function(DesignerComponent, {bool compact}) previewBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _designerBackground,
    appBar: AppBar(title: const Text('Reorder Components')),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: components.length,
      onReorder: onReorder,
      itemBuilder: (context, index) {
        final component = components[index];
        return Card(
          key: ValueKey(component.id),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: iconBuilder(component.type, size: 30),
            title: Text(component.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: SizedBox(height: 65, child: previewBuilder(component, compact: true)),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        );
      },
    ),
  );
}
