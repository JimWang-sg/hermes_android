// Regression tests for the refactor: pure helpers stay testable after the
// drawer/link/About code moved out of main.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/about.dart';
import 'package:hermes_mobile/design.dart';
import 'package:hermes_mobile/chat_links.dart' as app;
import 'package:hermes_mobile/version.dart';
import 'package:hermes_mobile/store.dart';

void main() {
  test('release manifest: tag build number and APK asset', () {
    final m = parseReleaseManifest({
      'tag_name': 'v1.5.2+19',
      'body': 'notes here',
      'assets': [
        {'name': 'readme.txt', 'browser_download_url': 'https://x/readme.txt'},
        {'name': 'app.apk', 'browser_download_url': 'https://x/app.apk'},
        {'name': 'SHA256SUMS.txt', 'browser_download_url': 'https://x/SHA256SUMS.txt'},
      ],
    });
    expect(m['version'], '1.5.2');
    expect(m['versionCode'], 19);
    expect(m['url'], 'https://x/app.apk');
    expect(m['shaUrl'], 'https://x/SHA256SUMS.txt');
    expect(m['notes'], 'notes here');
  });

  test('release without SHA256SUMS.txt leaves shaUrl null (installer refuses)', () {
    final m = parseReleaseManifest({
      'tag_name': 'v1.5.2+19',
      'assets': [{'name': 'app.apk', 'browser_download_url': 'https://x/app.apk'}],
    });
    expect(m['shaUrl'], isNull);
  });

  test('SHA256SUMS.txt: picks the line for the APK and ignores other files', () {
    const sums = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  readme.txt\r\n'
        '10AC80BD83A3EAD7FE77ED2505F8BBB4AD9254EC3ADB5DC489A09B9F04876145  *app.apk\n';
    expect(parseSha256Sums(sums, 'app.apk'),
        '10ac80bd83a3ead7fe77ed2505f8bbb4ad9254ec3adb5dc489a09b9f04876145');
    expect(parseSha256Sums(sums, 'other.apk'), isNull);
    expect(parseSha256Sums('not a checksum file', 'app.apk'), isNull);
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

  modelSyncTests();
  pinOrderTests();
  pinMergeTests();
  dedupeSessionRowsTests();
  test('version constants match pubspec (single source contract)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version: (\d+\.\d+\.\d+)\+(\d+)$', multiLine: true).firstMatch(pubspec);
    expect(m, isNotNull);
    expect(m!.group(1), kAppVersion);
    expect(int.parse(m.group(2)!), kAppBuild);
  });
}

// Model catalog must come straight from the server payload, with no manual
// entries needed; unauthenticated/anonymous rows are skipped.

void modelSyncTests() {
  test('server model payload parses all authenticated models in order', () {
    final opts = modelOptionsFromPayload({
      'model': 'hy4flash-free',
      'provider': 'workbuddy',
      'providers': [
        {'slug': 'workbuddy', 'name': 'WorkBuddy', 'authenticated': true, 'models': ['auto', 'hy4flash-free']},
        {'slug': 'agnes', 'name': 'Agnes', 'authenticated': true, 'models': ['agnes-3.0-flash']},
        {'slug': 'locked', 'authenticated': false, 'models': ['hidden-model']},
      ],
    });
    expect(opts.map((o) => '${o.provider}/${o.model}').toList(), [
      'workbuddy/auto', 'workbuddy/hy4flash-free', 'agnes/agnes-3.0-flash',
    ]);
    expect(opts.first.providerName, 'WorkBuddy');
  });
}

// Drawer pinning: pinned rows come first, stable inside each group.
void pinOrderTests() {
  test('orderSessions puts pinned first and keeps relative order', () {
    SessionRow row(String id, {bool pinned = false}) =>
        SessionRow(id, id, 'mobile', 0, 1, pinned: pinned);
    final ordered = orderSessions([
      row('a'), row('b', pinned: true), row('c'), row('d', pinned: true),
    ]);
    expect(ordered.map((s) => s.id).toList(), ['b', 'd', 'a', 'c']);
    expect(row('x').copyWith(pinned: true).pinned, isTrue);
  });
}

// Refresh through the WS fallback (no `pinned` field) must keep known pins.
void pinMergeTests() {
  test('missing pinned key preserves the previous state', () {
    bool merge(Map<String, dynamic> row, bool? known) =>
        row.containsKey('pinned') ? row['pinned'] == true : (known ?? false);
    expect(merge({'id': 'a'}, true), isTrue);
    expect(merge({'id': 'a', 'pinned': false}, true), isFalse);
    expect(merge({'id': 'b'}, null), isFalse);
  });
}

// Paging with include_pinned repeats pinned rows; the drawer must show each once.
void dedupeSessionRowsTests() {
  test('dedupeSessionRows drops repeated ids and keeps order', () {
    final rows = dedupeSessionRows([
      {'id': 'a', 'pinned': true},
      {'id': 'b', 'pinned': false},
      {'id': 'a', 'pinned': true},
      {'id': 'c', 'pinned': false},
    ]);
    expect(rows.map((r) => r['id']).toList(), ['a', 'b', 'c']);
  });
}
