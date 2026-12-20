import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/img_cache.dart';

void main() {
  test('memory then disk round-trip, keyed by source', () async {
    final dir = await Directory.systemTemp.createTemp('imgcache');
    addTearDown(() => dir.delete(recursive: true));
    final c = ImgCache()..dirOverride = dir;
    const src = '/workspace/a.png';
    expect(await c.get(src), isNull);
    await c.put(src, Uint8List.fromList([1, 2, 3]));
    expect((await c.get(src))!.length, 3);
    // A fresh instance has a cold memory layer and reads the file from disk.
    final cold = ImgCache()..dirOverride = dir;
    final b = await cold.get(src);
    expect(b, isNotNull);
    expect(b!.length, 3);
    expect(await cold.get('/workspace/other.png'), isNull);
    expect(ImgCache.keyOf(src), ImgCache.keyOf(src));
    expect(ImgCache.keyOf(src), isNot(ImgCache.keyOf('/workspace/other.png')));
  });

}
