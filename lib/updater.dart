import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'about.dart';
import 'storage.dart';
import 'version.dart';

/// Background update check: at most once a day asks GitHub for the latest
/// release and remembers a newer version so Settings → 版本与更新 can show it.
/// It never downloads or installs anything itself — the dialog does that and
/// verifies the APK against the release's SHA256SUMS.txt.
class UpdateCheck {
  UpdateCheck._();

  static const repo = 'JimWang-sg/hermes_android';
  static const _interval = Duration(days: 1);

  /// Version string of a newer release, or null when up to date / unknown.
  static final ValueNotifier<String?> latest = ValueNotifier<String?>(null);

  /// [check] is the network fetch, injectable for tests; it returns the parsed
  /// release manifest (see parseReleaseManifest).
  static Future<void> maybeCheck({
    DateTime Function() clock = DateTime.now,
    Future<Map<String, dynamic>> Function()? check,
    int? lastAt,
    Future<void> Function(int ms)? saveAt,
  }) async {
    try {
      final now = clock().millisecondsSinceEpoch;
      final last = lastAt ?? await lastUpdateCheckAt();
      if (last != 0 && now - last < _interval.inMilliseconds) return;
      final m = await (check ?? _fetch)();
      await (saveAt ?? saveUpdateCheckAt)(now);
      final code = m['versionCode'] as int? ?? 0;
      if (code > kAppBuild) latest.value = m['version'] as String?;
    } catch (_) {
      // Offline or rate-limited: try again on a later launch.
    }
  }

  static Future<Map<String, dynamic>> _fetch() async {
    final r = await http
        .get(Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
            headers: {'User-Agent': 'hermes-mobile', 'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw 'GitHub 无响应（代码 ${r.statusCode}）';
    return parseReleaseManifest(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }
}
