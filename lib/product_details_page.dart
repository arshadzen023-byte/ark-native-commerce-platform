import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import 'designer_layout_contract.dart';
import 'ads_slider_component.dart';

const _brandPurple = Color(0xFF51408F);

class ProductDetailsPage extends StatefulWidget {
  const ProductDetailsPage({
    super.key,
    required this.product,
    required this.onAddToCart,
    required this.onBuyNow,
    required this.isWishlisted,
    required this.onWishlist,
    this.floatingActionButton,
    this.appBar,
    this.designerSections = const <Map<String, dynamic>>[],
    this.loadNativeProductData,
    this.onPromoProductTap,
    this.loadProductAdsFeed,
  });

  final Map<String, dynamic> product;
  final VoidCallback onAddToCart;
  final VoidCallback onBuyNow;
  final bool isWishlisted;
  final VoidCallback onWishlist;
  final Widget? floatingActionButton;
  final PreferredSizeWidget? appBar;
  final List<Map<String, dynamic>> designerSections;
  final Future<Map<String, dynamic>> Function(int productId)? loadNativeProductData;
  final ValueChanged<Map<String, dynamic>>? onPromoProductTap;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> componentConfig)? loadProductAdsFeed;

  @override
  State<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends State<ProductDetailsPage> {
  final PageController _galleryController = PageController();
  Timer? _galleryTimer;
  int _galleryIndex = 0;
  bool _descriptionExpanded = false;
  final Map<String, Future<Map<String, dynamic>>> _productAdsFeedFutures = <String, Future<Map<String, dynamic>>>{};

  late Map<String, dynamic> _productData;
  Map<String, dynamic> get product => _productData;
  List<Map<String, dynamic>> get images =>
      (product['images'] as List? ?? const []).whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e)).where((e) =>
            (e['src'] ?? e['thumbnail'] ?? '').toString().trim().isNotEmpty).toList();

  @override
  void initState() {
    super.initState();
    _productData = Map<String, dynamic>.from(widget.product);
    _startGallery();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_precacheGalleryImages());
    });
    if (widget.loadNativeProductData != null) unawaited(_loadNativeMetadata());
  }

  Future<void> _loadNativeMetadata() async {
    final loader = widget.loadNativeProductData;
    final productId = int.tryParse((widget.product['id'] ?? '').toString()) ?? 0;
    if (loader == null || productId < 1) return;
    try {
      final metadata = await loader(productId);
      if (!mounted || metadata.isEmpty) return;
      setState(() => _productData = <String, dynamic>{..._productData, ...metadata});
    } catch (_) {
      // WooCommerce Store API data remains the graceful fallback.
    }
  }

  @override
  void didUpdateWidget(covariant ProductDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.product['id'] != widget.product['id'] ||
        oldWidget.designerSections != widget.designerSections) {
      _productAdsFeedFutures.clear();
      _galleryTimer?.cancel();
      _galleryIndex = 0;
      _descriptionExpanded = false;
      _startGallery();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_precacheGalleryImages());
      });
      if (oldWidget.product['id'] != widget.product['id'] && widget.loadNativeProductData != null) {
        _productData = Map<String, dynamic>.from(widget.product);
        unawaited(_loadNativeMetadata());
      }
    }
  }

  @override
  void dispose() {
    _galleryTimer?.cancel();
    _galleryController.dispose();
    super.dispose();
  }

  Future<void> _precacheGalleryImages() async {
    if (!mounted || images.isEmpty) return;
    final targetWidth = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(480, 1200)
        .toInt();
    // Warm a bounded set of gallery images in parallel and decode them at
    // phone-viewport size to avoid retaining huge original bitmaps.
    final providers = images.take(6).map((image) {
      final url = _imageSource(image, targetWidth: 900);
      return ResizeImage(NetworkImage(url), width: targetWidth);
    });
    await Future.wait(providers.map((provider) async {
      try {
        await precacheImage(provider, context);
      } catch (_) {
        // One unavailable image must not block the rest of the gallery.
      }
    }));
  }

  void _startGallery() {
    final config = _sectionConfig('product_gallery');
    final autoSlide = config['gallery_autoplay'] ?? config['auto_slide'];
    if (images.length < 2 || autoSlide == false) return;
    final milliseconds = config['auto_slide_interval_ms'] as num?;
    final configuredSeconds = config['gallery_interval_seconds'] as num?;
    final seconds = (configuredSeconds?.toDouble() ?? (milliseconds != null ? milliseconds.toDouble() / 1000 : 3.0)).clamp(1, 15);
    _galleryTimer = Timer.periodic(Duration(milliseconds: (seconds * 1000).round()), (_) {
      if (!mounted || !_galleryController.hasClients || images.isEmpty) return;
      final next = (_galleryIndex + 1) % images.length;
      _galleryController.animateToPage(next, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);
    });
  }

  String _sectionRole(Map<String, dynamic> section) {
    final nested = section['properties'] is Map
        ? Map<String, dynamic>.from(section['properties'] as Map)
        : <String, dynamic>{};
    final role = (section['designer_component_type'] ?? section['type'] ??
        nested['designer_component_type'] ?? nested['type'] ?? '').toString().toLowerCase();
    if (role == 'product_specs') return 'product_attributes';
    if (role != 'product_details') return role;
    // Migrate Product pages published by older Companion builds that marked
    // every Product component as product_details. Their component titles are
    // retained in WordPress JSON, so restore the intended native role.
    final title = (section['title'] ?? '').toString().toLowerCase();
    if (title.contains('gallery') || title.contains('product image')) return 'product_gallery';
    if (title.contains('description')) return 'product_description';
    if (title.contains('specification') || title.contains('attribute')) return 'product_attributes';
    return role;
  }

  Map<String, dynamic> _sectionConfig(String kind) {
    for (final section in widget.designerSections) {
      final properties = section['properties'] is Map
          ? Map<String, dynamic>.from(section['properties'] as Map)
          : <String, dynamic>{};
      final normalized = <String, dynamic>{...properties, ...section};
      final type = _sectionRole(normalized);
      final variant = (normalized['layout_variant'] ?? '').toString().toLowerCase();
      if (type.contains(kind) || variant == kind.replaceFirst('product_', '')) return normalized;
    }
    // Only a genuinely single-component legacy Product page may use one
    // shared Product Details configuration. Multi-component pages must keep
    // Gallery, Details, Description and Attributes settings independent.
    if (widget.designerSections.length == 1) {
      final section = widget.designerSections.single;
      final properties = section['properties'] is Map
          ? Map<String, dynamic>.from(section['properties'] as Map)
          : <String, dynamic>{};
      final legacyConfig = <String, dynamic>{...properties, ...section};
      if (legacyConfig['product_detail_component'] == true) return legacyConfig;
    }
    return <String, dynamic>{};
  }

  bool _enabled(String key, {bool fallback = true}) =>
      _sectionConfig('product_details')[key] is bool
          ? _sectionConfig('product_details')[key] as bool
          : fallback;

  String _plainText(dynamic value) {
    final plain = (value ?? '')
        .toString()
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<[^>]*>'), '');
    return plain.replaceAllMapped(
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
    ).trim();
  }

  List<String> _descriptionImages() {
    final html = (product['description'] ?? '').toString();
    final found = <String>{};
    final imageTags = RegExp(r'<img\b[^>]*>', caseSensitive: false).allMatches(html);
    for (final tag in imageTags) {
      final value = tag.group(0) ?? '';
      final src = RegExp(r'''(?:data-lazy-src|data-src|src)=["']([^"']+)["']''', caseSensitive: false).firstMatch(value)?.group(1);
      final srcset = RegExp(r'''srcset=["']([^"']+)["']''', caseSensitive: false).firstMatch(value)?.group(1);
      String? selected = src;
      if (srcset != null && srcset.trim().isNotEmpty) {
        final candidates = srcset.split(',').map((part) {
          final pieces = part.trim().split(RegExp(r'\s+'));
          final width = pieces.length > 1 ? int.tryParse(pieces.last.replaceAll('w', '')) ?? 0 : 0;
          return (url: pieces.first, width: width);
        }).where((entry) => entry.url.startsWith('http')).toList()
          ..sort((a, b) => a.width.compareTo(b.width));
        if (candidates.isNotEmpty) {
          selected = candidates.firstWhere((entry) => entry.width >= 900, orElse: () => candidates.last).url;
        }
      }
      if (selected != null && selected.startsWith('http')) found.add(selected);
    }
    return found.toList();
  }

  String _imageSource(Map<String, dynamic> image, {int targetWidth = 900}) {
    final raw = (image['srcset'] ?? '').toString();
    if (raw.isNotEmpty) {
      final candidates = raw.split(',').map((part) {
        final pieces = part.trim().split(RegExp(r'\s+'));
        final width = pieces.length > 1 ? int.tryParse(pieces.last.replaceAll('w', '')) ?? 0 : 0;
        return (url: pieces.first, width: width);
      }).where((entry) => entry.url.startsWith('http')).toList()
        ..sort((a, b) => a.width.compareTo(b.width));
      if (candidates.isNotEmpty) {
        return candidates.firstWhere((entry) => entry.width >= targetWidth, orElse: () => candidates.last).url;
      }
    }
    return (image['src'] ?? image['thumbnail'] ?? '').toString();
  }

  String _money(dynamic minorUnits, Map prices) {
    final raw = int.tryParse((minorUnits ?? '').toString());
    if (raw == null) return '';
    final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
    final divisor = digits == 0 ? 1 : (digits == 1 ? 10 : 100);
    return '${prices['currency_symbol'] ?? '₹'}${(raw / divisor).toStringAsFixed(digits)}';
  }

  Map get _prices => product['prices'] is Map ? product['prices'] as Map : const {};
  String get _currentPrice => _money(_prices['price'] ?? product['price'], _prices);
  String get _regularPrice => _money(_prices['regular_price'] ?? product['regular_price'], _prices);
  String get _salePrice => _money(_prices['sale_price'] ?? product['sale_price'], _prices);

  int get _discountPercent {
    final regular = int.tryParse((_prices['regular_price'] ?? product['regular_price'] ?? '').toString()) ?? 0;
    final sale = int.tryParse((_prices['sale_price'] ?? product['sale_price'] ?? _prices['price'] ?? '').toString()) ?? 0;
    if (regular <= 0 || sale <= 0 || sale >= regular) return 0;
    return (((regular - sale) * 100) / regular).round();
  }

  void _openImage(int index) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ProductImageViewer(images: images, initialIndex: index)));
  }

  Widget _gallery(Map<String, dynamic> config) {
    final height = ((config['gallery_height'] ?? config['height'] ?? 360) as num).toDouble().clamp(180, 700).toDouble();
    final fit = (config['gallery_fit'] ?? 'contain').toString() == 'cover' ? BoxFit.cover : BoxFit.contain;
    final allowZoom = config['allow_zoom'] != false;
    final showDots = config['show_dots'] != false;
    final showImageCount = config['show_image_count'] != false;
    final galleryRadius = ((config['gallery_border_radius'] ?? config['border_radius'] ?? 0) as num)
        .toDouble().clamp(0, 60).toDouble();
    if (images.isEmpty) {
      return Container(
        key: const ValueKey('product-gallery-empty-state'),
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(galleryRadius),
        ),
        child: const Icon(Icons.image_outlined, size: 64),
      );
    }
    return Column(children: [
      SizedBox(
        height: height,
        child: PageView.builder(
          controller: _galleryController,
          itemCount: images.length,
          onPageChanged: (index) => setState(() => _galleryIndex = index),
          itemBuilder: (context, index) {
            final src = _imageSource(images[index]);
            return GestureDetector(
              onTap: allowZoom ? () => _openImage(index) : null,
              child: Container(
                key: ValueKey('product-gallery-image-$index'),
                margin: EdgeInsets.zero,
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(galleryRadius),
                ),
                child: Stack(fit: StackFit.expand, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(galleryRadius),
                    child: Image.network(src, fit: fit,
                      cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(480, 1200).toInt(),
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      loadingBuilder: (context, child, progress) => progress == null ? child : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 56))),
                  if (allowZoom)
                    const Positioned(right: 12, bottom: 12,
                      child: CircleAvatar(backgroundColor: Colors.black45, child: Icon(Icons.zoom_in, color: Colors.white))),
                ]),
              ),
            );
          },
        ),
      ),
      if (images.length > 1 && (showDots || showImageCount)) ...[
        const SizedBox(height: 10),
        if (showDots) Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(images.length, (index) =>
          AnimatedContainer(duration: const Duration(milliseconds: 180), margin: const EdgeInsets.symmetric(horizontal: 3),
            width: _galleryIndex == index ? 18 : 7, height: 7,
            decoration: BoxDecoration(color: _galleryIndex == index ? _brandPurple : Colors.black26, borderRadius: BorderRadius.circular(8))))),
        const SizedBox(height: 5),
        if (showImageCount) Text('${_galleryIndex + 1} / ${images.length}', style: const TextStyle(color: Colors.black54, fontSize: 11)),
      ],
    ]);
  }

  Widget _productDetails(Map<String, dynamic> config) {
    final name = (product['name'] ?? 'Product').toString();
    final titleSize = ((config['title_font_size'] ?? 24) as num).toDouble();
    final priceSize = ((config['price_font_size'] ?? 27) as num).toDouble();
    final titleColor = _color(config['title_color'], const Color(0xFF24212B));
    final textColor = _color(config['text_color'], const Color(0xFF24212B));
    final priceColor = _color(config['price_color'], _brandPurple);
    final hasDistinctSale = _salePrice.isNotEmpty &&
        _regularPrice.isNotEmpty && _salePrice != _regularPrice;
    final showSalePrice = config['show_sale_price'] != false;
    final showRegularPrice = config['show_regular_price'] != false;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: _color(config['background_color'], Colors.transparent),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 0) as num).toDouble())),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (config['show_title'] != false)
          Text(name, style: _componentTextStyle(config, colorKey: 'title_color', fallback: titleColor, fontSize: titleSize, fontWeight: FontWeight.w700, height: 1.35)),
        const SizedBox(height: 10),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 9, runSpacing: 5, children: [
          if (config['show_price'] != false && hasDistinctSale && showSalePrice)
            Text(_currentPrice, style: _componentTextStyle(config, colorKey: 'price_color', fallback: priceColor, fontSize: priceSize, fontWeight: FontWeight.w800, applyItalic: false)),
          if (config['show_price'] != false && hasDistinctSale && showRegularPrice)
            Text(_regularPrice, style: _componentTextStyle(
              config,
              fallback: Colors.black54,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              applyItalic: false,
            ).copyWith(decoration: showSalePrice ? TextDecoration.lineThrough : TextDecoration.none)),
          if (config['show_price'] != false && !hasDistinctSale &&
              (showSalePrice || showRegularPrice))
            Text(
              !showSalePrice && _regularPrice.isNotEmpty ? _regularPrice : _currentPrice,
              style: _componentTextStyle(config, colorKey: 'price_color', fallback: _brandPurple, fontSize: priceSize, fontWeight: FontWeight.w800, applyItalic: false),
            ),
          if (config['show_price'] != false && config['show_discount'] != false && _discountPercent > 0)
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFFE8F6EE), borderRadius: BorderRadius.circular(5)),
              child: Text('$_discountPercent% OFF', style: _componentTextStyle(config,
                colorKey: 'discount_text_color',
                fallback: const Color(0xFF16734A),
                fontSize: 12,
                fontWeight: FontWeight.w800,
                applyItalic: false))),
        ]),
        if (config['show_short_description'] != false && (product['short_description'] ?? '').toString().trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_plainText(product['short_description']), style: _componentTextStyle(config, fallback: textColor, height: 1.5)),
        ],
      ]),
    );
  }

  Widget _description(Map<String, dynamic> config) {
    final text = _plainText(product['description']);
    final maxChars = ((config['description_max_chars'] ?? 100) as num).toInt().clamp(20, 2000).toInt();
    final canExpand = text.length > maxChars;
    final shownText = canExpand && !_descriptionExpanded ? '${text.substring(0, maxChars).trimRight()}…' : text;
    final imagesInDescription = config['show_description_images'] == false ? <String>[] : _descriptionImages();
    final textColor = _color(config['text_color'], const Color(0xFF333333));
    final imageWidth = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(360, 1440).toInt();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (config['show_description'] != false) ...[
        Text((config['section_title'] ?? 'Product description').toString(),
          style: _componentTextStyle(config, colorKey: 'title_color',
            fontSize: ((config['title_font_size'] ?? 19) as num).toDouble(),
            fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(text.isEmpty ? 'Product description is not available.' : shownText,
          style: _font((config['font_family'] ?? 'Roboto').toString(), TextStyle(
            fontSize: ((config['text_font_size'] ?? config['description_font_size'] ?? 15) as num).toDouble(),
            height: 1.55, color: textColor,
            fontStyle: config['italic'] == true ? FontStyle.italic : FontStyle.normal,
            letterSpacing: ((config['letter_spacing'] ?? 0) as num).toDouble(),
            wordSpacing: ((config['word_spacing'] ?? 0) as num).toDouble(),
          ))),
        if (canExpand)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _descriptionExpanded = !_descriptionExpanded),
              style: TextButton.styleFrom(foregroundColor: _brandPurple, padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6)),
              icon: Icon(_descriptionExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded),
              label: Text((_descriptionExpanded
                  ? (config['read_less_label'] ?? 'Read less')
                  : (config['read_more_label'] ?? 'Read more')).toString(),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
      ],
      for (final src in imagesInDescription) ...[
        const SizedBox(height: 12),
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(src, fit: BoxFit.contain,
          width: double.infinity, cacheWidth: imageWidth, gaplessPlayback: true, filterQuality: FilterQuality.medium,
          loadingBuilder: (context, child, progress) => progress == null ? child : const Padding(padding: EdgeInsets.all(18), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
          errorBuilder: (_, __, ___) => const SizedBox.shrink())),
      ],
    ]);
  }

  String _formatTaxRate(num value) {
    final number = value.toDouble();
    if (number == number.roundToDouble()) return number.toStringAsFixed(0);
    return number.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  Widget _attributes(Map<String, dynamic> config) {
    final categories = (product['categories'] as List? ?? const []).whereType<Map>().map((e) => (e['name'] ?? '').toString()).where((e) => e.isNotEmpty).join(', ');
    final store = product['store'];
    final vendor = <dynamic>[
      product['vendor'],
      product['vendor_name'],
      product['store_name'],
      if (store is Map) store['name'],
    ].map((value) => (value ?? '').toString().trim())
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final rows = <MapEntry<String, String>>[
      if (config['show_sku'] != false && (product['sku'] ?? '').toString().isNotEmpty) MapEntry('SKU', product['sku'].toString()),
      if (config['show_weight'] != false && (product['weight'] ?? '').toString().isNotEmpty) MapEntry('Weight', '${product['weight']} ${product['weight_unit'] ?? ''}'.trim()),
      if (config['show_vendor'] != false && vendor.trim().isNotEmpty) MapEntry('Vendor', vendor),
      if (config['show_category'] != false && categories.isNotEmpty) MapEntry('Category', categories),
      if (config['show_stock'] != false && product['stock_status'] != null && (product['stock_status'] ?? '').toString().isNotEmpty)
        MapEntry('Stock', product['is_in_stock'] == false || product['stock_status'] == 'outofstock' ? 'Out of stock' : ((product['stock_quantity'] != null && product['manage_stock'] == true) ? 'In stock · ${product['stock_quantity']} available' : 'In stock')),
    ];
    if (config['show_attributes'] != false && product['attributes'] is List) {
      for (final raw in (product['attributes'] as List).whereType<Map>()) {
        final a = Map<String, dynamic>.from(raw);
        final label = (a['name'] ?? a['label'] ?? '').toString().trim();
        if (label.isEmpty) continue;
        final opts = a['options'] is List ? a['options'] as List : a['terms'] is List ? a['terms'] as List : const [];
        final values = opts.map((v) => v is Map ? (v['name'] ?? v['value'] ?? '').toString().trim() : v.toString().trim()).where((v) => v.isNotEmpty).toSet().toList();
        if (values.isNotEmpty) rows.add(MapEntry(label, values.join(', ')));
      }
    }
    if (config['show_gst'] != false) {
      final gstRate = double.tryParse((product['gst_rate'] ?? '').toString());
      final rates = (product['tax_rates'] as List? ?? const []).whereType<Map>().toList();
      if (gstRate != null && gstRate > 0) {
        final breakdown = rates.where((t) => RegExp(r'gst', caseSensitive: false).hasMatch((t['label'] ?? '').toString())).map((t) => '${t['label']} ${_formatTaxRate((t['rate'] as num?) ?? 0)}%').toList();
        final included = product['prices_include_tax'] == true ? ' (included)' : '';
        rows.add(MapEntry('GST$included', '${_formatTaxRate(gstRate)}%${breakdown.isEmpty ? '' : ' · ${breakdown.join(' + ')}'}'));
      } else if (rates.isNotEmpty) {
        for (final t in rates) { final label = (t['label'] ?? 'Tax').toString().trim(); final rate = (t['rate'] as num?) ?? 0; if (label.isNotEmpty && rate > 0) rows.add(MapEntry(label, '${_formatTaxRate(rate)}%')); }
      } else {
        // Make a missing store tax configuration explicit instead of silently
        // hiding the field when the Product Information toggle is enabled.
        rows.add(const MapEntry('GST', 'Not configured'));
      }
    }
    if (rows.isEmpty) {
      final allFieldsHidden = const ['show_sku', 'show_weight', 'show_vendor', 'show_category', 'show_stock', 'show_attributes', 'show_gst']
          .every((key) => config[key] == false);
      return allFieldsHidden
          ? const SizedBox.shrink()
          : _unsupportedSection(config, 'No product information is available for the enabled fields.');
    }
    return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: _color(config['background_color'], const Color(0xFFF7F7FA)), borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text((config['section_title'] ?? 'Product information').toString(),
        style: _font((config['font_family'] ?? 'Roboto').toString(), TextStyle(
          fontSize: ((config['title_font_size'] ?? 18) as num).toDouble(),
          fontWeight: (config['title_font_weight'] ?? 'bold') == 'normal' ? FontWeight.normal : FontWeight.w700,
          color: _color(config['title_color'], const Color(0xFF24212B)),
          fontStyle: config['italic'] == true ? FontStyle.italic : FontStyle.normal,
          letterSpacing: ((config['letter_spacing'] ?? 0) as num).toDouble(),
          wordSpacing: ((config['word_spacing'] ?? 0) as num).toDouble(),
        ))),
      const SizedBox(height: 6),
      for (final row in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 95, child: Text(row.key, style: TextStyle(color: _color(config['text_color'], Colors.black54)))), Expanded(child: Text(row.value, style: TextStyle(fontWeight: FontWeight.w600, color: _color(config['text_color'], const Color(0xFF24212B)))))])),
    ]));
  }

  Widget _delivery(Map<String, dynamic> config) {
    final title = (config['section_title'] ?? 'Delivery information').toString();
    final message = (config['delivery_subtitle'] ??
        config['delivery_message'] ??
        'Check delivery availability for this product.').toString();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _color(config['background_color'], const Color(0xFFF7F7FA)),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: _componentTextStyle(config, colorKey: 'title_color',
          fontSize: ((config['title_font_size'] ?? 17) as num).toDouble(),
          fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(message, style: _componentTextStyle(config,
          fontSize: ((config['text_font_size'] ?? 14) as num).toDouble(),
          fallback: const Color(0xFF55515B),
          fontWeight: FontWeight.normal)),
      ]),
    );
  }

  Widget _reviews(Map<String, dynamic> config) {
    final rating = double.tryParse(
      (product['average_rating'] ?? product['rating'] ?? '').toString(),
    );
    final reviewCount = int.tryParse((product['review_count'] ?? 0).toString()) ?? 0;
    final title = (config['section_title'] ?? 'Ratings and reviews').toString();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _color(config['background_color'], const Color(0xFFF7F7FA)),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: _componentTextStyle(config, colorKey: 'title_color',
          fontSize: ((config['title_font_size'] ?? 17) as num).toDouble(),
          fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
          rating == null || reviewCount == 0
              ? 'No customer reviews yet.'
              : '★ ${rating.toStringAsFixed(1)}  ·  $reviewCount reviews',
          style: _componentTextStyle(config, fallback: const Color(0xFF55515B), fontWeight: FontWeight.normal),
        ),
      ]),
    );
  }

  Widget _offers(Map<String, dynamic> config) {
    final title = (config['section_title'] ?? 'Offers').toString();
    final hasOffer = _discountPercent > 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _color(config['background_color'], const Color(0xFFF7F7FA)),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(
          fontSize: ((config['title_font_size'] ?? 17) as num).toDouble(),
          fontWeight: FontWeight.w700,
          color: _color(config['title_color'], const Color(0xFF24212B)),
        )),
        const SizedBox(height: 6),
        Text(
          hasOffer && config['show_discount'] != false
              ? '$_discountPercent% OFF · $_currentPrice'
              : (hasOffer ? 'Offer price: $_currentPrice' : 'No active offer on this product.'),
          style: _componentTextStyle(config,
            fallback: const Color(0xFF55515B),
            fontWeight: FontWeight.w700),
        ),
        if (hasOffer && _regularPrice.isNotEmpty && config['show_regular_price'] != false)
          Text(_regularPrice, style: _componentTextStyle(config,
            fallback: Colors.black54, fontSize: 13, fontWeight: FontWeight.w500,
            applyItalic: false).copyWith(decoration: TextDecoration.lineThrough)),
      ]),
    );
  }

  Widget _recommended(Map<String, dynamic> config) {
    final raw = product['related_products'] ?? product['upsell_products'] ??
        product['recommended_products'];
    final products = raw is List ? raw.whereType<Map>().toList() : <Map>[];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _color(config['background_color'], const Color(0xFFF7F7FA)),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((config['section_title'] ?? 'Recommended products').toString(),
          style: _componentTextStyle(config, colorKey: 'title_color',
            fontSize: ((config['title_font_size'] ?? 17) as num).toDouble(),
            fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (products.isEmpty)
          const Text('No recommended products are available for this item.')
        else
          for (final item in products)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text((item['name'] ?? 'Product').toString(), style: _componentTextStyle(config, colorKey: 'title_color', fontSize: ((config['text_font_size'] ?? 14) as num).toDouble(), fontWeight: FontWeight.w700)),
              subtitle: Text((item['price_html'] ?? item['price'] ?? '').toString(), style: _componentTextStyle(config, colorKey: 'price_color', fontSize: 13, fontWeight: FontWeight.w600, applyItalic: false)),
            ),
      ]),
    );
  }

  Widget _singleProductTitle(Map<String, dynamic> config) {
    if (config['show_title'] == false) return const SizedBox.shrink();
    return Text(
      (product['name'] ?? 'Product').toString(),
      style: _componentTextStyle(config, colorKey: 'title_color',
        fontSize: ((config['title_font_size'] ?? 24) as num).toDouble(),
        fontWeight: FontWeight.w700),
    );
  }

  Widget _singleProductPrice(Map<String, dynamic> config) {
    if (config['show_price'] == false) return const SizedBox.shrink();
    final children = <Widget>[];
    if (_currentPrice.isNotEmpty && config['show_sale_price'] != false) {
      children.add(Text(_currentPrice, style: _componentTextStyle(config,
        colorKey: 'price_color',
        fontSize: ((config['price_font_size'] ?? 27) as num).toDouble(),
        fontWeight: FontWeight.w800,
        applyItalic: false)));
    }
    if (_regularPrice.isNotEmpty && _regularPrice != _currentPrice &&
        config['show_regular_price'] != false) {
      children.add(Text(_regularPrice, style: const TextStyle(
        color: Colors.black54, decoration: TextDecoration.lineThrough,
      )));
    }
    if (config['show_discount'] != false && _discountPercent > 0) {
      children.add(Text('$_discountPercent% OFF', style: const TextStyle(
        color: Color(0xFF16734A), fontWeight: FontWeight.w800,
      )));
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 8, runSpacing: 6, children: children);
  }

  Widget _bannerSection(Map<String, dynamic> config) {
    final children = config['children'] is List
        ? (config['children'] as List).whereType<Map>().toList()
        : <Map>[];
    final urls = <String>[
      if ((config['image_url'] ?? config['background_image_url'] ?? '').toString().trim().isNotEmpty)
        (config['image_url'] ?? config['background_image_url']).toString(),
      ...children.map((child) => (child['image_url'] ?? child['source_url'] ?? child['url'] ?? '').toString()),
    ].where((url) => url.startsWith('http')).toSet().toList();
    if (urls.isEmpty) return _unsupportedSection(config, 'Banner image is not configured.');
    final height = ((config['height_px'] ?? config['height'] ?? 180) as num).toDouble().clamp(60, 600).toDouble();
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: urls.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) => ClipRRect(
          borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
          child: Image.network(urls[index], height: height, fit: BoxFit.cover,
            cacheWidth: 1000, gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
        ),
      ),
    );
  }

  Widget _unsupportedSection(Map<String, dynamic> config, String message) {
    final title = (config['title'] ?? config['section_title'] ?? 'Product component').toString();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _color(config['background_color'], const Color(0xFFF7F7FA)),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 12) as num).toDouble()),
        border: Border.all(color: Colors.black12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: _componentTextStyle(config, colorKey: 'title_color',
          fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(message, style: const TextStyle(color: Colors.black54, fontSize: 12)),
      ]),
    );
  }

  TextStyle _componentTextStyle(
    Map<String, dynamic> config, {
    String colorKey = 'text_color',
    Color fallback = const Color(0xFF24212B),
    double? fontSize,
    FontWeight? fontWeight,
    double? height,
    bool applyItalic = true,
  }) {
    final weight = fontWeight ?? switch ((config['title_font_weight'] ?? 'bold').toString()) {
      'normal' => FontWeight.normal,
      'medium' => FontWeight.w500,
      _ => FontWeight.bold,
    };
    return _font((config['font_family'] ?? 'Roboto').toString(), TextStyle(
      color: _color(config[colorKey], fallback),
      fontSize: fontSize ?? ((config['text_font_size'] ?? 15) as num).toDouble(),
      fontWeight: weight,
      height: height,
      fontStyle: applyItalic && config['italic'] == true ? FontStyle.italic : FontStyle.normal,
      letterSpacing: ((config['letter_spacing'] ?? 0) as num).toDouble(),
      wordSpacing: ((config['word_spacing'] ?? 0) as num).toDouble(),
    ));
  }

  TextStyle _font(String family, TextStyle base) {
    if (family.trim().isEmpty || family == 'Roboto') return base;
    try { return GoogleFonts.getFont(family, textStyle: base); }
    catch (_) { return base.copyWith(fontFamily: family); }
  }

  Color _color(dynamic value, Color fallback) {
    if ((value ?? '').toString().trim().toLowerCase() == 'transparent') {
      return Colors.transparent;
    }
    final raw = (value ?? '').toString().replaceFirst('#', '');
    if (raw.isEmpty) return fallback;
    final parsed = int.tryParse(raw, radix: 16);
    if (parsed == null) return fallback;
    return Color(raw.length == 6 ? 0xFF000000 | parsed : parsed);
  }

  Widget _renderSection(Map<String, dynamic> section) {
    final nested = section['properties'] is Map
        ? Map<String, dynamic>.from(section['properties'] as Map)
        : <String, dynamic>{};
    // Product page root fields are the normalized server values. The nested
    // properties map is only a fallback for legacy documents.
    final normalized = <String, dynamic>{...nested, ...section};
    final type = _sectionRole(normalized);
    final variant = (normalized['layout_variant'] ?? '').toString().toLowerCase();
    // Only an actual legacy single Product Details component can own the
    // whole page. Native Gallery, Description and Information roles must keep
    // their own styling instead of inheriting Product Details card settings.
    final singleLegacyDetails = widget.designerSections.length == 1 &&
        (type == 'product_details' || variant == 'details');
    final inherited = singleLegacyDetails
        ? _sectionConfig('product_details')
        : <String, dynamic>{};
    final config = <String, dynamic>{...inherited, ...nested, ...section};
    if (config['visible'] == false || config['enabled'] == false) return const SizedBox.shrink();
    if (type.contains('gallery') || variant == 'gallery') {
      return config['show_gallery'] == false ? const SizedBox.shrink() : _gallery(config);
    }
    if (type.contains('description') || variant == 'description') return _description(config);
    if (type.contains('attributes') || variant == 'attributes') return _attributes(config);
    if (type.contains('delivery')) return _delivery(config);
    if (type.contains('reviews')) return _reviews(config);
    if (type == 'ads_slider') {
      final rawPromos = product['promos'] is List
          ? (product['promos'] as List).whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList()
          : <Map<String,dynamic>>[];
      if (config['ads_enabled'] == false) return const SizedBox.shrink();
      final loader = widget.loadProductAdsFeed;
      if (loader == null) {
        if (rawPromos.isEmpty) return const SizedBox.shrink();
        return AdsSliderComponent(config: config, campaigns: rawPromos, onProductTap: widget.onPromoProductTap, applySectionLayout: false);
      }
      final componentId = (section['id'] ?? config['id'] ?? 'product-ads').toString();
      final settingsSignature = <String>[
        (config['ads_enabled'] ?? true).toString(),
        (config['promo_card_width'] ?? '').toString(),
        (config['promo_card_height'] ?? '').toString(),
        (config['show_product_price'] ?? '').toString(),
        (config['show_product_title'] ?? '').toString(),
      ].join(':');
      final feedKey = 'product:$componentId:${product['id']}:$settingsSignature';
      final future = _productAdsFeedFutures.putIfAbsent(feedKey, () => loader(config));
      return FutureBuilder<Map<String, dynamic>>(
        key: ValueKey('product-ads-feed-$feedKey-${product['id'] ?? ''}'),
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && snapshot.data == null && rawPromos.isEmpty) {
            return const SizedBox(height: 112, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
          }
          final data = snapshot.data ?? const <String, dynamic>{};
          final pageSettings = data['_page_settings'] is Map
              ? Map<String, dynamic>.from(data['_page_settings'] as Map)
              : <String, dynamic>{};
          if (pageSettings['enabled'] == false) return const SizedBox.shrink();
          List<Map<String, dynamic>> rows(String name) => data[name] is List
              ? (data[name] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : <Map<String, dynamic>>[];
          // Campaigns from product['promos'] are already target-filtered by the
          // Promo module. Keep them visible even when the optional per-page
          // trending/custom feed times out.
          final hasOptionalItems = rows('trending').isNotEmpty ||
              rows('custom_products').isNotEmpty || rows('random_products').isNotEmpty;
          if (snapshot.hasError && rawPromos.isEmpty && !hasOptionalItems) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                const Expanded(child: Text('Offers could not load right now.',
                    style: TextStyle(color: Colors.black54, fontSize: 12))),
                TextButton.icon(
                  onPressed: () {
                    _productAdsFeedFutures.remove(feedKey);
                    setState(() {});
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Retry'),
                ),
              ]),
            );
          }
          return AdsSliderComponent(
            config: <String, dynamic>{...config, ...pageSettings},
            campaigns: rawPromos,
            trendingProducts: rows('trending'),
            customProducts: rows('custom_products'),
            randomProducts: rows('random_products'),
            onProductTap: widget.onPromoProductTap,
            applySectionLayout: true,
          );
        },
      );
    }
    if (type.contains('offers')) return _offers(config);
    if (type.contains('recommended')) return _recommended(config);
    if (type == 'product_title' || variant == 'title') return _singleProductTitle(config);
    if (type == 'product_price' || variant == 'price') return _singleProductPrice(config);
    if (type.contains('details') || variant == 'details' || config['product_detail_component'] == true) return _productDetails(config);
    // Legacy Product List/Grid/Slider components on the Product page represent
    // the combined product detail block, not an unrelated catalogue query.
    if (type.startsWith('product') || type == 'product_grid' || type == 'product_carousel' || type == 'product_list') {
      return _productDetails(config);
    }
    if (type.startsWith('banner') || type == 'ark_live_slider') return _bannerSection(config);
    return _unsupportedSection(config, 'This component role ($type) has no Product-page renderer yet.');
  }

  Widget _sectionWithLayout(Map<String, dynamic> section, int index) {
    final nested = section['properties'] is Map
        ? Map<String, dynamic>.from(section['properties'] as Map)
        : <String, dynamic>{};
    final config = <String, dynamic>{...nested, ...section};
    // Ads Sliders owns its complete section shell, just like the Home renderer.
    // Avoid wrapping it a second time with another title/margin/padding layer.
    if (_sectionRole(config) == 'ads_slider') return _renderSection(section);
    final spec = DesignerLayoutSpec.fromMap(config);
    final rawHeight = config['height_px'] ?? config['height'];
    final minHeight = rawHeight is num ? rawHeight.toDouble() : 0.0;
    final sectionTitle = config['show_title'] == false
        ? ''
        : (config['title'] ?? '').toString().trim();
    final titleAlignment = switch ((config['title_text_align'] ?? config['title_alignment'] ?? 'left').toString().toLowerCase()) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    final titleFontWeight = switch ((config['title_font_weight'] ?? 'bold').toString()) {
      'normal' => FontWeight.normal,
      'medium' => FontWeight.w500,
      _ => FontWeight.bold,
    };
    return LayoutBuilder(builder: (context, constraints) {
      // Product-page sections share the Designer's same viewport-based
      // width rule and can reach the app's available outer edges.
      // This Product page LayoutBuilder sits inside SafeArea/ListView padding,
      // so the available constraints are already narrower than MediaQuery.
      // The section itself must apply Width to the true viewport minus margins.
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final width = spec.childWidthFor(
        (viewportWidth - spec.margin.horizontal).clamp(0.0, viewportWidth).toDouble(),
      );
      Widget child = _renderSection(section);
      if (sectionTitle.isNotEmpty) {
        child = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              sectionTitle,
              maxLines: ((config['title_max_lines'] as num?)?.toInt() ?? 2).clamp(1, 4).toInt(),
              overflow: TextOverflow.ellipsis,
              textAlign: titleAlignment,
              style: _font((config['font_family'] ?? 'Roboto').toString(), TextStyle(
                color: _color(config['title_color'], const Color(0xFF24212B)),
                backgroundColor: _color(config['title_background_color'], Colors.transparent),
                fontSize: ((config['title_font_size'] ?? 18) as num).toDouble(),
                fontWeight: titleFontWeight,
                fontStyle: config['italic'] == true ? FontStyle.italic : FontStyle.normal,
                letterSpacing: ((config['letter_spacing'] ?? 0) as num).toDouble(),
                wordSpacing: ((config['word_spacing'] ?? 0) as num).toDouble(),
              )),
            ),
            SizedBox(
              height: ((config['title_bottom_spacing'] ?? 4) as num)
                  .toDouble().clamp(0.0, 60.0).toDouble(),
            ),
            child,
          ],
        );
      }
      if (minHeight > 0) {
        child = ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: child,
        );
      }
      final backgroundImage = (config['background_image_url'] ?? '').toString();
      final sectionBackground = config['background_color'] ?? config['section_background'];
      child = Container(
        key: ValueKey('product-designer-section-' + (section['id'] ?? index).toString()),
        width: width,
        margin: spec.margin,
        padding: spec.padding,
        decoration: BoxDecoration(
          color: backgroundImage.isNotEmpty
              ? Colors.transparent
              : _color(sectionBackground, Colors.transparent),
          image: backgroundImage.startsWith('http')
              ? DecorationImage(
                  image: NetworkImage(backgroundImage),
                  fit: switch ((config['background_image_fit'] ?? 'cover').toString()) {
                    'contain' => BoxFit.contain,
                    'fill' => BoxFit.fill,
                    'fit_width' => BoxFit.fitWidth,
                    'fit_height' => BoxFit.fitHeight,
                    _ => BoxFit.cover,
                  },
                  alignment: switch ((config['background_image_alignment'] ?? 'center').toString()) {
                    'top_left' => Alignment.topLeft,
                    'top_center' => Alignment.topCenter,
                    'top_right' => Alignment.topRight,
                    'center_left' => Alignment.centerLeft,
                    'center_right' => Alignment.centerRight,
                    'bottom_left' => Alignment.bottomLeft,
                    'bottom_center' => Alignment.bottomCenter,
                    'bottom_right' => Alignment.bottomRight,
                    _ => Alignment.center,
                  },
                )
              : null,
        ),
        child: child,
      );
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: child,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = (product['name'] ?? 'Product').toString();
    final sections = widget.designerSections.where((s) => s['visible'] != false).toList();
    // Older published documents may contain several legacy product_grid
    // entries without a native designer_component_type. On the Product page
    // those entries all map to the combined details renderer; render only the
    // first legacy block so title/price are not repeated as separate cards.
    final normalizedSections = <Map<String, dynamic>>[];
    var legacyDetailsRendered = false;
    for (final section in sections) {
      final normalized = Map<String, dynamic>.from(section);
      final originalRole = (section['designer_component_type'] ?? '').toString().toLowerCase();
      final role = _sectionRole(section);
      if (role.isNotEmpty) normalized['designer_component_type'] = role;
      final legacyType = (section['type'] ?? '').toString().toLowerCase();
      final isUnclassifiedLegacyProduct = originalRole.isEmpty &&
          const ['product_grid', 'product_carousel', 'product_list'].contains(legacyType);
      if (isUnclassifiedLegacyProduct) {
        if (legacyDetailsRendered) continue;
        legacyDetailsRendered = true;
      }
      normalizedSections.add(normalized);
    }
    final detailsSettings = _sectionConfig('product_details');
    final gallerySettings = _sectionConfig('product_gallery');
    // Product Details owns the fixed bottom action bar. Gallery flags remain a
    // fallback for legacy single-component Product page documents only.
    final showAddToCart = detailsSettings.containsKey('show_add_to_cart')
        ? detailsSettings['show_add_to_cart'] != false
        : gallerySettings['show_add_to_cart'] != false;
    final showBuyNow = detailsSettings.containsKey('show_buy_now')
        ? detailsSettings['show_buy_now'] != false
        : gallerySettings['show_buy_now'] != false;
    final effectiveSections = normalizedSections.isEmpty ? <Map<String, dynamic>>[
      {'designer_component_type': 'product_gallery', 'layout_variant': 'gallery', 'properties': <String, dynamic>{}},
      {'designer_component_type': 'product_details', 'layout_variant': 'details', 'properties': <String, dynamic>{}},
      {'designer_component_type': 'product_description', 'layout_variant': 'description', 'properties': <String, dynamic>{}},
      {'designer_component_type': 'product_attributes', 'layout_variant': 'attributes', 'properties': <String, dynamic>{}},
    ] : <Map<String, dynamic>>[
      ...normalizedSections,
      if (!normalizedSections.any((s) => (s['designer_component_type'] ?? s['type'] ?? '').toString().toLowerCase().contains('gallery') || (s['layout_variant'] ?? '').toString().toLowerCase() == 'gallery'))
        {'designer_component_type': 'product_gallery', 'layout_variant': 'gallery', 'properties': <String, dynamic>{}},
      if (!normalizedSections.any((s) => (s['designer_component_type'] ?? s['type'] ?? '').toString().toLowerCase().contains('description') || (s['layout_variant'] ?? '').toString().toLowerCase() == 'description'))
        {'designer_component_type': 'product_description', 'layout_variant': 'description', 'properties': <String, dynamic>{}},
      if (!normalizedSections.any((s) => (s['designer_component_type'] ?? s['type'] ?? '').toString().toLowerCase().contains('attributes') || (s['layout_variant'] ?? '').toString().toLowerCase() == 'attributes'))
        {'designer_component_type': 'product_attributes', 'layout_variant': 'attributes', 'properties': <String, dynamic>{}},
    ];
    return Scaffold(
      appBar: widget.appBar ?? AppBar(
        title: const Text('Product details'),
        actions: [
          IconButton(onPressed: widget.onWishlist, icon: Icon(widget.isWishlisted ? Icons.favorite : Icons.favorite_border, color: widget.isWishlisted ? Colors.red : null)),
          IconButton(onPressed: () => Share.share('$name\\n${product['permalink'] ?? ''}'), icon: const Icon(Icons.share_outlined)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          for (var index = 0; index < effectiveSections.length; index++)
            _sectionWithLayout(effectiveSections[index], index),
        ],
      ),
      floatingActionButton: widget.floatingActionButton,
      bottomNavigationBar: (showAddToCart || showBuyNow) ? SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Row(children: [
            if (showAddToCart) Expanded(child: OutlinedButton.icon(onPressed: widget.onAddToCart, icon: const Icon(Icons.shopping_cart_outlined), label: const Text('ADD TO CART'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)))),
            if (showAddToCart && showBuyNow) const SizedBox(width: 10),
            if (showBuyNow) Expanded(child: FilledButton(onPressed: widget.onBuyNow, style: FilledButton.styleFrom(backgroundColor: _brandPurple, minimumSize: const Size(0, 54)), child: const Text('BUY NOW'))),
          ]),
        ),
      ) : null,
    );
  }
}

class _ProductImageViewer extends StatefulWidget {
  const _ProductImageViewer({required this.images, required this.initialIndex});
  final List<Map<String, dynamic>> images;
  final int initialIndex;
  @override
  State<_ProductImageViewer> createState() => _ProductImageViewerState();
}

class _ProductImageViewerState extends State<_ProductImageViewer> {
  late final PageController _controller = PageController(initialPage: widget.initialIndex);
  int _index = 0;
  @override
  void initState() { super.initState(); _index = widget.initialIndex; }
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white,
      title: Text('${_index + 1} / ${widget.images.length}')),
    body: PageView.builder(
      controller: _controller,
      itemCount: widget.images.length,
      onPageChanged: (value) => setState(() => _index = value),
      itemBuilder: (context, index) {
        final src = (widget.images[index]['src'] ?? widget.images[index]['thumbnail'] ?? '').toString();
        return Center(child: InteractiveViewer(
          minScale: 1, maxScale: 5, panEnabled: true, scaleEnabled: true,
          child: Image.network(src, fit: BoxFit.contain, width: double.infinity,
            errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white, size: 60)),
        ));
      },
    ),
  );
}
