// The parts the user can choose: categories of Explore, parts of a tab, tabs in the bar.
// Run with SATAS_DATA set to an empty folder, so the real Satas files are not touched.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas/core/bookmarks.dart';
import 'package:satas/core/tab_order.dart';
import 'package:satas/ui/glass.dart';
import 'package:satas/ui/parts.dart';

void main() {
  RawBm raw(String url, String title) => RawBm(url, title, '', null);

  test('starting categories', () {
    final names = [for (final c in defaultCats) c.name].join('|').toLowerCase();
    for (final gone in ['course', 'govt', 'shopping', 'abroad', 'local network', 'other', 'google']) {
      expect(names.contains(gone), isFalse, reason: gone);
    }
    for (final k in matchOrder) {
      expect(specOf(k), isNotNull);
    }
    expect(guessCat('https://www.netflix.com/', 'Netflix'), 'movies');
    expect(guessCat('https://chatgpt.com/', 'ChatGPT'), 'ai');
    expect(guessCat('https://www.virustotal.com/', 'VirusTotal'), 'cyber');
    expect(guessCat('http://192.168.1.1/', 'Router'), isNull);
    expect(guessCat('https://example.com/', 'A page'), isNull);
  });

  test('a deleted category does not come back by itself', () {
    final d = BmData.empty();
    for (final s in defaultCats) {
      d.catFor(s.key);
    }
    d.deleteCat(d.cats.firstWhere((c) => c.key == 'movies'));
    final list = [raw('https://www.netflix.com/', 'Netflix'), raw('https://chatgpt.com/', 'ChatGPT'), raw('https://example.com/x', 'A page')];
    expect(d.importLinks(list, again: false)[0], 1); // only the one that fits a category that is still there
    expect(d.cats.any((c) => c.key == 'movies'), isFalse);
    // and it is remembered after a restart
    final e = BmData.fromJson(d.toJson());
    expect(e.importLinks(list, again: false)[0], 0);
    // asked for by the user: everything comes in
    expect(e.importLinks(list)[0], 2);
    expect(e.cats.any((c) => c.key == 'movies'), isTrue);
    expect(e.cats.any((c) => c.name == unsortedName), isTrue);
  });

  test('own categories stay', () {
    final d = BmData.empty();
    final c = d.newCat('Recipes');
    c.name = 'Cooking';
    expect(BmData.fromJson(d.toJson()).cats.single.name, 'Cooking');
  });

  test('tabs can be hidden and come back', () {
    TabOrder.show('Disks', false);
    expect(TabOrder.hidden, {'Disks'});
    TabOrder.show('Disks', true);
    expect(TabOrder.hidden, isEmpty);
  });

  test('the open view moves on when it is hidden', () {
    const v = ['A', 'B', 'C'];
    expect(Parts.view('T', v, 0), 0);
    Parts.set('T', 'A', false);
    expect(Parts.view('T', v, 0), 1);
    Parts.set('T', 'B', false);
    Parts.set('T', 'C', false);
    expect(Parts.view('T', v, 0), 0); // never an empty tab
    Parts.showAll('T');
    expect(Parts.hidden('T'), isEmpty);
  });

  testWidgets('a hidden part and tile are not drawn', (t) async {
    Widget page() => MaterialApp(home: Scaffold(body: _Tab()));
    await t.pumpWidget(page());
    await t.pump(const Duration(seconds: 2));
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Tile one'), findsOneWidget);
    Parts.set('X', 'Hello', false);
    Parts.set('X', 'Tile one', false);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('hello'), findsNothing);
    expect(find.text('Tile one'), findsNothing);
    expect(find.text('Tile two'), findsOneWidget);
    expect(Parts.all('X'), containsAll(['Hello', 'Tile one', 'Tile two']));
    Parts.showAll('X');
    await t.pump(const Duration(seconds: 2));
    expect(find.text('hello'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

class _Tab extends StatefulWidget {
  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> with PartsAware {
  @override
  Widget build(BuildContext context) => GlassPage(title: 'X', parts: 'X', children: [
        const Part('Hello', Text('hello')),
        ...partTiles('X', 'Tiles', [
          TileItem(Icons.star, Colors.red, 'Tile one', ''),
          TileItem(Icons.star, Colors.red, 'Tile two', ''),
        ]),
      ]);
}
