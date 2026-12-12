import 'package:flutter/material.dart';

class DesignerProductSettingsPage extends StatefulWidget {
  const DesignerProductSettingsPage({super.key, required this.initialConfig});
  final Map<String, dynamic> initialConfig;

  @override
  State<DesignerProductSettingsPage> createState() => _DesignerProductSettingsPageState();
}

class _DesignerProductSettingsPageState extends State<DesignerProductSettingsPage> {
  late final Map<String, dynamic> config = Map<String, dynamic>.from(widget.initialConfig);

  bool _bool(String key, {bool fallback = true}) => config[key] is bool ? config[key] as bool : fallback;
  double _number(String key, double fallback) => (config[key] as num?)?.toDouble() ?? fallback;

  Widget _switch(String title, String key, {bool fallback = true, String? subtitle}) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: _bool(key, fallback: fallback),
    onChanged: (value) => setState(() => config[key] = value),
  );

  Widget _slider(String title, String key, double min, double max, {String suffix = 'px', double fallback = 16}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(children: [Expanded(child: Text(title)), Text('${_number(key, fallback).round()}$suffix')]),
      Slider(value: _number(key, fallback).clamp(min, max).toDouble(), min: min, max: max, divisions: (max - min).round(),
        onChanged: (value) => setState(() => config[key] = value)),
    ],
  );

  Widget _section(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)), const SizedBox(height: 8), ...children],
    )),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Product Settings'), actions: [
      TextButton(onPressed: () => Navigator.pop(context, config), child: const Text('Save')),
    ]),
    body: ListView(padding: const EdgeInsets.all(14), children: [
      _section('Product Gallery', [
        _slider('Product image height', 'gallery_height', 180, 600, fallback: 360),
        DropdownButtonFormField<String>(
          value: (config['gallery_fit'] ?? 'contain').toString(),
          decoration: const InputDecoration(labelText: 'Image fit'),
          items: const [DropdownMenuItem(value: 'contain', child: Text('Contain')), DropdownMenuItem(value: 'cover', child: Text('Cover'))],
          onChanged: (value) => setState(() => config['gallery_fit'] = value ?? 'contain'),
        ),
        _switch('Show image dots', 'show_dots'),
        _switch('Show image number (1 / 4)', 'show_image_count'),
        _switch('Auto slide gallery', 'gallery_autoplay'),
        _slider('Auto slide interval', 'gallery_interval_seconds', 1, 15, suffix: ' sec', fallback: 3),
      ]),
      _section('Product Details & Price', [
        _switch('Show product title', 'show_title'),
        _switch('Show sale price', 'show_sale_price'),
        _switch('Show regular price', 'show_regular_price'),
        _switch('Show discount percentage', 'show_discount'),
        _switch('Show product description', 'show_description'),
        _switch('Show description images', 'show_description_images'),
        _slider('Description text size', 'description_font_size', 11, 24, suffix: ' sp', fallback: 15),
      ]),
      _section('Product Information', [
        _switch('Show SKU', 'show_sku'),
        _switch('Show Category', 'show_category'),
        _switch('Show Vendor', 'show_vendor'),
        _switch('Show GST / Tax', 'show_gst'),
        _switch('Show Weight', 'show_weight'),
        _switch('Show Stock status', 'show_stock'),
        _switch('Show product attributes', 'show_attributes'),
      ]),
      _section('Product Page Actions', [
        _switch('Show Add to Cart button', 'show_add_to_cart'),
        _switch('Show Buy Now button', 'show_buy_now'),
        _switch('Show Wishlist action', 'show_wishlist'),
        _switch('Show Share action', 'show_share'),
      ]),
      _section('Home Page Product Cards', [
        _slider('Product card image height', 'home_image_height', 100, 360, fallback: 190),
        _switch('Show Wishlist icon on cards', 'home_show_wishlist'),
        _switch('Show Share icon on cards', 'home_show_share'),
        _switch('Show Add to Cart button on cards', 'home_show_add_to_cart'),
        _switch('Show discount badge on cards', 'home_show_discount'),
      ]),
      Padding(padding: const EdgeInsets.only(bottom: 24), child: FilledButton.icon(
        onPressed: () => Navigator.pop(context, config),
        icon: const Icon(Icons.save_outlined),
        label: const Text('Save Product Settings'),
      )),
    ]),
  );
}
