import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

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
    this.showWishlistAction = true,
    this.showShareAction = true,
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
  final bool showWishlistAction;
  final bool showShareAction;

  @override
  State<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends State<ProductDetailsPage> {
  final PageController _galleryController = PageController();
  Timer? _galleryTimer;
  int _galleryIndex = 0;
  bool _descriptionExpanded = false;

  late Map<String, dynamic> _productData;
  Map<String, dynamic> get product => _productData;
  List<Map<String, dynamic>> get images =>
      (product['images'] as List? ?? const []).whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e)).where((e) =>
            (e['src'] ?? e['thumbnail'] ?? '').toString().trim().startsWith('https://'))
          .fold<List<Map<String, dynamic>>>(<Map<String, dynamic>>[], (items, image) {
            final src = (image['src'] ?? image['thumbnail']).toString();
            if (!items.any((item) => (item['src'] ?? item['thumbnail']).toString() == src)) items.add(image);
            return items;
          });

  @override
  void initState() {
    super.initState();
    _productData = Map<String, dynamic>.from(widget.product);
    _startGallery();
    if (widget.loadNativeProductData != null) unawaited(_loadNativeMetadata());
  }

  Future<void> _loadNativeMetadata() async {
    final loader = widget.loadNativeProductData;
    final productId = int.tryParse((widget.product['id'] ?? '').toString()) ?? 0;
    if (loader == null || productId < 1) return;
    try {
      final metadata = await loader(productId);
      if (!mounted || metadata.isEmpty) return;
      final merged = <String, dynamic>{..._productData, ...metadata};
      // An optional metadata route must never erase valid Store API media or
      // copy when a legacy product has no corresponding WooCommerce value.
      for (final key in ['images', 'categories', 'attributes']) {
        if (metadata[key] is List && (metadata[key] as List).isEmpty && _productData[key] is List) {
          merged[key] = _productData[key];
        }
      }
      for (final key in ['description', 'short_description']) {
        if ((metadata[key] ?? '').toString().trim().isEmpty && (product[key] ?? '').toString().trim().isNotEmpty) {
          merged[key] = product[key];
        }
      }
      setState(() => _productData = merged);
      _galleryTimer?.cancel();
      _galleryIndex = 0;
      _startGallery();
    } catch (_) {
      // WooCommerce Store API data remains the graceful fallback.
    }
  }

  @override
  void didUpdateWidget(covariant ProductDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.product['id'] != widget.product['id'] ||
        oldWidget.designerSections != widget.designerSections) {
      _galleryTimer?.cancel();
      _galleryIndex = 0;
      _startGallery();
    }
  }

  @override
  void dispose() {
    _galleryTimer?.cancel();
    _galleryController.dispose();
    super.dispose();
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

  Map<String, dynamic> _sectionConfig(String kind) {
    for (final section in widget.designerSections) {
      final type = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
      final variant = (section['layout_variant'] ?? '').toString().toLowerCase();
      final properties = section['properties'] is Map
          ? Map<String, dynamic>.from(section['properties'] as Map)
          : <String, dynamic>{};
      final normalized = <String, dynamic>{...section, ...properties};
      if (type.contains(kind) || variant == kind.replaceFirst('product_', '')) return normalized;
    }
    // Legacy combined Product Details sections are accepted only when the
    // section is not explicitly a Gallery, Description or Attributes role.
    for (final section in widget.designerSections) {
      final role = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
      final variant = (section['layout_variant'] ?? '').toString().toLowerCase();
      final properties = section['properties'] is Map
          ? Map<String, dynamic>.from(section['properties'] as Map)
          : <String, dynamic>{};
      final isExplicitOtherRole = role.contains('gallery') || role.contains('description') ||
          role.contains('attributes') || const ['gallery','description','attributes'].contains(variant);
      if (!isExplicitOtherRole && properties['product_detail_component'] == true) {
        return <String, dynamic>{...section, ...properties};
      }
    }
    // Compatibility with older stores that used one Product Grid/List as the
    // combined Product Details component before the split page schema existed.
    for (final section in widget.designerSections) {
      final type = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
      if (type.startsWith('product') && !type.contains('gallery') && !type.contains('description') && !type.contains('attributes')) {
        final properties = section['properties'] is Map
            ? Map<String, dynamic>.from(section['properties'] as Map)
            : <String, dynamic>{};
        return <String, dynamic>{...section, ...properties};
      }
    }
    return <String, dynamic>{};
  }

  bool _enabled(String key, {bool fallback = true}) =>
      _sectionConfig('product_details')[key] is bool
          ? _sectionConfig('product_details')[key] as bool
          : fallback;

  String _plainText(dynamic value) => (value ?? '')
      .toString()
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#8217;', '’')
      .trim();

  List<String> _descriptionImages() {
    final html = (product['description'] ?? '').toString();
    return RegExp(r"""<img[^>]+src=['"]([^'"]+)['"]""", caseSensitive: false)
        .allMatches(html).map((m) => m.group(1) ?? '').where((s) => s.startsWith('http')).toSet().toList();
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
    if (images.isEmpty) {
      return Container(height: height, alignment: Alignment.center,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: const Icon(Icons.image_outlined, size: 64));
    }
    return Column(children: [
      SizedBox(
        height: height,
        child: PageView.builder(
          controller: _galleryController,
          itemCount: images.length,
          onPageChanged: (index) => setState(() => _galleryIndex = index),
          itemBuilder: (context, index) {
            final src = (images[index]['thumbnail'] ?? images[index]['src'] ?? '').toString();
            return GestureDetector(
              onTap: allowZoom ? () => _openImage(index) : null,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                child: Stack(fit: StackFit.expand, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(18),
                    child: Image.network(src, fit: fit, gaplessPlayback: true,
                      cacheWidth: 1200,
                      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded || frame != null) return child;
                        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                      },
                      errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, size: 56)))),
                  if (allowZoom)
                    const Positioned(right: 12, bottom: 12,
                      child: CircleAvatar(backgroundColor: Colors.black45, child: Icon(Icons.zoom_in, color: Colors.white))),
                ]),
              ),
            );
          },
        ),
      ),
      if (images.length > 1 && (showDots || config['show_image_count'] != false)) ...[
        const SizedBox(height: 10),
        if (showDots) Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(images.length, (index) =>
          AnimatedContainer(duration: const Duration(milliseconds: 180), margin: const EdgeInsets.symmetric(horizontal: 3),
            width: _galleryIndex == index ? 18 : 7, height: 7,
            decoration: BoxDecoration(color: _galleryIndex == index ? _brandPurple : Colors.black26, borderRadius: BorderRadius.circular(8))))),
        if (showDots && config['show_image_count'] != false) const SizedBox(height: 5),
        if (config['show_image_count'] != false) Text('${_galleryIndex + 1} / ${images.length}', style: const TextStyle(color: Colors.black54, fontSize: 11)),
      ],
    ]);
  }

  Widget _productDetails(Map<String, dynamic> config) {
    final name = (product['name'] ?? 'Product').toString();
    final titleSize = ((config['title_font_size'] ?? 24) as num).toDouble();
    final priceSize = ((config['price_font_size'] ?? 27) as num).toDouble();
    final titleColor = _color(config['title_color'], const Color(0xFF24212B));
    final textColor = _color(config['text_color'], const Color(0xFF24212B));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: _color(config['background_color'], Colors.transparent),
        borderRadius: BorderRadius.circular(((config['border_radius'] ?? 0) as num).toDouble())),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (config['show_title'] != false)
          Text(name, style: TextStyle(fontSize: titleSize, height: 1.35, fontWeight: FontWeight.w700, color: titleColor)),
        const SizedBox(height: 10),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 9, runSpacing: 5, children: [
          if (config['show_sale_price'] != false && _salePrice.isNotEmpty)
            Text(_salePrice, style: TextStyle(fontSize: priceSize, fontWeight: FontWeight.w800, color: _brandPurple)),
          if ((config['show_sale_price'] != false && _salePrice.isEmpty) || config['show_sale_price'] == false)
            Text(_currentPrice, style: TextStyle(fontSize: priceSize, fontWeight: FontWeight.w800, color: _brandPurple)),
          if (config['show_regular_price'] != false && _regularPrice.isNotEmpty && _regularPrice != _currentPrice)
            Text(_regularPrice, style: const TextStyle(fontSize: 16, color: Colors.black54, decoration: TextDecoration.lineThrough)),
          if (config['show_discount'] != false && _discountPercent > 0)
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFFE8F6EE), borderRadius: BorderRadius.circular(5)),
              child: Text('$_discountPercent% OFF', style: const TextStyle(color: Color(0xFF16734A), fontWeight: FontWeight.w800))),
        ]),
        if ((product['short_description'] ?? '').toString().trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_plainText(product['short_description']), style: TextStyle(color: textColor, height: 1.5)),
        ],
      ]),
    );
  }

  Widget _description(Map<String, dynamic> config) {
    final text = _plainText(product['description']).replaceAll(RegExp(r'\n{3,}'), '\n\n');
    final imagesInDescription = config['show_description_images'] == false ? <String>[] : _descriptionImages();
    final maxChars = ((config['description_max_chars'] as num?)?.toInt() ?? 100).clamp(20, 2000);
    final isLong = text.runes.length > maxChars;
    final visibleText = !_descriptionExpanded && isLong
        ? String.fromCharCodes(text.runes.take(maxChars)).trimRight() + '…'
        : text;
    final descriptionStyle = TextStyle(
      fontSize: ((config['text_font_size'] ?? config['description_font_size'] ?? 15) as num).toDouble(),
      height: 1.55,
      color: _color(config['text_color'], const Color(0xFF333333)),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (config['show_description'] != false && text.isNotEmpty) ...[
        Text((config['section_title'] ?? 'Product description').toString(),
          style: TextStyle(fontSize: ((config['title_font_size'] ?? 19) as num).toDouble(), fontWeight: FontWeight.w700,
            color: _color(config['title_color'], const Color(0xFF24212B)))),
        const SizedBox(height: 8),
        Text(visibleText, style: descriptionStyle),
        if (isLong)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 6)),
              onPressed: () => setState(() => _descriptionExpanded = !_descriptionExpanded),
              child: Text(_descriptionExpanded
                  ? (config['read_less_label'] ?? 'Read less').toString()
                  : (config['read_more_label'] ?? 'Read more').toString()),
            ),
          ),
      ],
      for (final src in imagesInDescription) ...[
        const SizedBox(height: 12),
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(
          src,
          fit: BoxFit.contain,
          cacheWidth: (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(320, 1600),
          gaplessPlayback: true,
          loadingBuilder: (context, child, progress) => progress == null ? child : const Padding(
            padding: EdgeInsets.all(18),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        )),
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
    final vendor = (product['vendor'] ?? product['vendor_name'] ?? product['store_name'] ?? (store is Map ? store['name'] : '') ?? '').toString();
    final rows = <MapEntry<String, String>>[
      if (config['show_sku'] != false && (product['sku'] ?? '').toString().isNotEmpty) MapEntry('SKU', product['sku'].toString()),
      if (config['show_weight'] != false && (product['weight'] ?? '').toString().isNotEmpty) MapEntry('Weight', '${product['weight']} ${product['weight_unit'] ?? ''}'.trim()),
      if (config['show_vendor'] != false && vendor.trim().isNotEmpty) MapEntry('Vendor', vendor),
      if (config['show_category'] != false && categories.isNotEmpty) MapEntry('Category', categories),
      if (config['show_stock'] != false && (product['stock_label'] ?? '').toString().trim().isNotEmpty) MapEntry('Stock', '${product['stock_label']}${product['manage_stock'] == true && product['stock_quantity'] != null ? ' · ${product['stock_quantity']} available' : ''}'),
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
      } else {
        for (final t in rates) { final label = (t['label'] ?? 'Tax').toString().trim(); final rate = (t['rate'] as num?) ?? 0; if (label.isNotEmpty && rate > 0) rows.add(MapEntry(label, '${_formatTaxRate(rate)}%')); }
        if (rates.isEmpty && (product['tax_status'] ?? '').toString().isNotEmpty) {
          final taxable = product['tax_status'] == 'taxable';
          rows.add(MapEntry('GST', taxable ? 'Taxable · rate not configured' : 'Not taxable'));
        }
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: _color(config['background_color'], const Color(0xFFF7F7FA)), borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text((config['section_title'] ?? 'Product information').toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      for (final row in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 95, child: Text(row.key, style: const TextStyle(color: Colors.black54))), Expanded(child: Text(row.value, style: const TextStyle(fontWeight: FontWeight.w600)))])),
    ]));
  }

  Color _color(dynamic value, Color fallback) {
    final raw = (value ?? '').toString().replaceFirst('#', '');
    if (raw.isEmpty) return fallback;
    final parsed = int.tryParse(raw, radix: 16);
    if (parsed == null) return fallback;
    return Color(raw.length == 6 ? 0xFF000000 | parsed : parsed);
  }

  Widget _renderSection(Map<String, dynamic> section) {
    final type = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
    final variant = (section['layout_variant'] ?? '').toString().toLowerCase();
    final config = section['properties'] is Map
      ? <String, dynamic>{...section, ...(section['properties'] as Map).map((k, v) => MapEntry(k.toString(), v))}
      : section;
    if (section['visible'] == false || config['enabled'] == false) return const SizedBox.shrink();
    if (type.contains('gallery') || variant == 'gallery') return config['show_gallery'] == false ? const SizedBox.shrink() : _gallery(config);
    if (type.contains('description') || variant == 'description') return _description(config);
    if (type.contains('attributes') || variant == 'attributes') return _attributes(config);
    if (type.contains('details') || variant == 'details' || config['product_detail_component'] == true) return _productDetails(config);
    // Legacy Product List/Grid/Slider components on the Product page represent
    // the combined detail block so older published documents remain usable.
    if (type.startsWith('product') || type == 'product_grid' || type == 'product_carousel' || type == 'product_list') {
      return _productDetails(config);
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final name = (product['name'] ?? 'Product').toString();
    final sections = widget.designerSections.where((s) => s['visible'] != false).toList();
    final effectiveSections = List<Map<String, dynamic>>.from(sections);
    bool hasSection(String token) => effectiveSections.any((section) {
      final type = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
      final variant = (section['layout_variant'] ?? '').toString().toLowerCase();
      return type.contains(token) || variant == token.replaceFirst('product_', '');
    });
    // A legacy Product page may contain only one Product component. Preserve it,
    // but append the missing native detail blocks so description/specifications
    // are not silently lost when the document predates the split sections.
    if (!hasSection('product_gallery')) effectiveSections.insert(0, {'designer_component_type': 'product_gallery', 'layout_variant': 'gallery', 'properties': <String, dynamic>{}});
    final hasDetailBlock = effectiveSections.any((section) {
      final type = (section['designer_component_type'] ?? section['type'] ?? '').toString().toLowerCase();
      final variant = (section['layout_variant'] ?? '').toString().toLowerCase();
      final properties = section['properties'] is Map ? section['properties'] as Map : const {};
      final explicitDetails = properties['product_detail_component'] == true &&
          !type.contains('gallery') && !type.contains('description') && !type.contains('attributes') &&
          !const ['gallery','description','attributes'].contains(variant);
      return type.contains('details') || variant == 'details' || explicitDetails ||
          (type.startsWith('product') && !type.contains('gallery') && !type.contains('description') && !type.contains('attributes'));
    });
    if (!hasDetailBlock) effectiveSections.add({'designer_component_type': 'product_details', 'layout_variant': 'details', 'properties': <String, dynamic>{}});
    if (!hasSection('product_description')) effectiveSections.add({'designer_component_type': 'product_description', 'layout_variant': 'description', 'properties': <String, dynamic>{}});
    if (!hasSection('product_attributes')) effectiveSections.add({'designer_component_type': 'product_attributes', 'layout_variant': 'attributes', 'properties': <String, dynamic>{}});
    return Scaffold(
      appBar: widget.appBar ?? AppBar(
        title: const Text('Product details'),
        actions: [
          if (widget.showWishlistAction && _sectionConfig('product_details')['show_wishlist'] != false)
            IconButton(onPressed: widget.onWishlist, icon: Icon(widget.isWishlisted ? Icons.favorite : Icons.favorite_border, color: widget.isWishlisted ? Colors.red : null)),
          if (widget.showShareAction && _sectionConfig('product_details')['show_share'] != false)
            IconButton(onPressed: () => Share.share('$name\\n${product['permalink'] ?? ''}'), icon: const Icon(Icons.share_outlined)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          for (final section in effectiveSections) Padding(
            padding: EdgeInsets.only(bottom: ((section['properties'] is Map ? (section['properties'] as Map)['margin_bottom'] : null) as num?)?.toDouble() ?? 14),
            child: _renderSection(section),
          ),
        ],
      ),
      floatingActionButton: widget.floatingActionButton,
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Row(children: [
            if (_sectionConfig('product_details')['show_add_to_cart'] != false)
              Expanded(child: OutlinedButton.icon(onPressed: widget.onAddToCart, icon: const Icon(Icons.shopping_cart_outlined), label: const Text('ADD TO CART'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)))),
            if (_sectionConfig('product_details')['show_add_to_cart'] != false && _sectionConfig('product_details')['show_buy_now'] != false) const SizedBox(width: 10),
            if (_sectionConfig('product_details')['show_buy_now'] != false)
              Expanded(child: FilledButton(onPressed: widget.onBuyNow, style: FilledButton.styleFrom(backgroundColor: _brandPurple, minimumSize: const Size(0, 54)), child: const Text('BUY NOW'))),
          ]),
        ),
      ),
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
