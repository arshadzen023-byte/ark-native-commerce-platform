import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_product_settings.dart';

Future<Map<String, dynamic>?> openSettings(
  WidgetTester tester, {
  required String role,
  required String title,
}) async {
  Map<String, dynamic>? saved;
  await tester.pumpWidget(MaterialApp(
    home: Builder(builder: (context) => Scaffold(
      body: Center(child: ElevatedButton(
        onPressed: () async {
          saved = await Navigator.push<Map<String, dynamic>>(context,
            MaterialPageRoute(builder: (_) => DesignerProductSettingsPage(
              initialConfig: const {},
              componentRole: role,
              componentTitle: title,
            )));
        },
        child: const Text('Open settings'),
      )),
    )),
  ));
  await tester.tap(find.text('Open settings'));
  await tester.pumpAndSettle();
  expect(find.text(title), findsOneWidget);
  return saved;
}

void main() {
  testWidgets('Gallery has independent image controls', (tester) async {
    Map<String, dynamic>? saved;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: ElevatedButton(onPressed: () async {
        saved = await Navigator.push<Map<String, dynamic>>(context,
          MaterialPageRoute(builder: (_) => const DesignerProductSettingsPage(
            initialConfig: {}, componentRole: 'gallery', componentTitle: 'Gallery Settings',
          )));
      }, child: const Text('Open')),
    ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Show image dots'), findsOneWidget);
    expect(find.text('Show image number (1 / 4)'), findsOneWidget);
    await tester.tap(find.text('Show image number (1 / 4)'));
    await tester.tap(find.text('Save Component Settings'));
    await tester.pumpAndSettle();
    expect(saved?['show_image_count'], false);
  });

  testWidgets('Description has 100-character Read More controls', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: DesignerProductSettingsPage(
        initialConfig: {'description_max_chars': 100},
        componentRole: 'description',
        componentTitle: 'Description Settings',
      ),
    )));
    expect(find.text('Characters before Read more'), findsOneWidget);
    expect(find.text('Read more button text'), findsOneWidget);
    expect(find.text('Read less button text'), findsOneWidget);
  });

  testWidgets('Attributes fields are independently configurable', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: DesignerProductSettingsPage(
        initialConfig: {},
        componentRole: 'attributes',
        componentTitle: 'Attributes Settings',
      ),
    )));
    expect(find.text('Show SKU'), findsOneWidget);
    expect(find.text('Show Vendor'), findsOneWidget);
    expect(find.text('Show GST / Tax'), findsOneWidget);
    expect(find.text('Show Weight'), findsOneWidget);
    expect(find.text('Show Stock status'), findsOneWidget);
  });

  testWidgets('Home product card settings are separate from Product page settings', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: DesignerProductSettingsPage(
        initialConfig: {},
        componentRole: 'home_card',
        componentTitle: 'Home Card Settings',
      ),
    )));
    expect(find.text('Show Wishlist icon'), findsOneWidget);
    expect(find.text('Show Share icon'), findsOneWidget);
    expect(find.text('Show Add to Cart button'), findsOneWidget);
    expect(find.text('Show discount badge'), findsOneWidget);
    expect(find.text('Show SKU'), findsNothing);
  });
}
