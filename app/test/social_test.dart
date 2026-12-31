// Reading Facebook and Instagram pages, with made-up pages in the form the sites use.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satas_windows/core/social.dart';

String page(Object data, {String more = ''}) => '<html><meta property="og:image" content="x">$more<script type="application/json" data-sjs>${jsonEncode({'require': [[0, {'__bbox': {'result': {'data': data}}}]]})}</script></html>';
Map img(String n, int w, int h) => {'candidates': [{'url': 'https://cdn.example/$n-small.jpg', 'width': w ~/ 2, 'height': h ~/ 2}, {'url': 'https://cdn.example/$n.jpg', 'width': w, 'height': h}]};
Map photo(String id) => {'__typename': 'Photo', 'id': id, 'viewer_image': {'uri': 'https://cdn.example/$id.jpg', 'width': 1000, 'height': 800}, 'photo_image': {'uri': 'https://cdn.example/$id-s.jpg', 'width': 500, 'height': 400}};

void main() {
  Future<Map<String, dynamic>?> read(String url, Map<String, String> pages, {List<String>? asked}) => readSocial(url, get: (u) async {
        asked?.add(u);
        return (pages[u] ?? (throw Exception('not there: $u')), u);
      });

  test('which site', () {
    expect(socialSite('https://www.instagram.com/p/A/'), 'Instagram');
    expect(socialSite('https://m.facebook.com/x'), 'Facebook');
    expect(socialSite('https://fb.watch/x'), 'Facebook');
    expect(socialSite('https://notfacebook.com/x'), null);
    expect(socialSite('https://facebook.com.evil.example/x'), null);
  });

  test('Instagram: every picture and video of a post, biggest copy, not the other posts', () async {
    const u = 'https://www.instagram.com/p/AbC/';
    final r = await read(u, {
      u: page({
        'media': {
          'code': 'AbC', 'pk': '1', 'user': {'username': 'someone'}, 'caption': {'text': 'Hello\nthere'}, 'image_versions2': img('cover', 1080, 1080), //
          'carousel_media': [
            {'pk': '11', 'code': 'x1', 'image_versions2': img('one', 1080, 1350)},
            {'pk': '12', 'code': 'x2', 'image_versions2': img('two', 1080, 1350), 'video_versions': [{'url': 'https://cdn.example/two.mp4', 'width': 720, 'height': 900}]},
          ],
        },
        'more': [{'code': 'Other', 'pk': '2', 'image_versions2': img('other', 1080, 1080)}],
      }),
    });
    final e = r!['entries'] as List;
    expect(e.map((x) => x['url']), ['https://cdn.example/one.jpg', 'https://cdn.example/two.mp4']);
    expect(e.map((x) => x['kind']), ['Picture', 'Video']);
    expect(e[1]['thumb'], 'https://cdn.example/two.jpg');
    expect(e[0]['title'], 'someone AbC 01.jpg');
    expect(r['title'], 'someone: Hello there');
    expect(r['video'], null);
  });

  test('Instagram: a reel names the address for yt-dlp', () async {
    const u = 'https://www.instagram.com/someone/reel/ReEl/';
    final r = await read(u, {u: page({'m': {'code': 'ReEl', 'pk': '5', 'image_versions2': img('c', 720, 1280), 'video_versions': [{'url': 'https://cdn.example/r.mp4', 'width': 720, 'height': 1280}]}})});
    expect(r!['video'], 'https://www.instagram.com/reel/ReEl/');
    expect((r['entries'] as List).single['kind'], 'Video');
  });

  test('Facebook: a post with more pictures than the page shows goes through the album', () async {
    const u = 'https://www.facebook.com/someone/posts/123456789';
    String next(String id) => 'https://www.facebook.com/photo/?fbid=$id&set=pcb.99';
    Map ph(String id, String? n) => {'currMedia': {'__typename': 'Photo', 'id': id, 'image': {'uri': 'https://cdn.example/$id.jpg', 'width': 1000, 'height': 800}}, if (n != null) 'nextMediaAfterNodeId': {'id': n}};
    final asked = <String>[];
    final r = await read(u, {
      u: page({
        'node_v2': {
          'comet_sections': {
            'content': {'story': {'actors': [{'name': 'Some: One'}], 'message': {'text': 'Trip'}, 'attachments': [{'all_subattachments': {'count': 3, 'nodes': [
              {'url': 'https://www.facebook.com/photo/?fbid=1&set=pcb.99', 'media': photo('1')},
              {'url': 'https://www.facebook.com/photo/?fbid=2&set=pcb.99', 'media': photo('2')},
            ]}}]}},
          },
        },
        'recent_posts': [{'node': {'comet_sections': {'x': {'media': photo('77')}}}}],
      }),
      next('1'): page(ph('1', '2')), next('2'): page(ph('2', '3')), next('3'): page(ph('3', '1')),
    }, asked: asked);
    expect((r!['entries'] as List).map((x) => x['url']), ['https://cdn.example/1.jpg', 'https://cdn.example/2.jpg', 'https://cdn.example/3.jpg']);
    expect((r['entries'] as List).first['title'], 'Some_ One 123456789 01.jpg');
    expect(asked.length, 4);
  });

  test('Facebook: a reel page gives this reel, in HD, not the next ones', () async {
    const u = 'https://www.facebook.com/reel/1234567/';
    Map v(String id) => {'id': id, 'width': 1080, 'height': 1920, 'videoDeliveryLegacyFields': {'browser_native_sd_url': 'https://cdn.example/$id-sd.mp4', 'browser_native_hd_url': 'https://cdn.example/$id-hd.mp4'}};
    final r = await read(u, {u: page({'lasso_blue_feed': {'edges': [{'v': v('999999')}]}, 'video': {'story': {'playback_video': v('1234567')}}})});
    expect((r!['entries'] as List).single['url'], 'https://cdn.example/1234567-hd.mp4');
    expect(r['video'], 'https://www.facebook.com/watch/?v=1234567');
  });

  test('a sign-in page says so', () {
    expect(readSocial('https://www.instagram.com/stories/x/1/', get: (u) async => ('<html></html>', 'https://www.instagram.com/accounts/login/?next=x')), throwsA(isA<NeedsSignIn>()));
  });
}
