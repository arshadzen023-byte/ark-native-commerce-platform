import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_product_settings.dart';

void main() {
  testWidgets('Product Settings returns editable product and Home card options', (tester) async {
    Map<String, dynamic>? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: Center(child: ElevatedButton(
          onPressed: () async {
            saved = await Navigator.push<Map<String, dynamic>>(context,
              MaterialPageRoute(builder: (_) => const DesignerProductSettingsPage(initialConfig: {})));
          },
          child: const Text('Open settings'),
        )),
      )),
    ));
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(find.text('Product Settings'), findsOneWidget);
    await tester.ensureVisible(find.text('Show SKU'));
    await tester.tap(find.text('Show SKU'));
    await tester.ensureVisible(find.text('Show Add to Cart button on cards'));
    await tester.tap(find.text('Show Add to Cart button on cards'));
    await tester.ensureVisible(find.text('Save Product Settings'));
    await tester.tap(find.text('Save Product Settings'));
    await tester.pumpAndSettle();
    expect(saved?['show_sku'], false);
    expect(saved?['home_show_add_to_cart'], false);
  });
}
