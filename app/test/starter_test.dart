import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/core/bookmarks.dart';
import 'package:satas_windows/core/starter_links.dart';

void main() {
  test('starter links go into their categories once, and a deleted one stays away', () {
    final all = starterLinks.values.fold(0, (a, l) => a + l.length);
    final d = BmData.empty();
    expect(addStarterLinks(d), 0); // no categories, nothing to fill
    for (final s in defaultCats) {
      d.catFor(s.key);
    }
    d.links.add(Bm(bmId(), d.catFor('movies').id, 'mine', 'https://www.justwatch.com', 0));
    expect(addStarterLinks(d), all - 1);
    expect(addStarterLinks(d), 0);
    d.deleteLink(d.links.firstWhere((l) => l.url.contains('wikiflix')));
    expect(addStarterLinks(d), 0);
    d.deleteCat(d.catFor('anime'));
    expect(addStarterLinks(BmData.fromJson(d.toJson())), 0);
  });

  test('every starter link is an https address that is listed once', () {
    final urls = [for (final l in starterLinks.values) for (final x in l) x.$2];
    expect(urls.toSet().length, urls.length);
    expect(urls.every((u) => Uri.parse(u).scheme == 'https'), isTrue);
  });
}
