import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/glowhit_designer_page.dart';

void main() {
  test('deleted custom page is removed from App Bar visibility and link surfaces', () {
    const deleted = 'custom_support';
    final source = <String, dynamic>{
      'app_bar': {
        'visible_pages': {
          'home': true,
          'custom_support': true,
          'custom_offers': false,
        },
        'menu_items': [
          {'link_type': 'page', 'link_value': 'custom_support'},
          {'link_type': 'page', 'link_value': 'custom_offers'},
        ],
        'actions': [
          {'link_type': 'page', 'link_value': 'page:custom_support'},
        ],
      },
      'navigation_bar': {
        'items': [
          {'link': 'page', 'link_value': 'page:custom_support'},
          {'link': 'page', 'link_value': 'page:custom_offers'},
        ],
      },
      'floating_actions': {
        'home': {'link_type': 'in_app', 'link_value': 'page:custom_support'},
      },
      'pages': {
        'home': {
          'heading_settings': {
            'visible_pages': ['home', 'custom_support', 'custom_offers'],
          },
          'sections': [
            {
              'children': [
                {'link_type': 'in_app', 'link_value': 'page:custom_support'},
                {'link_type': 'in_app', 'link_value': 'page:custom_offers'},
              ],
            },
          ],
        },
      },
    };

    final cleaned = cleanDeletedDesignerPageReferences(source, deleted) as Map;
    final appBar = cleaned['app_bar'] as Map;
    final visible = appBar['visible_pages'] as Map;
    expect(visible.containsKey(deleted), isFalse);
    expect(visible['custom_offers'], isFalse);
    expect((appBar['menu_items'] as List)[0]['link_value'], 'home');
    expect((appBar['menu_items'] as List)[1]['link_value'], 'custom_offers');
    expect((appBar['actions'] as List)[0]['link_value'], 'page:home');

    final nav = cleaned['navigation_bar'] as Map;
    expect((nav['items'] as List)[0]['link_value'], 'page:home');
    expect((nav['items'] as List)[1]['link_value'], 'page:custom_offers');
    final actions = cleaned['floating_actions'] as Map;
    expect(actions['home']['link_value'], 'page:home');

    final pages = cleaned['pages'] as Map;
    final home = pages['home'] as Map;
    expect((home['heading_settings']['visible_pages'] as List), ['home', 'custom_offers']);
    final children = home['sections'][0]['children'] as List;
    expect(children[0]['link_value'], 'page:home');
    expect(children[1]['link_value'], 'page:custom_offers');
  });
}
