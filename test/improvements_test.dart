// Regression tests for the refactor: pure helpers stay testable after the
// drawer/link/About code moved out of main.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/about.dart';
import 'package:hermes_mobile/design.dart';
import 'package:hermes_mobile/chat_links.dart' as app;
import 'package:hermes_mobile/version.dart';

void main() {
  test('release manifest: tag build number and APK asset', () {
    final m = parseReleaseManifest({
      'tag_name': 'v1.5.2+19',
      'body': 'notes here',
      'assets': [
        {'name': 'readme.txt', 'browser_download_url': 'https://x/readme.txt'},
        {'name': 'app.apk', 'browser_download_url': 'https://x/app.apk'},
      ],
    });
    expect(m['version'], '1.5.2');
    expect(m['versionCode'], 19);
    expect(m['url'], 'https://x/app.apk');
    expect(m['notes'], 'notes here');
  });

  test('release manifest without a build number or APK is rejected', () {
    expect(() => parseReleaseManifest({'tag_name': 'v1.5.2', 'assets': []}), throwsA(isA<Object>()));
    expect(() => parseReleaseManifest({'tag_name': 'v1.5.2+19', 'assets': []}), throwsA(isA<Object>()));
  });

  test('backticked URLs become real markdown links', () {
    const body = '- 局域网：`http://192.168.0.181:8765/bubble_shooter_zh.apk`';
    const link = '[http://192.168.0.181:8765/bubble_shooter_zh.apk](http://192.168.0.181:8765/bubble_shooter_zh.apk)';
    expect(linkifyBareUrls(body), contains(link));
    // Real code spans stay untouched.
    expect(linkifyBareUrls('use `foo(bar)` now'), contains('`foo(bar)`'));
  });

  test('APK links survive backticks, bullets and line breaks', () {
    const body = '- 局域网：`http://192.168.0.181:8765/bubble_shooter_zh.apk`\n'
        '- Tailscale：`http://100.106.234.78:33302/bubble_shooter_zh.apk`';
    final urls = app.apkAttachmentUrls(body).map((u) => u.toString()).toList();
    expect(urls, contains('http://192.168.0.181:8765/bubble_shooter_zh.apk'));
    expect(urls, contains('http://100.106.234.78:33302/bubble_shooter_zh.apk'));
    expect(urls.length, 2);
  });

  test('version constants match pubspec (single source contract)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version: (\d+\.\d+\.\d+)\+(\d+)$', multiLine: true).firstMatch(pubspec);
    expect(m, isNotNull);
    expect(m!.group(1), kAppVersion);
    expect(int.parse(m.group(2)!), kAppBuild);
  });
}
