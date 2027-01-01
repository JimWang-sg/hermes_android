import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'about.dart';
import 'storage.dart';
import 'version.dart';

/// Background update check: at most once a day asks GitHub for the latest
/// release and remembers a newer version so Settings → 版本与更新 can show it.
/// The newer release's manifest is kept on disk so the home page can offer it
/// on every launch (until the user installs it or skips that version).
/// It never downloads or installs anything itself — the dialog does that and
/// verifies the APK against the release's SHA256SUMS.txt.
class UpdateCheck {
  UpdateCheck._();

  static const repo = 'JimWang-sg/hermes_android';
  static const _interval = Duration(days: 1);

  /// Version string of a newer release, or null when up to date / unknown.
  static final ValueNotifier<String?> latest = ValueNotifier<String?>(null);

  /// [check] is the network fetch, injectable for tests; it returns the parsed
  /// release manifest (see parseReleaseManifest). [minGap] is the shortest gap
  /// between two checks: a day at launch, a much shorter one when the app comes
  /// back to the foreground so a release made today is not missed until tomorrow.
  static Future<void> maybeCheck({
    DateTime Function() clock = DateTime.now,
    Future<Map<String, dynamic>> Function()? check,
    int? lastAt,
    Future<void> Function(int ms)? saveAt,
    Duration minGap = _interval,
  }) async {
    try {
      final now = clock().millisecondsSinceEpoch;
      final last = lastAt ?? await lastUpdateCheckAt();
      if (last != 0 && now - last < minGap.inMilliseconds) return;
      final m = await (check ?? _fetch)();
      await (saveAt ?? saveUpdateCheckAt)(now);
      final code = m['versionCode'] as int? ?? 0;
      if (code > kAppBuild) {
        latest.value = m['version'] as String?;
        await savePending(m);
      } else {
        await clearPending();
      }
    } catch (_) {
      // Offline or rate-limited: try again on a later launch.
    }
  }

  /// The newer release found by the last check, unless the user skipped it.
  /// Returns null when the app is up to date or the user chose 忽略此版本.
  static Future<Map<String, dynamic>?> pending() async {
    try {
      final f = await _pendingFile();
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString());
      if (m is! Map) return null;
      final code = m['versionCode'] as int? ?? 0;
      if (code <= kAppBuild) return null;
      if (await skippedCode() == code) return null;
      return Map<String, dynamic>.from(m);
    } catch (_) {
      return null;
    }
  }

  /// Remembers a release the user tapped 忽略此版本 on.
  static Future<void> skipVersion(int code) async {
    try {
      final f = await _skipFile();
      await f.writeAsString('$code');
    } catch (_) {}
  }

  static Future<int> skippedCode() async {
    try {
      final f = await _skipFile();
      if (!await f.exists()) return 0;
      return int.tryParse((await f.readAsString()).trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> savePending(Map<String, dynamic> m) async {
    try {
      final f = await _pendingFile();
      await f.writeAsString(jsonEncode(m));
    } catch (_) {}
  }

  static Future<void> clearPending() async {
    try {
      final f = await _pendingFile();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<File> _pendingFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/pending_update.json');
  }

  static Future<File> _skipFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/skipped_update.txt');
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
