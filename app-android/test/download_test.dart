// The download sheets: only quality and Download at first, everything else behind "More options"; pictures as a grid.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satas_phone/pages/downloader_page.dart';
import 'package:satas_phone/pages/media_sheet.dart';
import 'package:satas_phone/ui/glass.dart';
import 'package:satas_phone/ui/theme.dart';

final _started = <Map>[];
Map<String, Object?> _info = {};

Future<Object?> _phone(MethodCall c) async => switch (c.method) {
      'dlInfo' => jsonEncode(_info),
      'dlStart' => (() {
          _started.add(c.arguments as Map);
          return null;
        })(),
      'dlJobs' => <Object?>[],
      'dlHistory' => '[]',
      _ => null,
    };

void main() {
  setUp(() {
    _started.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('phone_stats'), _phone);
  });

  Future<void> open(WidgetTester t, Widget page) async {
    t.view.physicalSize = const Size(1080, 2300);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: page));
    await t.pump(const Duration(milliseconds: 600));
  }

  Future<void> wait(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  testWidgets('a video: quality and Download, the rest only when asked for', (t) async {
    _info = {
      'title': 'A walk by the river', 'uploader': 'Someone', 'duration': 245, 'webpage_url': 'https://www.youtube.com/watch?v=abc', 'extractor_key': 'Youtube',
      'formats': [
        for (final h in [144, 240, 360, 480, 720, 1080, 1440, 2160]) {'height': h, 'width': h * 16 ~/ 9, 'vcodec': 'avc1', 'acodec': 'none', 'filesize': h * 90000, 'format_id': '$h', 'ext': 'mp4'},
        {'vcodec': 'none', 'acodec': 'mp4a', 'filesize': 4000000, 'format_id': 'a', 'ext': 'm4a', 'abr': 128},
      ],
      'subtitles': {'en': [{'name': 'English'}]},
    };
    DlCfg.more = false;
    await open(t, SubPage(child: const DownloaderPage()));
    await t.enterText(find.byType(TextField).first, 'https://www.youtube.com/watch?v=abc');
    await t.pump();
    await t.tap(find.text('Download').first);
    await wait(t);
    expect(find.text('A walk by the river'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('240p'), findsNothing);
    for (final s in ['SUBTITLES', 'FILE TYPE', 'Only a part', 'Hide in Secure Folder', 'WHEN']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    await t.tap(find.text('More options'));
    await wait(t);
    for (final s in ['SUBTITLES', 'FILE TYPE', 'Only a part', 'Hide in Secure Folder', 'WHEN', '240p']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    // what was chosen there does not stay on when it is hidden again
    await t.ensureVisible(find.text('Hide in Secure Folder'));
    await t.tap(find.text('Hide in Secure Folder'));
    await t.pump();
    await t.ensureVisible(find.text('Fewer options'));
    await t.tap(find.text('Fewer options'));
    await wait(t);
    await t.ensureVisible(find.text('Download').last);
    await t.tap(find.text('Download').last);
    await wait(t);
    expect(_started.single['quality'], '1080');
    expect(jsonDecode(_started.single['opts'] as String).containsKey('vault'), false);
  });

  testWidgets('a post with pictures: all of its own are chosen, small ones wait', (t) async {
    await open(
      t,
      Scaffold(
        body: Builder(
          builder: (c) => TextButton(
            onPressed: () => glassSheet(
                c,
                (_) => MediaSheet({
                      'title': 'someone: Trip', 'page': 'https://www.instagram.com/p/AbC/',
                      'entries': [
                        for (var i = 1; i <= 5; i++) {'url': 'https://cdn.example/$i.jpg', 'title': 'someone AbC 0$i.jpg', 'kind': 'Picture', 'main': true, 'w': 1080, 'h': 1350},
                        {'url': 'https://cdn.example/v.mp4', 'title': 'someone AbC 06.mp4', 'kind': 'Video', 'main': true, 'w': 720, 'h': 1280},
                        {'url': 'https://cdn.example/s.jpg', 'title': 's.jpg', 'kind': 'Picture', 'main': false},
                      ],
                    })),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await wait(t);
    expect(find.text('Download 6'), findsOneWidget);
    expect(find.text('Show the small ones too (1)'), findsOneWidget);
    await t.tap(find.text('Videos'));
    await t.pump();
    expect(find.text('Download'), findsOneWidget);
    await t.tap(find.text('All 6'));
    await t.pump();
    await t.tap(find.text('Download 6'));
    await wait(t);
    expect(_started.length, 6);
    expect(_started.first['name'], 'someone AbC 01.jpg');
    expect(_started.first['kind'], 'file');
    expect(jsonDecode(_started.first['opts'] as String)['referer'], 'https://www.instagram.com/p/AbC/');
  });
}
