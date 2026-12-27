import 'dart:async';
import 'package:flutter/material.dart';

/// Native ARK Ads Slider. Campaign eligibility is decided by WordPress; this
/// widget only renders the feed returned by the bridge and never invents ads.
class AdsSliderComponent extends StatefulWidget {
  const AdsSliderComponent({
    super.key,
    required this.config,
    this.campaigns = const <Map<String, dynamic>>[],
    this.trendingProducts = const <Map<String, dynamic>>[],
    this.onProductTap,
    this.preview = false,
  });

  final Map<String, dynamic> config;
  final List<Map<String, dynamic>> campaigns;
  final List<Map<String, dynamic>> trendingProducts;
  final ValueChanged<Map<String, dynamic>>? onProductTap;
  final bool preview;

  @override
  State<AdsSliderComponent> createState() => _AdsSliderComponentState();
}

class _AdsSliderComponentState extends State<AdsSliderComponent>
    with WidgetsBindingObserver {
  late PageController _controller;
  Timer? _timer;
  int _index = 0;
  bool _userInteracting = false;

  Color _color(dynamic raw, Color fallback) {
    final value = (raw ?? '').toString().replaceFirst('#', '');
    if (value.isEmpty) return fallback;
    final parsed = int.tryParse(value, radix: 16);
    if (parsed == null) return fallback;
    return Color(value.length == 6 ? 0xFF000000 | parsed : parsed);
  }

  List<Map<String, dynamic>> get _cards {
    final selectedIds = (widget.config['campaign_ids'] as List? ?? const [])
        .map((e) => int.tryParse(e.toString()) ?? 0)
        .where((e) => e > 0).toSet();
    final result = <Map<String, dynamic>>[];
    for (final campaign in widget.campaigns) {
      final campaignId = int.tryParse((campaign['campaign_id'] ?? campaign['id'] ?? '').toString()) ?? 0;
      if (selectedIds.isNotEmpty && !selectedIds.contains(campaignId)) continue;
      final products = campaign['products'] is List
          ? (campaign['products'] as List).whereType<Map>()
          : const <Map>[];
      for (final product in products) {
        result.add({
          ...Map<String, dynamic>.from(product),
          'campaign_id': campaignId,
          'campaign_heading': campaign['heading'] ?? '',
          'card_kind': 'sponsored',
        });
      }
    }
    if (widget.config['show_trending_items'] == true) {
      for (final product in widget.trendingProducts) {
        result.add({...product, 'card_kind': 'trending'});
      }
    }
    final limit = (widget.config['fixed_grid_view_count'] as num?)?.toInt() ?? 12;
    return result.take(limit.clamp(1, 40)).toList();
  }

  @override
  void initState() {
    super.initState();
    _controller = PageController(viewportFraction: _viewportFraction(context));
    WidgetsBinding.instance.addObserver(this);
    _restartTimer();
  }

  double _viewportFraction(BuildContext context) {
    final width = (widget.config['promo_card_width'] as num?)?.toDouble() ?? 252;
    return (width / MediaQuery.sizeOf(context).width).clamp(.35, 1.0).toDouble();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _viewportFraction(context);
    if ((_controller.viewportFraction - next).abs() > .01) {
      final oldPage = _controller.hasClients ? (_controller.page ?? 0).round() : _index;
      _controller.dispose();
      _controller = PageController(initialPage: oldPage, viewportFraction: next);
    }
  }

  @override
  void didUpdateWidget(covariant AdsSliderComponent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config['promo_autoplay'] != widget.config['promo_autoplay'] ||
        oldWidget.config['promo_interval_ms'] != widget.config['promo_interval_ms'] ||
        oldWidget.config['promo_card_width'] != widget.config['promo_card_width'] ||
        oldWidget.campaigns != widget.campaigns ||
        oldWidget.trendingProducts != widget.trendingProducts) {
      _index = 0;
      if (_controller.hasClients) _controller.jumpToPage(0);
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
    if (widget.config['promo_autoplay'] == false || _cards.length < 2) return;
    final interval = ((widget.config['promo_interval_ms'] as num?)?.toInt() ?? 3500)
        .clamp(1200, 30000);
    _timer = Timer.periodic(Duration(milliseconds: interval), (_) {
      if (!mounted || _userInteracting || !_controller.hasClients) return;
      final next = (_index + 1) % _cards.length;
      _controller.animateToPage(next,
          duration: const Duration(milliseconds: 420), curve: Curves.easeInOut);
    });
  }

  String _plain(dynamic value) => (value ?? '').toString()
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\\s+'), ' ').trim();

  String _price(Map<String, dynamic> product, {String key = 'price'}) {
    final raw = (product[key] ?? '').toString().trim();
    if (raw.isEmpty) return _plain(product['price_html']);
    if (raw.contains(RegExp(r'[^0-9.,]'))) return raw;
    final currency = (product['currency_symbol'] ?? '₹').toString();
    final parsed = double.tryParse(raw.replaceAll(',', ''));
    return parsed == null ? '$currency$raw' : '$currency${parsed.toStringAsFixed(2)}';
  }

  int _discount(Map<String, dynamic> product) {
    final declared = int.tryParse((product['discount_percent'] ?? '').toString());
    if (declared != null) return declared.clamp(0, 100);
    final regular = double.tryParse((product['regular_price'] ?? '').toString()) ?? 0;
    final sale = double.tryParse((product['sale_price'] ?? product['price'] ?? '').toString()) ?? 0;
    if (regular <= sale || regular <= 0) return 0;
    return (((regular - sale) / regular) * 100).round().clamp(0, 100);
  }

  Widget _card(Map<String, dynamic> product) {
    final sponsored = product['card_kind'] != 'trending';
    final title = _plain(product['name'] ?? product['title']);
    final image = (product['image'] ?? product['image_url'] ??
        (product['images'] is List && (product['images'] as List).isNotEmpty
            ? ((product['images'] as List).first is Map
                ? ((product['images'] as List).first as Map)['src'] : '')
            : '')).toString();
    final background = _color(widget.config['promo_card_background'], Colors.white);
    final badgeBg = _color(widget.config['promo_badge_background'], const Color(0xFF51408F));
    final badgeText = _color(widget.config['promo_badge_text'], Colors.white);
    final priceColor = _color(widget.config['promo_price_color'], const Color(0xFF16734A));
    final height = ((widget.config['promo_card_height'] as num?)?.toDouble() ?? 220)
        .clamp(150, 420).toDouble();
    final discount = _discount(product);
    final current = _price(product, key: 'sale_price').isNotEmpty
        ? _price(product, key: 'sale_price') : _price(product);
    final regular = _price(product, key: 'regular_price');
    return Material(
      color: background,
      elevation: ((widget.config['elevation'] as num?)?.toDouble() ?? 1).clamp(0, 12),
      borderRadius: BorderRadius.circular(
          ((widget.config['border_radius'] as num?)?.toDouble() ?? 16).clamp(0, 40)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onProductTap == null ? null
            : () => widget.onProductTap!(Map<String, dynamic>.from(product)),
        child: SizedBox(
          height: height,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                if (image.startsWith('http'))
                  Image.network(image, fit: BoxFit.cover, gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.image_not_supported_outlined)))
                else
                  const ColoredBox(color: Color(0xFFF0EDF6),
                      child: Center(child: Icon(Icons.shopping_bag_outlined, size: 38))),
                if ((sponsored && widget.config['show_ad_badge'] != false) ||
                    (!sponsored && widget.config['show_trending_items'] == true))
                  Positioned(left: 8, top: 8, child: DecoratedBox(
                    decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(20)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      child: Text(sponsored ? (widget.config['ad_label'] ?? 'Ad').toString() : 'TRENDING',
                          style: TextStyle(color: badgeText, fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  )),
                if (discount > 0 && widget.config['show_discount'] != false)
                  Positioned(right: 8, top: 8, child: DecoratedBox(
                    decoration: BoxDecoration(color: const Color(0xFF16734A), borderRadius: BorderRadius.circular(20)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      child: Text('$discount% OFF', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  )),
              ]),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
              ((widget.config['card_padding_horizontal'] as num?)?.toDouble() ?? 10).clamp(0, 28),
              ((widget.config['card_padding_vertical'] as num?)?.toDouble() ?? 8).clamp(0, 28),
              ((widget.config['card_padding_horizontal'] as num?)?.toDouble() ?? 10).clamp(0, 28),
              ((widget.config['card_padding_vertical'] as num?)?.toDouble() ?? 9).clamp(0, 28),
            ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (sponsored && widget.config['show_campaign_heading'] != false && (product['campaign_heading'] ?? '').toString().trim().isNotEmpty)
                  Padding(padding: const EdgeInsets.only(bottom: 3), child: Text((product['campaign_heading'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _color(widget.config['campaign_heading_color'], const Color(0xFF51408F)), fontSize: 10, fontWeight: FontWeight.w800))),
                if (widget.config['show_product_title'] != false)
                  Text(title.isEmpty ? 'Product' : title, maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _color(widget.config['title_color'], const Color(0xFF24212B)),
                          fontSize: ((widget.config['title_font_size'] as num?)?.toDouble() ?? 13).clamp(10, 22),
                          fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(child: Text(current, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: priceColor, fontWeight: FontWeight.w900, fontSize: 14))),
                  if (regular.isNotEmpty && regular != current && widget.config['show_original_price'] != false)
                    Text(regular, style: const TextStyle(color: Colors.black45, fontSize: 10,
                        decoration: TextDecoration.lineThrough)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    final heading = (widget.config['title'] ?? 'Ads & Trending').toString();
    final showHeading = widget.config['show_title'] != false && heading.trim().isNotEmpty;
    final height = ((widget.config['promo_card_height'] as num?)?.toDouble() ?? 220)
        .clamp(150, 420).toDouble();
    final gap = ((widget.config['cross_axis_spacing'] as num?)?.toDouble() ?? 12)
        .clamp(0, 40).toDouble();
    if (!widget.preview && widget.config['ads_enabled'] == false) return const SizedBox.shrink();
    if (cards.isEmpty) {
      if (!widget.preview) return const SizedBox.shrink();
      return Container(
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: _color(widget.config['promo_card_background'], const Color(0xFFF7F4FB)),
            borderRadius: BorderRadius.circular(16)),
        child: const Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.campaign_outlined, size: 34, color: Color(0xFF51408F)),
          SizedBox(height: 7),
          Text('Ads Slider preview · active campaigns appear here'),
        ]),
      );
    }
    return Container(
      padding: EdgeInsets.fromLTRB(
          ((widget.config['padding_left'] as num?)?.toDouble() ?? 0),
          ((widget.config['padding_top'] as num?)?.toDouble() ?? 0),
          ((widget.config['padding_right'] as num?)?.toDouble() ?? 0),
          ((widget.config['padding_bottom'] as num?)?.toDouble() ?? 0)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (showHeading)
          Padding(
            padding: EdgeInsets.only(bottom:
                ((widget.config['title_bottom_spacing'] as num?)?.toDouble() ?? 8).clamp(0, 40)),
            child: Text(heading, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _color(widget.config['title_color'], const Color(0xFF24212B)),
                    fontSize: ((widget.config['title_font_size'] as num?)?.toDouble() ?? 18).clamp(10, 32),
                    fontWeight: FontWeight.w800)),
          ),
        SizedBox(
          height: height,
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
              controller: _controller,
              itemCount: cards.length,
              onPageChanged: (value) => setState(() => _index = value),
              itemBuilder: (context, index) => Padding(
                padding: EdgeInsets.only(right: gap),
                child: _card(cards[index]),
              ),
            ),
          ),
        ),
        if (widget.config['show_dots'] != false && cards.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(cards.length, (index) =>
              AnimatedContainer(duration: const Duration(milliseconds: 180),
                width: _index == index ? 18 : 6, height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(color: _index == index
                    ? _color(widget.config['title_color'], const Color(0xFF51408F))
                    : Colors.black26, borderRadius: BorderRadius.circular(8))))),
          ),
      ]),
    );
  }
}
