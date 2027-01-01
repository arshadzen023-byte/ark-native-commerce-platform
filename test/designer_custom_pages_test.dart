import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';

void main() {
  test('custom page destinations are tenant config driven and omit disabled pages', () {
    final values = designerPageDestinations({
      'pages': {
        'home': {'title':'Home'},
        'custom_loyalty-1': {'title':'Rewards', 'enabled':true},
        'custom_disabled': {'title':'Disabled', 'enabled':false},
      },
    });
    expect(values.any((entry) => entry['key'] == 'home'), isTrue);
    expect(values.any((entry) => entry['key'] == 'custom_loyalty-1' && entry['title'] == 'Rewards'), isTrue);
    expect(values.any((entry) => entry['key'] == 'custom_disabled'), isFalse);
  });
}
