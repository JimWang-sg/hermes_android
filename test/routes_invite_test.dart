import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/connections.dart';

void main() {
  test('parseRoutes splits newlines and commas and normalizes each', () {
    expect(parseRoutes('100.64.0.2, http://a.b:9131\nhttps://x.ts.net'),
        ['http://100.64.0.2:9131', 'http://a.b:9131', 'https://x.ts.net']);
    expect(parseRoutes('  '), isEmpty);
  });

  test('parseInvite reads hermes:// payload and bare json endpoints', () {
    final payload = base64Url.encode(utf8.encode(jsonEncode({
      'hermes': 3,
      'name': '家里',
      'endpoints': [
        'http://100.1.2.3:9131',
        {
          'api': {'url': 'https://h.example'}
        }
      ],
      'user': 'ubuntu',
    })));
    final inv = parseInvite('hermes://pair?payload=$payload');
    expect(inv, isNotNull);
    expect(inv!.urls, ['http://100.1.2.3:9131', 'https://h.example']);
    expect(inv.user, 'ubuntu');
    final bare = parseInvite('{"urls":["http://a:9131"],"name":"x"}');
    expect(bare!.urls, ['http://a:9131']);
    expect(parseInvite('http://plain:9131'), isNull);
  });

  test('rotateRoute cycles through saved routes', () {
    final a = HermesApi('http://a', 'u', 'p')..altUrls = ['http://b'];
    expect(a.routes, ['http://a', 'http://b']);
    expect(a.rotateRoute(), isTrue);
    expect(a.baseUrl, 'http://b');
    expect(a.rotateRoute(), isTrue);
    expect(a.baseUrl, 'http://a');
    expect(HermesApi('http://a', 'u', 'p').rotateRoute(), isFalse);
  });

  test('Conn keeps extra routes in the index entry', () async {
    final c = Connections(MemoryConnKv());
    await c.upsert(Conn(id: 'c1', name: 'n', url: 'http://a', user: 'u', pass: 'p', urls: ['http://b']));
    final back = await c.list();
    expect(back.single.urls, ['http://b']);
    expect(back.single.indexEntry()['urls'], ['http://b']);
  });
}
