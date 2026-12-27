import 'dart:async';

import 'package:flutter/material.dart';

/// Native ARK Ads Slider. WordPress decides campaign eligibility; the widget
/// renders only the campaign/custom/random/trending products in its feed.
class AdsSliderComponent extends StatefulWidget {
  const AdsSliderComponent({
    super.key,
    required this.config,
    this.campaigns = const <Map<String, dynamic>>[],
    this.trendingProducts = const <Map<String, dynamic>>[],
    this.customProducts = const <Map<String, dynamic>>[],
    this.randomProducts = const <Map<String, dynamic>>[],
    this.onProductTap,
    this.preview = false,
    this.applySectionLayout = true,
  });

  final Map<String, dynamic> config;
  final List<Map<String, dynamic>> campaigns;
  final List<Map<String, dynamic>> trendingProducts;
  final List<Map<String, dynamic>> customProducts;
  final List<Map<String, dynamic>> randomProducts;
  final ValueChanged<Map<String, dynamic>>? onProductTap;
  final bool preview;
  /// Product Details and Designer live preview already apply their own outer
  /// section wrapper. The Home/search page renderer lets this widget apply it.
  final bool applySectionLayout;

  @override
  State<AdsSliderComponent> createState() => _AdsSliderComponentState();
}

class _AdsSliderComponentState extends State<AdsSliderComponent>
    with WidgetsBindingObserver {
  PageController? _controller;
  Timer? _timer;
  int _index = 0;
  bool _userInteracting = false;

  Color _color(dynamic raw, Color fallback) {
    final value = (raw ?? '').toString().trim().replaceFirst('#', '');
    if (value.isEmpty) return fallback;
    if (value.toLowerCase() == 'transparent') return Colors.transparent;
    final parsed = int.tryParse(value, radix: 16);
    if (parsed == null) return fallback;
    if (value.length == 6) return Color(0xFF000000 | parsed);
    if (value.length == 8) return Color(parsed);
    return fallback;
  }

  double _number(String key, double fallback, {double min = 0, double max = 10000}) {
    final value = widget.config[key];
    final parsed = value is num ? value.toDouble() : double.tryParse((value ?? '').toString());
    return (parsed ?? fallback).clamp(min, max).toDouble();
  }

  bool _flag(String key, {bool fallback = true}) => widget.config[key] is bool
      ? widget.config[key] as bool
      : fallback;

  double _viewportFraction(BuildContext context) {
    // The page itself is full width; this controls only how much of the
    // neighbouring card peeks into the viewport. Keep a generous default on
    // phones, but allow wider cards on tablets.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = _number('promo_card_width', screenWidth - 32, min: 240, max: 1200);
    return (width / screenWidth).clamp(.72, 1.0).toDouble();
  }

  List<Map<String, dynamic>> get _cards {
    final selectedIds = (widget.config['campaign_ids'] as List? ?? const [])
        .map((entry) => int.tryParse(entry.toString()) ?? 0)
        .where((id) => id > 0).toSet();
    final filterSelected = widget.config['use_all_campaigns'] == false;
    final result = <Map<String, dynamic>>[];

    for (final campaign in widget.campaigns) {
      final campaignId = int.tryParse(
            (campaign['campaign_id'] ?? campaign['id'] ?? '').toString(),
          ) ?? 0;
      if (filterSelected && (selectedIds.isEmpty || !selectedIds.contains(campaignId))) {
        continue;
      }
      final products = campaign['products'] is List
          ? (campaign['products'] as List).whereType<Map>()
          : const <Map>[];
      for (final rawProduct in products) {
        result.add({
          ...Map<String, dynamic>.from(rawProduct),
          'campaign_id': campaignId,
          'campaign_heading': campaign['heading'] ?? campaign['title'] ?? '',
          'card_kind': 'sponsored',
        });
      }
    }

    if (_flag('show_custom_products', fallback: widget.customProducts.isNotEmpty)) {
      for (final product in widget.customProducts) {
        result.add({...product, 'card_kind': 'custom'});
      }
    }
    if (_flag('show_trending_items', fallback: widget.trendingProducts.isNotEmpty)) {
      for (final product in widget.trendingProducts) {
        result.add({...product, 'card_kind': 'trending'});
      }
    }
    if (_flag('include_random_products', fallback: widget.randomProducts.isNotEmpty)) {
      for (final product in widget.randomProducts) {
        result.add({...product, 'card_kind': 'random'});
      }
    }
    final limit = _number('fixed_grid_view_count', 24, min: 1, max: 60).toInt();
    return result.take(limit).toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final fraction = _viewportFraction(context);
    if (_controller == null) {
      _controller = PageController(viewportFraction: fraction);
      _restartTimer();
    } else if ((_controller!.viewportFraction - fraction).abs() > .01) {
      final oldPage = _controller!.hasClients
          ? (_controller!.page ?? 0).round()
          : _index;
      _controller!.dispose();
      _controller = PageController(initialPage: oldPage, viewportFraction: fraction);
    }
  }

  @override
  void didUpdateWidget(covariant AdsSliderComponent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final widthChanged = oldWidget.config['promo_card_width'] != widget.config['promo_card_width'];
    if (oldWidget.config['promo_autoplay'] != widget.config['promo_autoplay'] ||
        oldWidget.config['show_arrows'] != widget.config['show_arrows'] ||
        oldWidget.config['show_dots'] != widget.config['show_dots'] ||
        oldWidget.config['promo_interval_ms'] != widget.config['promo_interval_ms'] ||
        oldWidget.config['use_campaign_speed'] != widget.config['use_campaign_speed'] ||
        widthChanged ||
        oldWidget.config['campaign_ids'] != widget.config['campaign_ids'] ||
        oldWidget.config['use_all_campaigns'] != widget.config['use_all_campaigns'] ||
        oldWidget.config['ads_style'] != widget.config['ads_style'] ||
        oldWidget.campaigns != widget.campaigns ||
        oldWidget.trendingProducts != widget.trendingProducts ||
        oldWidget.customProducts != widget.customProducts ||
        oldWidget.randomProducts != widget.randomProducts) {
      _index = 0;
      if (widthChanged) {
        final previous = _controller;
        _controller = PageController(viewportFraction: _viewportFraction(context));
        previous?.dispose();
      } else if (_controller?.hasClients == true) {
        _controller!.jumpToPage(0);
      }
      _restartTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _restartTimer();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_flag('promo_autoplay') || _cards.length < 2) return;
    var interval = _number('promo_interval_ms', 3500, min: 1200, max: 30000).toInt();
    if (_flag('use_campaign_speed') && widget.campaigns.isNotEmpty) {
      final firstSpeed = widget.campaigns.first['speed'];
      if (firstSpeed is num) interval = firstSpeed.toInt().clamp(0, 15000);
    }
    // The standalone Promo Slider plugin defines speed 0 as auto-slide OFF.
    if (interval <= 0) return;
    _timer = Timer.periodic(Duration(milliseconds: interval), (_) {
      final controller = _controller;
      if (!mounted || _userInteracting || controller == null || !controller.hasClients) return;
      final next = (_index + 1) % _cards.length;
      controller.animateToPage(next,
          duration: const Duration(milliseconds: 420), curve: Curves.easeInOut);
    });
  }

  String _plain(dynamic value) {
    var text = (value ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), ' ');
    const entities = <String, String>{
      '&nbsp;': ' ',
      '&#160;': ' ',
      '&amp;': '&',
      '&quot;': '"',
      '&#039;': "'",
      '&apos;': "'",
      '&lt;': '<',
      '&gt;': '>',
      '&#8377;': '₹',
      '&#x20B9;': '₹',
      '&#X20B9;': '₹',
      '&euro;': '€',
      '&pound;': '£',
      '&dollar;': r'$',
    };
    entities.forEach((entity, decoded) {
      text = text.replaceAll(entity, decoded);
    });
    text = text.replaceAllMapped(RegExp(r'&#(\\d+);'), (match) {
      final code = int.tryParse(match.group(1) ?? '');
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
      final code = int.tryParse(match.group(1) ?? '', radix: 16);
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    return text.replaceAll(RegExp(r'\\s+'), ' ').trim();
  }

  int _discount(Map<String, dynamic> product) {
    final declared = int.tryParse((product['discount_percent'] ?? '').toString());
    if (declared != null) return declared.clamp(0, 100);
    final regular = double.tryParse((product['regular_price'] ?? '').toString()) ?? 0;
    final sale = double.tryParse((product['sale_price'] ?? product['price'] ?? '').toString()) ?? 0;
    if (regular <= sale || regular <= 0) return 0;
    return (((regular - sale) / regular) * 100).round().clamp(0, 100);
  }

  String _kindLabel(String kind) => switch (kind) {
    'custom' => (widget.config['custom_product_label'] ?? 'PICKED').toString(),
    'random' => (widget.config['random_product_label'] ?? 'MORE').toString(),
    'trending' => (widget.config['trending_label'] ?? 'TRENDING').toString(),
    _ => (widget.config['ad_label'] ?? 'AD').toString(),
  };

  Widget _card(Map<String, dynamic> product) {
    final kind = (product['card_kind'] ?? 'sponsored').toString();
    final sponsored = kind == 'sponsored';
    final title = _plain(product['name'] ?? product['title']);
    final image = (product['image'] ?? product['image_url'] ??
        (product['images'] is List && (product['images'] as List).isNotEmpty
            ? ((product['images'] as List).first is Map
                ? ((product['images'] as List).first as Map)['src'] : '')
            : '')).toString();
    final cardHeight = _number('promo_card_height', 144, min: 112, max: 240);
    final imageSize = _number('promo_image_size', 104, min: 72, max: 220)
        .clamp(64, cardHeight).toDouble();
    final background = _color(widget.config['promo_card_background'] ?? widget.config['card_background'], Colors.white);
    final badgeBg = _color(widget.config['promo_badge_background'], const Color(0xFF51408F));
    final badgeText = _color(widget.config['promo_badge_text'], Colors.white);
    final priceColor = _color(widget.config['promo_price_color'] ?? widget.config['price_color'], const Color(0xFF16734A));
    final titleColor = _color(widget.config['product_title_color'] ?? widget.config['text_color'] ?? widget.config['title_color'], const Color(0xFF24212B));
    final discount = _discount(product);
    final current = _price(product, sale: true).isNotEmpty
        ? _price(product, sale: true)
        : _price(product, sale: false);
    final regular = _price(product, sale: false);
    final showImage = _flag('show_product_image');
    final showTitle = _flag('show_product_title');
    final showPrice = _flag('show_product_price');
    final showBadge = _flag('show_ad_badge') || !sponsored;
    final showDiscount = _flag('show_discount') && discount > 0;
    final showOriginal = _flag('show_original_price') && regular.isNotEmpty && regular != current;
    final adsStyle = (widget.config['ads_style'] ?? 'premium').toString();
    final radius = _number('border_radius', adsStyle == 'minimal' ? 8 : adsStyle == 'compact' ? 10 : 16, min: 0, max: 36);
    final cardElevation = _number('elevation', adsStyle == 'minimal' ? 0 : adsStyle == 'compact' ? 1 : 3, min: 0, max: 12);
    final borderColor = _color(
      widget.config['card_border_color'],
      adsStyle == 'minimal' ? const Color(0xFFE2E3E8) : const Color(0x1A51408F),
    );
    final innerHorizontal = _number('card_padding_horizontal', adsStyle == 'compact' ? 7 : 10, min: 0, max: 40);
    final innerVertical = _number('card_padding_vertical', adsStyle == 'compact' ? 5 : 8, min: 0, max: 40);

    return Material(
      key: ValueKey('ads-slider-product-card-${product['id'] ?? title}-$kind'),
      color: background,
      elevation: cardElevation,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: borderColor, width: adsStyle == 'minimal' ? 1 : .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onProductTap == null
            ? null
            : () => widget.onProductTap!(Map<String, dynamic>.from(product)),
        child: SizedBox(
          height: cardHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showImage)
                SizedBox(
                  width: imageSize,
                  height: cardHeight,
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(
                      color: _color(widget.config['image_background_color'], Colors.white),
                      child: image.startsWith('http')
                          ? Image.network(
                              image,
                              width: imageSize,
                              height: cardHeight,
                              fit: (widget.config['promo_image_fit'] ?? 'contain') == 'cover'
                                  ? BoxFit.cover : BoxFit.contain,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.high,
                              errorBuilder: (_, __, ___) => const Center(
                                child: Icon(Icons.broken_image_outlined),
                              ),
                            )
                          : const Center(child: Icon(Icons.shopping_bag_outlined, size: 34)),
                    ),
                    if (showBadge)
                      Positioned(left: 5, top: 5, child: DecoratedBox(
                        decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(20)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          child: Text(_kindLabel(kind), maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: badgeText, fontSize: 9, fontWeight: FontWeight.w800)),
                        ),
                      )),
                  ]),
                ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: innerHorizontal,
                    vertical: innerVertical,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (sponsored && _flag('show_campaign_heading') &&
                          (product['campaign_heading'] ?? '').toString().trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text((product['campaign_heading'] ?? '').toString(),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _color(widget.config['campaign_heading_color'], const Color(0xFF51408F)),
                              fontSize: _number('campaign_heading_font_size', 11, min: 8, max: 20),
                              fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                              fontWeight: FontWeight.w800)),
                        ),
                      if (showTitle)
                        Text(title.isEmpty ? 'Product' : title,
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: titleColor,
                            fontSize: _number('product_title_font_size', 14, min: 10, max: 24),
                            fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                            letterSpacing: _number('letter_spacing', 0, min: 0, max: 20),
                            wordSpacing: _number('word_spacing', 0, min: 0, max: 30),
                            fontWeight: FontWeight.w700)),
                      if (showPrice || showDiscount || showOriginal) ...[
                        const SizedBox(height: 5),
                        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 7, runSpacing: 4, children: [
                          if (showPrice && current.isNotEmpty)
                            Text(current, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: priceColor, fontWeight: FontWeight.w900,
                                fontSize: _number('price_font_size', 16, min: 10, max: 26),
                                fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString())),
                          if (showOriginal)
                            Text(regular, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.black45, fontSize: 10,
                                decoration: TextDecoration.lineThrough)),
                          if (showDiscount)
                            DecoratedBox(
                              decoration: BoxDecoration(color: _color(widget.config['discount_background_color'], const Color(0xFFE8F6EE)),
                                borderRadius: BorderRadius.circular(6)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                child: Text('$discount% OFF', style: TextStyle(
                                  color: _color(widget.config['discount_text_color'], const Color(0xFF16734A)),
                                  fontSize: 10, fontWeight: FontWeight.w800)),
                              ),
                            ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.config['show_product_arrow'] == true)
                const Padding(padding: EdgeInsets.only(right: 10), child: Icon(Icons.chevron_right_rounded, color: Colors.black38)),
            ],
          ),
        ),
      ),
    );
  }

  EdgeInsets _edgeInsets(String prefix, {double fallback = 0}) => EdgeInsets.fromLTRB(
    _number('${prefix}_left', fallback, min: 0, max: 100),
    _number('${prefix}_top', fallback, min: 0, max: 100),
    _number('${prefix}_right', fallback, min: 0, max: 100),
    _number('${prefix}_bottom', fallback, min: 0, max: 100),
  );

  Widget _content(List<Map<String, dynamic>> cards) {
    final heading = (widget.config['title'] ?? 'Ads Sliders').toString();
    // Home renderer owns the shell here; Product Details and Designer preview
    // already draw the title outside this widget.
    final showHeading = widget.applySectionLayout && _flag('show_title') && heading.trim().isNotEmpty;
    final cardHeight = _number('promo_card_height', 144, min: 112, max: 240);
    final gap = _number('cross_axis_spacing', 10, min: 0, max: 40);
    final controller = _controller!;
    if (cards.isEmpty) {
      if (!widget.preview) return const SizedBox.shrink();
      return Container(
        height: cardHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _color(widget.config['promo_card_background'], const Color(0xFFF7F4FB)),
          borderRadius: BorderRadius.circular(_number('border_radius', 14, min: 0, max: 36)),
        ),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.campaign_outlined, color: Color(0xFF51408F)),
          SizedBox(width: 8),
          Flexible(child: Text('Ads preview · active or selected products appear here')),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (showHeading)
        Padding(
          padding: EdgeInsets.only(bottom: _number('title_bottom_spacing', 8, min: 0, max: 40)),
          child: Row(children: [
            Expanded(child: Text(heading, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _color(widget.config['title_color'] ?? widget.config['text_color'], const Color(0xFF24212B)),
                fontSize: _number('title_font_size', 18, min: 10, max: 32),
                fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                letterSpacing: _number('letter_spacing', 0, min: 0, max: 20),
                wordSpacing: _number('word_spacing', 0, min: 0, max: 30),
                fontWeight: (widget.config['title_font_weight'] ?? 'bold') == 'normal'
                    ? FontWeight.normal
                    : (widget.config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                fontStyle: widget.config['italic'] == true ? FontStyle.italic : FontStyle.normal,
              ))),
            if (_flag('show_arrows', fallback: false) && cards.length > 1) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Previous ad',
                onPressed: () => controller.previousPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Next ad',
                onPressed: () => controller.nextPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ]),
        ),
      if (!showHeading && _flag('show_arrows', fallback: false) && cards.length > 1)
        Align(
          alignment: Alignment.centerRight,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Previous ad',
              onPressed: () => controller.previousPage(
                duration: const Duration(milliseconds: 260), curve: Curves.easeOut,
              ),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Next ad',
              onPressed: () => controller.nextPage(
                duration: const Duration(milliseconds: 260), curve: Curves.easeOut,
              ),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ]),
        ),
      SizedBox(
        height: cardHeight,
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            if (event is ScrollStartNotification && event.dragDetails != null) {
              _userInteracting = true;
              _timer?.cancel();
            } else if (event is ScrollEndNotification) {
              _userInteracting = false;
              _restartTimer();
            }
            return false;
          },
          child: PageView.builder(
            controller: controller,
            itemCount: cards.length,
            onPageChanged: (value) => setState(() => _index = value),
            itemBuilder: (context, index) => Padding(
              padding: EdgeInsets.only(right: gap),
              child: _card(cards[index]),
            ),
          ),
        ),
      ),
      if (_flag('show_dots') && cards.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 7),
          child: Row(mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(cards.length, (index) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: _index == index ? 18 : 6, height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: _index == index ? _color(widget.config['title_color'], const Color(0xFF51408F)) : Colors.black26,
                borderRadius: BorderRadius.circular(8)),
            ))),
        ),
    ]);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    if ((!_flag('ads_enabled') || !_flag('enabled')) && !widget.preview) return const SizedBox.shrink();
    final content = _content(cards);
    if (!widget.applySectionLayout) return content;

    final margin = _edgeInsets('margin');
    final padding = _edgeInsets('padding');
    final screenWidth = MediaQuery.sizeOf(context).width;
    final rawWidth = widget.config['width_pct'] ?? widget.config['width'];
    final valueWidth = rawWidth is num ? rawWidth.toDouble() : double.tryParse((rawWidth ?? '1').toString()) ?? 100;
    final widthFactor = (valueWidth > 1 ? valueWidth / 100 : valueWidth).clamp(.1, 1.0).toDouble();
    // Keep the section at the available screen width by default. Card width is
    // only the PageView item width and must not shrink the section wrapper.
    final availableWidth = (screenWidth - margin.horizontal).clamp(0.0, screenWidth).toDouble();
    final fullWidthByDefault = rawWidth == null;
    final sectionWidth = availableWidth * (fullWidthByDefault ? 1.0 : widthFactor);
    final backgroundColor = _color(widget.config['background_color'] ?? widget.config['section_background'], Colors.transparent);
    final backgroundImage = (widget.config['background_image_url'] ?? '').toString();
    final decoration = BoxDecoration(
      color: backgroundImage.isNotEmpty ? Colors.transparent : backgroundColor,
      image: backgroundImage.startsWith('http')
          ? DecorationImage(image: NetworkImage(backgroundImage), fit: BoxFit.cover)
          : null,
      borderRadius: BorderRadius.circular(_number('border_radius', 0, min: 0, max: 48)),
    );
    return Align(
      alignment: switch ((widget.config['alignment'] ?? 'stretch').toString()) {
        'center' => Alignment.center,
        'right' => Alignment.centerRight,
        'left' => Alignment.centerLeft,
        _ => Alignment.center,
      },
      child: Container(
        width: sectionWidth,
        margin: margin,
        padding: padding,
        decoration: decoration,
        child: content,
      ),
    );
  }
}
,
    };
    entities.forEach((entity, replacement) {
      text = text.replaceAll(entity, replacement);
    });
    // Decode any remaining numeric entities (decimal and hexadecimal).
    text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
      final code = int.tryParse(match.group(1) ?? '');
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
      final code = int.tryParse(match.group(1) ?? '', radix: 16);
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _price(Map<String, dynamic> product, {required bool sale}) {
    final candidate = sale
        ? (product['sale_price'] ?? product['price'] ?? '')
        : (product['regular_price'] ?? product['price'] ?? '');
    final raw = _plain(candidate);
    final numeric = raw.replaceAll(',', '');
    final parsed = double.tryParse(numeric);
    if (parsed != null) {
      final currency = _plain(product['currency_symbol'] ?? '₹');
      final decimals = parsed == parsed.roundToDouble() ? 2 : 2;
      return '$currency${parsed.toStringAsFixed(decimals)}';
    }
    // A preformatted HTML price may already contain a currency symbol. Never
    // prepend another currency symbol to it.
    final htmlPrice = _plain(product['price_html']);
    if (htmlPrice.isNotEmpty) return htmlPrice;
    if (raw.isNotEmpty) return raw;
    return '';
  }

  int _discount(Map<String, dynamic> product) {
    final declared = int.tryParse((product['discount_percent'] ?? '').toString());
    if (declared != null) return declared.clamp(0, 100);
    final regular = double.tryParse((product['regular_price'] ?? '').toString()) ?? 0;
    final sale = double.tryParse((product['sale_price'] ?? product['price'] ?? '').toString()) ?? 0;
    if (regular <= sale || regular <= 0) return 0;
    return (((regular - sale) / regular) * 100).round().clamp(0, 100);
  }

  String _kindLabel(String kind) => switch (kind) {
    'custom' => (widget.config['custom_product_label'] ?? 'PICKED').toString(),
    'random' => (widget.config['random_product_label'] ?? 'MORE').toString(),
    'trending' => (widget.config['trending_label'] ?? 'TRENDING').toString(),
    _ => (widget.config['ad_label'] ?? 'AD').toString(),
  };

  Widget _card(Map<String, dynamic> product) {
    final kind = (product['card_kind'] ?? 'sponsored').toString();
    final sponsored = kind == 'sponsored';
    final title = _plain(product['name'] ?? product['title']);
    final image = (product['image'] ?? product['image_url'] ??
        (product['images'] is List && (product['images'] as List).isNotEmpty
            ? ((product['images'] as List).first is Map
                ? ((product['images'] as List).first as Map)['src'] : '')
            : '')).toString();
    final cardHeight = _number('promo_card_height', 144, min: 112, max: 240);
    final imageSize = _number('promo_image_size', 104, min: 72, max: 220)
        .clamp(64, cardHeight - 16).toDouble();
    final background = _color(widget.config['promo_card_background'] ?? widget.config['card_background'], Colors.white);
    final badgeBg = _color(widget.config['promo_badge_background'], const Color(0xFF51408F));
    final badgeText = _color(widget.config['promo_badge_text'], Colors.white);
    final priceColor = _color(widget.config['promo_price_color'] ?? widget.config['price_color'], const Color(0xFF16734A));
    final titleColor = _color(widget.config['product_title_color'] ?? widget.config['text_color'] ?? widget.config['title_color'], const Color(0xFF24212B));
    final discount = _discount(product);
    final current = _price(product, sale: true).isNotEmpty
        ? _price(product, sale: true)
        : _price(product, sale: false);
    final regular = _price(product, sale: false);
    final showImage = _flag('show_product_image');
    final showTitle = _flag('show_product_title');
    final showPrice = _flag('show_product_price');
    final showBadge = _flag('show_ad_badge') || !sponsored;
    final showDiscount = _flag('show_discount') && discount > 0;
    final showOriginal = _flag('show_original_price') && regular.isNotEmpty && regular != current;
    final adsStyle = (widget.config['ads_style'] ?? 'premium').toString();
    final radius = _number('border_radius', adsStyle == 'minimal' ? 8 : adsStyle == 'compact' ? 10 : 16, min: 0, max: 36);
    final cardElevation = _number('elevation', adsStyle == 'minimal' ? 0 : adsStyle == 'compact' ? 1 : 2, min: 0, max: 12);

    return Material(
      key: ValueKey('ads-slider-product-card-${product['id'] ?? title}-$kind'),
      color: background,
      elevation: cardElevation,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onProductTap == null
            ? null
            : () => widget.onProductTap!(Map<String, dynamic>.from(product)),
        child: SizedBox(
          height: cardHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showImage)
                SizedBox(
                  width: imageSize,
                  height: cardHeight,
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(
                      color: _color(widget.config['image_background_color'], const Color(0xFFF5F3F8)),
                      child: image.startsWith('http')
                          ? Image.network(image, fit: (widget.config['promo_image_fit'] ?? 'contain') == 'cover' ? BoxFit.cover : BoxFit.contain, gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)))
                          : const Center(child: Icon(Icons.shopping_bag_outlined, size: 34)),
                    ),
                    if (showBadge)
                      Positioned(left: 5, top: 5, child: DecoratedBox(
                        decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(20)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          child: Text(_kindLabel(kind), maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: badgeText, fontSize: 9, fontWeight: FontWeight.w800)),
                        ),
                      )),
                  ]),
                ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: _number('card_padding_horizontal', 12, min: 0, max: 40),
                    vertical: _number('card_padding_vertical', 10, min: 0, max: 40),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (sponsored && _flag('show_campaign_heading') &&
                          (product['campaign_heading'] ?? '').toString().trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text((product['campaign_heading'] ?? '').toString(),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _color(widget.config['campaign_heading_color'], const Color(0xFF51408F)),
                              fontSize: _number('campaign_heading_font_size', 11, min: 8, max: 20),
                              fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                              fontWeight: FontWeight.w800)),
                        ),
                      if (showTitle)
                        Text(title.isEmpty ? 'Product' : title,
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: titleColor,
                            fontSize: _number('product_title_font_size', 14, min: 10, max: 24),
                            fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                            letterSpacing: _number('letter_spacing', 0, min: 0, max: 20),
                            wordSpacing: _number('word_spacing', 0, min: 0, max: 30),
                            fontWeight: FontWeight.w700)),
                      if (showPrice || showDiscount || showOriginal) ...[
                        const SizedBox(height: 5),
                        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 7, runSpacing: 4, children: [
                          if (showPrice && current.isNotEmpty)
                            Text(current, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: priceColor, fontWeight: FontWeight.w900,
                                fontSize: _number('price_font_size', 16, min: 10, max: 26),
                                fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString())),
                          if (showOriginal)
                            Text(regular, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.black45, fontSize: 10,
                                decoration: TextDecoration.lineThrough)),
                          if (showDiscount)
                            DecoratedBox(
                              decoration: BoxDecoration(color: _color(widget.config['discount_background_color'], const Color(0xFFE8F6EE)),
                                borderRadius: BorderRadius.circular(6)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                child: Text('$discount% OFF', style: TextStyle(
                                  color: _color(widget.config['discount_text_color'], const Color(0xFF16734A)),
                                  fontSize: 10, fontWeight: FontWeight.w800)),
                              ),
                            ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.config['show_product_arrow'] == true)
                const Padding(padding: EdgeInsets.only(right: 10), child: Icon(Icons.chevron_right_rounded, color: Colors.black38)),
            ],
          ),
        ),
      ),
    );
  }

  EdgeInsets _edgeInsets(String prefix, {double fallback = 0}) => EdgeInsets.fromLTRB(
    _number('${prefix}_left', fallback, min: 0, max: 100),
    _number('${prefix}_top', fallback, min: 0, max: 100),
    _number('${prefix}_right', fallback, min: 0, max: 100),
    _number('${prefix}_bottom', fallback, min: 0, max: 100),
  );

  Widget _content(List<Map<String, dynamic>> cards) {
    final heading = (widget.config['title'] ?? 'Ads Sliders').toString();
    // Home renderer owns the shell here; Product Details and Designer preview
    // already draw the title outside this widget.
    final showHeading = widget.applySectionLayout && _flag('show_title') && heading.trim().isNotEmpty;
    final cardHeight = _number('promo_card_height', 144, min: 112, max: 240);
    final gap = _number('cross_axis_spacing', 10, min: 0, max: 40);
    final controller = _controller!;
    if (cards.isEmpty) {
      if (!widget.preview) return const SizedBox.shrink();
      return Container(
        height: cardHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _color(widget.config['promo_card_background'], const Color(0xFFF7F4FB)),
          borderRadius: BorderRadius.circular(_number('border_radius', 14, min: 0, max: 36)),
        ),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.campaign_outlined, color: Color(0xFF51408F)),
          SizedBox(width: 8),
          Flexible(child: Text('Ads preview · active or selected products appear here')),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (showHeading)
        Padding(
          padding: EdgeInsets.only(bottom: _number('title_bottom_spacing', 8, min: 0, max: 40)),
          child: Row(children: [
            Expanded(child: Text(heading, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _color(widget.config['title_color'] ?? widget.config['text_color'], const Color(0xFF24212B)),
                fontSize: _number('title_font_size', 18, min: 10, max: 32),
                fontFamily: (widget.config['font_family'] ?? '').toString().isEmpty ? null : widget.config['font_family'].toString(),
                letterSpacing: _number('letter_spacing', 0, min: 0, max: 20),
                wordSpacing: _number('word_spacing', 0, min: 0, max: 30),
                fontWeight: (widget.config['title_font_weight'] ?? 'bold') == 'normal'
                    ? FontWeight.normal
                    : (widget.config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                fontStyle: widget.config['italic'] == true ? FontStyle.italic : FontStyle.normal,
              ))),
            if (_flag('show_arrows', fallback: false) && cards.length > 1) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Previous ad',
                onPressed: () => controller.previousPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Next ad',
                onPressed: () => controller.nextPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ]),
        ),
      SizedBox(
        height: cardHeight,
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            if (event is ScrollStartNotification && event.dragDetails != null) {
              _userInteracting = true;
              _timer?.cancel();
            } else if (event is ScrollEndNotification) {
              _userInteracting = false;
              _restartTimer();
            }
            return false;
          },
          child: PageView.builder(
            controller: controller,
            itemCount: cards.length,
            onPageChanged: (value) => setState(() => _index = value),
            itemBuilder: (context, index) => Padding(
              padding: EdgeInsets.only(right: gap),
              child: _card(cards[index]),
            ),
          ),
        ),
      ),
      if (_flag('show_dots') && cards.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 7),
          child: Row(mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(cards.length, (index) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: _index == index ? 18 : 6, height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: _index == index ? _color(widget.config['title_color'], const Color(0xFF51408F)) : Colors.black26,
                borderRadius: BorderRadius.circular(8)),
            ))),
        ),
    ]);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    if ((!_flag('ads_enabled') || !_flag('enabled')) && !widget.preview) return const SizedBox.shrink();
    final content = _content(cards);
    if (!widget.applySectionLayout) return content;

    final margin = _edgeInsets('margin');
    final padding = _edgeInsets('padding');
    final screenWidth = MediaQuery.sizeOf(context).width;
    final rawWidth = widget.config['width_pct'] ?? widget.config['width'];
    final valueWidth = rawWidth is num ? rawWidth.toDouble() : double.tryParse((rawWidth ?? '1').toString()) ?? 1;
    final widthFactor = (valueWidth > 1 ? valueWidth / 100 : valueWidth).clamp(.1, 1.0).toDouble();
    final availableWidth = (screenWidth - margin.horizontal).clamp(0.0, screenWidth).toDouble();
    final backgroundColor = _color(widget.config['background_color'] ?? widget.config['section_background'], Colors.transparent);
    final backgroundImage = (widget.config['background_image_url'] ?? '').toString();
    final decoration = BoxDecoration(
      color: backgroundImage.isNotEmpty ? Colors.transparent : backgroundColor,
      image: backgroundImage.startsWith('http')
          ? DecorationImage(image: NetworkImage(backgroundImage), fit: BoxFit.cover)
          : null,
      borderRadius: BorderRadius.circular(_number('border_radius', 0, min: 0, max: 48)),
    );
    return Align(
      alignment: switch ((widget.config['alignment'] ?? 'stretch').toString()) {
        'center' => Alignment.center,
        'right' => Alignment.centerRight,
        'left' => Alignment.centerLeft,
        _ => Alignment.center,
      },
      child: Container(
        width: availableWidth * widthFactor,
        margin: margin,
        padding: padding,
        decoration: decoration,
        child: content,
      ),
    );
  }
}
