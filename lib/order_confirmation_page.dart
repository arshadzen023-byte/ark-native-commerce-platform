import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'woo_store_api.dart';
import 'order_confirmation_animation.dart';

/// A merchant animation is shown only when a non-empty published URL exists.
/// In particular, an empty URL must never trigger the legacy bundled cart JSON.
bool shouldRenderOrderConfirmationAnimation(Map<String, dynamic> config) {
  return config['enabled'] != false &&
      (config['animation_url'] ?? '').toString().trim().isNotEmpty;
}

class OrderConfirmationPage extends StatefulWidget {
  const OrderConfirmationPage({super.key, required this.order, required this.cart, required this.api, required this.onContinue});
  final Map<String, dynamic> order;
  final Map<String, dynamic> cart;
  final WooStoreApi api;
  final VoidCallback onContinue;
  @override
  State<OrderConfirmationPage> createState() => _OrderConfirmationPageState();
}

class _OrderConfirmationPageState extends State<OrderConfirmationPage> {
  late final Future<Map<String, dynamic>> _config;
  late final Future<List<Map<String, dynamic>>> _recommendations;

  static const defaults = <String, dynamic>{
    'enabled': true, 'design': 'premium', 'animation_type': 'lottie',
    'animation_url': '', 'animation_mime_type': '', 'animation_attachment_id': 0,
    'animation_repeat': true, 'animation_height': 190,
    'title': 'Order placed successfully!',
    'description': 'Thank you! Your order has been sent to the store.',
    'show_title': true, 'show_description': true, 'show_order_id': true,
    'show_amount': true, 'show_payment_status': true, 'show_order_status': true,
    'show_payment_method': true, 'show_customer_name': true, 'show_order_date': true,
    'show_items': true, 'show_shipping_address': true, 'show_recommended_products': true,
    'background_color': '#F5F7FB', 'surface_color': '#FFFFFF',
    'primary_color': '#51408F', 'accent_color': '#16A05A',
    'text_color': '#202733', 'muted_color': '#727985',
  };

  @override
  void initState() {
    super.initState();
    _config = widget.api.getOrderConfirmationConfig();
    _recommendations = widget.api.getRecommendedProducts(limit: 6);
  }

  String _str(dynamic value) => value == null ? '' : value.toString().trim();
  Map _map(Map source, String key) => source[key] is Map ? source[key] as Map : const {};
  Color _color(dynamic raw, Color fallback) {
    var value = _str(raw);
    if (value.startsWith('#')) value = value.substring(1);
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) return fallback;
    return Color(0xFF000000 | int.parse(value, radix: 16));
  }

  String _amount() {
    final totals = widget.order['totals'] is Map
        ? widget.order['totals'] as Map
        : (widget.cart['totals'] is Map ? widget.cart['totals'] as Map : const {});
    final raw = int.tryParse('${totals['total_price'] ?? '0'}') ?? 0;
    final digits = (totals['currency_minor_unit'] as num?)?.toInt() ?? 2;
    final divisor = digits == 0 ? 1 : (digits == 1 ? 10 : 100);
    return '${totals['currency_symbol'] ?? '₹'}${(raw / divisor).toStringAsFixed(digits)}';
  }

  String _person() {
    final billing = _map(widget.order, 'billing').isNotEmpty
        ? _map(widget.order, 'billing')
        : (_map(widget.order, 'billing_address').isNotEmpty
            ? _map(widget.order, 'billing_address') : _map(widget.cart, 'billing_address'));
    return [billing['first_name'], billing['last_name']].map(_str)
        .where((x) => x.isNotEmpty).join(' ');
  }

  String _address() {
    final shipping = _map(widget.order, 'shipping').isNotEmpty
        ? _map(widget.order, 'shipping')
        : (_map(widget.order, 'shipping_address').isNotEmpty
            ? _map(widget.order, 'shipping_address') : _map(widget.cart, 'shipping_address'));
    return [shipping['address_1'], shipping['address_2'], shipping['city'],
      shipping['state'], shipping['postcode'], shipping['country']]
        .map(_str).where((x) => x.isNotEmpty).join(', ');
  }

  String _date() {
    final raw = _str(widget.order['date_created'] ?? widget.order['date_created_gmt']);
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final d = parsed.toLocal();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  bool _hasPublishedAnimation(Map<String, dynamic> cfg) =>
      shouldRenderOrderConfirmationAnimation(cfg);

  Widget _animation(Map<String, dynamic> cfg, Color accent) {
    final url = _str(cfg['animation_url']);
    if (!_hasPublishedAnimation(cfg) || url.isEmpty) {
      // No bundled/default animation is rendered. A cleared or missing URL
      // must never resurrect the old cart-success animation.
      return const SizedBox.shrink();
    }
    final height = ((cfg['animation_height'] as num?)?.toDouble() ?? 190)
        .clamp(90.0, 360.0).toDouble();
    final attachmentId = _str(cfg['animation_attachment_id']);
    final cacheKey = attachmentId.isNotEmpty && attachmentId != '0'
        ? attachmentId
        : url;
    return OrderConfirmationAnimation(
      url: url,
      type: _str(cfg['animation_type']).isEmpty ? 'lottie' : _str(cfg['animation_type']),
      height: height,
      repeat: cfg['animation_repeat'] != false,
      accentColor: accent,
      cacheKey: cacheKey,
      fit: BoxFit.contain,
    );
  }

  Widget _row(String label, String value, Color text, Color muted, IconData icon) {
    return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(children: [
      Icon(icon, color: muted, size: 18), const SizedBox(width: 9),
      Expanded(child: Text(label, style: TextStyle(color: muted, fontSize: 13))),
      const SizedBox(width: 10),
      Flexible(child: Text(value, textAlign: TextAlign.end,
        style: TextStyle(color: text, fontSize: 13, fontWeight: FontWeight.w700))),
    ]));
  }

  Widget _summary(Map<String, dynamic> cfg, Color surface, Color primary, Color text, Color muted) {
    final payment = _map(widget.order, 'payment_result');
    final id = _str(widget.order['order_id'] ?? widget.order['id'] ?? widget.order['number']);
    final orderStatus = _str(widget.order['status']).isEmpty ? 'Received' : _str(widget.order['status']);
    final paymentStatus = _str(payment['payment_status']).isNotEmpty ? _str(payment['payment_status']) : orderStatus;
    final method = _str(widget.order['payment_method_title'] ?? widget.order['payment_method']);
    final cartItems = (widget.cart['items'] as List? ?? const []);
    final orderItems = (widget.order['line_items'] as List? ?? const []);
    final items = (cartItems.isNotEmpty ? cartItems : orderItems).whereType<Map>().toList();
    final rows = <Widget>[];
    void add(String key, String label, String value, IconData icon) {
      if (cfg[key] == false || value.isEmpty) return;
      if (rows.isNotEmpty) rows.add(Divider(height: 1, color: muted.withOpacity(.16)));
      rows.add(_row(label, value, text, muted, icon));
    }
    add('show_order_id', 'Order ID', id.isEmpty ? '' : '#$id', Icons.receipt_long_rounded);
    add('show_amount', 'Order amount', _amount(), Icons.currency_rupee_rounded);
    add('show_payment_status', 'Payment status', paymentStatus.toUpperCase(), Icons.payments_outlined);
    add('show_order_status', 'Order status', orderStatus.toUpperCase(), Icons.local_shipping_outlined);
    add('show_payment_method', 'Payment method', method, Icons.account_balance_wallet_outlined);
    add('show_customer_name', 'Customer', _person(), Icons.person_outline_rounded);
    add('show_order_date', 'Order date', _date(), Icons.calendar_today_outlined);
    final address = _address();
    add('show_shipping_address', 'Shipping address', address, Icons.location_on_outlined);
    final hasVisibleItems = cfg['show_items'] != false && items.isNotEmpty;
    if (rows.isEmpty && !hasVisibleItems) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(17, 15, 17, 12),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(22),
        border: Border.all(color: muted.withOpacity(.14)),
        boxShadow: [BoxShadow(color: primary.withOpacity(.08), blurRadius: 22, offset: const Offset(0, 9))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Container(width: 36, height: 36,
          decoration: BoxDecoration(color: primary.withOpacity(.1), borderRadius: BorderRadius.circular(12)),
          child: Icon(Icons.receipt_long_rounded, color: primary, size: 19)),
          const SizedBox(width: 10), Text('ORDER SUMMARY', style: TextStyle(color: text,
            fontSize: 12, letterSpacing: 1.1, fontWeight: FontWeight.w900))]),
        const SizedBox(height: 8),
        if (rows.isNotEmpty) ...rows,
        if (hasVisibleItems) ...[
          Divider(height: 1, color: muted.withOpacity(.16)),
          Padding(padding: const EdgeInsets.only(top: 12, bottom: 6),
            child: Text('ITEMS (${items.length})', style: TextStyle(color: muted, fontSize: 11,
              fontWeight: FontWeight.w900, letterSpacing: .8))),
          ...items.take(8).map((item) => Padding(padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [Expanded(child: Text(_str(item['name']).isEmpty ? 'Product' : _str(item['name']),
              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: text, fontSize: 13))),
              Text('× ${item['quantity'] ?? 1}', style: TextStyle(color: muted, fontWeight: FontWeight.w700))]))),
        ],
      ]),
    );
  }

  Widget _recommended(Color primary, Color text) {
    return FutureBuilder<List<Map<String, dynamic>>>(future: _recommendations, builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const SizedBox(height: 100, child: Center(child: CircularProgressIndicator()));
      }
      if (!snapshot.hasData || snapshot.data!.isEmpty) return const SizedBox.shrink();
      final products = snapshot.data!;
      return SizedBox(height: 238, child: GridView.builder(
        scrollDirection: Axis.horizontal,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 1, mainAxisExtent: 158, mainAxisSpacing: 10),
        itemCount: products.length,
        itemBuilder: (context, index) {
          final p = products[index];
          final images = p['images'] as List? ?? const [];
          final image = images.isNotEmpty && images.first is Map ? (images.first['thumbnail'] ?? images.first['src'] ?? '').toString() : '';
          final prices = p['prices'] is Map ? p['prices'] as Map : const {};
          final raw = int.tryParse('${prices['price'] ?? '0'}') ?? 0;
          final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
          final div = digits == 0 ? 1 : (digits == 1 ? 10 : 100);
          final price = '${prices['currency_symbol'] ?? '₹'}${(raw / div).toStringAsFixed(digits)}';
          return Card(clipBehavior: Clip.antiAlias, child: InkWell(onTap: () {
            final uri = Uri.tryParse(_str(p['permalink']));
            if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
          }, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: image.isEmpty ? const Center(child: Icon(Icons.shopping_bag_outlined, size: 40))
              : Image.network(image, width: double.infinity, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.image_not_supported_outlined)))),
            Padding(padding: const EdgeInsets.fromLTRB(8, 5, 8, 2), child: Text(_str(p['name']),
              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: text, fontWeight: FontWeight.w600))),
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), child: Text(price,
              style: TextStyle(fontWeight: FontWeight.w800, color: primary))),
          ])));
        },
      ));
    });
  }

  Widget _orderIdChip(String orderId, Color primary, Color surface, Color text) {
    if (orderId.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(30),
        border: Border.all(color: primary.withOpacity(.18))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.receipt_long_rounded, size: 15, color: primary),
        const SizedBox(width: 6),
        Text('Order #$orderId', style: TextStyle(color: text, fontSize: 12, fontWeight: FontWeight.w800)),
      ]),
    );
  }

  Widget _hero({
    required Map<String, dynamic> cfg,
    required String title,
    required String description,
    required String orderId,
    required Color surface,
    required Color primary,
    required Color accent,
    required Color text,
    required Color muted,
  }) {
    final design = _str(cfg['design']);
    final showId = cfg['show_order_id'] != false;
    final showTitle = cfg['show_title'] != false;
    final showDescription = cfg['show_description'] != false;
    final hasAnimation = _hasPublishedAnimation(cfg);
    final animation = hasAnimation ? _animation(cfg, accent) : const SizedBox.shrink();
    Widget copy({Color? titleColor}) => Column(children: [
      if (showTitle) Text(title, textAlign: TextAlign.center,
        style: TextStyle(color: titleColor ?? text, fontSize: 25, height: 1.18,
          fontWeight: FontWeight.w900, letterSpacing: -.35)),
      if (showDescription) ...[
        const SizedBox(height: 8),
        Text(description, textAlign: TextAlign.center,
          style: TextStyle(color: muted, height: 1.45, fontSize: 14)),
      ],
    ]);

    if (design == 'minimal') {
      return Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(14, 20, 14, 20),
        child: Column(children: [
          Container(width: 56, height: 56,
            decoration: BoxDecoration(color: accent.withOpacity(.12), shape: BoxShape.circle),
            child: Icon(Icons.check_rounded, color: accent, size: 31)),
          if (hasAnimation) ...[const SizedBox(height: 5), animation],
          copy(),
          if (showId) ...[const SizedBox(height: 14), _orderIdChip(orderId, primary, surface, text)],
        ]));
    }
    if (design == 'celebration') {
      return Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(18, 21, 18, 22),
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [accent.withOpacity(.18), primary.withOpacity(.13), surface]),
          borderRadius: BorderRadius.circular(28), border: Border.all(color: accent.withOpacity(.22))),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.auto_awesome_rounded, color: accent, size: 19), const SizedBox(width: 8),
            Text('GREAT NEWS', style: TextStyle(color: primary, fontSize: 11,
              letterSpacing: 1.8, fontWeight: FontWeight.w900)),
            const SizedBox(width: 8), Icon(Icons.auto_awesome_rounded, color: accent, size: 19),
          ]),
          if (hasAnimation) ...[const SizedBox(height: 8), animation],
          copy(),
          if (showId) ...[const SizedBox(height: 14), _orderIdChip(orderId, primary, surface, text)],
        ]));
    }
    if (design == 'custom') {
      return Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(18, 18, 18, 21),
        decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(24),
          border: Border.all(color: primary.withOpacity(.32), width: 1.4),
          boxShadow: [BoxShadow(color: primary.withOpacity(.09), blurRadius: 22, offset: const Offset(0, 9))]),
        child: Column(children: [
          Container(width: 48, height: 5,
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(5))),
          const SizedBox(height: 13), Icon(Icons.verified_rounded, color: accent, size: 29),
          if (hasAnimation) ...[const SizedBox(height: 4), animation],
          copy(titleColor: primary),
          if (showId) ...[const SizedBox(height: 14), _orderIdChip(orderId, primary, surface, text)],
        ]));
    }
    return Container(width: double.infinity, padding: const EdgeInsets.fromLTRB(17, 17, 17, 20),
      decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(24),
        border: Border.all(color: muted.withOpacity(.14)),
        boxShadow: [BoxShadow(color: primary.withOpacity(.08), blurRadius: 24, offset: const Offset(0, 9))]),
      child: Column(children: [
        Row(children: [
          Container(width: 35, height: 35,
            decoration: BoxDecoration(color: accent.withOpacity(.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.verified_rounded, color: accent, size: 21)),
          const SizedBox(width: 9),
          Expanded(child: Text('ORDER CONFIRMED', style: TextStyle(color: muted, letterSpacing: 1.2,
            fontSize: 11, fontWeight: FontWeight.w900))),
          if (showId) _orderIdChip(orderId, primary, surface, text),
        ]),
        if (hasAnimation) ...[const SizedBox(height: 8), animation],
        copy(),
      ]));
  }

  Widget _configLoading() => const Scaffold(
    backgroundColor: Color(0xFFF5F7FB),
    body: SafeArea(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
      SizedBox(height: 13),
      Text('Preparing your order confirmation…',
        style: TextStyle(color: Color(0xFF727985), fontSize: 13)),
    ]))),
  );

  Widget _build(Map<String, dynamic> cfg) {
    final orderId = _str(widget.order['order_id'] ?? widget.order['id'] ?? widget.order['number']);
    final payment = _map(widget.order, 'payment_result');
    final status = _str(widget.order['status']).isNotEmpty ? _str(widget.order['status'])
        : (_str(payment['payment_status']).isNotEmpty ? _str(payment['payment_status']) : 'Received');
    final keyStatus = status.toLowerCase().replaceAll('_', '-');
    final pending = keyStatus.contains('pending') || keyStatus.contains('on-hold');
    final title = pending ? 'Order received!' :
        (_str(cfg['title']).isEmpty ? 'Order placed successfully!' : _str(cfg['title']));
    final description = pending
        ? 'Your order has been received. Payment is awaiting store verification; your order is not marked as paid yet.'
        : (_str(cfg['description']).isEmpty
            ? 'Thank you! Your order has been sent to the store.' : _str(cfg['description']));
    final bg = _color(cfg['background_color'], const Color(0xFFF5F7FB));
    final surface = _color(cfg['surface_color'], Colors.white);
    final primary = _color(cfg['primary_color'], const Color(0xFF51408F));
    final accent = _color(cfg['accent_color'], const Color(0xFF16A05A));
    final text = _color(cfg['text_color'], const Color(0xFF202733));
    final muted = _color(cfg['muted_color'], const Color(0xFF727985));
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(17, 14, 17, 26), children: [
        _hero(cfg: cfg, title: title, description: description, orderId: orderId,
          surface: surface, primary: primary, accent: accent, text: text, muted: muted),
        if (_str(widget.order['account_link_warning']).isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: const Color(0xFFFFF5E8), borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFFD8A8))),
            child: Text('Your WooCommerce order #$orderId was created, but it could not be linked to My Orders. ' +
              _str(widget.order['account_link_warning']),
              style: const TextStyle(color: Color(0xFF8A4B08), height: 1.35))),
        ],
        const SizedBox(height: 17),
        _summary(cfg, surface, primary, text, muted),
        if (cfg['show_recommended_products'] != false) ...[
          const SizedBox(height: 22),
          Text('You may also like', style: TextStyle(color: text, fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 11), _recommended(primary, text),
        ],
        const SizedBox(height: 22),
        SizedBox(height: 54, child: FilledButton.icon(
          onPressed: widget.onContinue,
          style: FilledButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          icon: const Icon(Icons.storefront_rounded),
          label: const Text('CONTINUE SHOPPING',
            style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: .3)),
        )),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _config,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return _configLoading();
      return _build(<String, dynamic>{...defaults, if (snapshot.hasData) ...snapshot.data!});
    },
  );
}