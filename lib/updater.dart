import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'about.dart';
import 'log.dart';
import 'notify.dart';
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

  /// Path of the APK the background download finished for the pending release.
  /// Null until ready; the notification and 版本与更新 both use it.
  static final ValueNotifier<String?> readyPath = ValueNotifier<String?>(null);

  static String? _downloading;

  /// 自动推送：把待更新版本的 APK 在后台下好并校验 SHA-256，完成后发一条通知
  /// （点通知直接拉起安装器）。失败只记日志，用户仍可在「版本与更新」手动更新。
  static Future<void> autoDownload(Map<String, dynamic> m) async {
    final name = m['name'] as String? ?? '';
    final url = m['url'] as String?;
    final shaUrl = m['shaUrl'] as String?;
    final code = m['versionCode'] as int? ?? 0;
    if (name.isEmpty || url == null || shaUrl == null || code <= kAppBuild) return;
    if (_downloading == name) return;
    _downloading = name;
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/apks');
      await dir.create(recursive: true);
      final file = File('${dir.path}/$name');
      final expected = await _sha(shaUrl, name);
      if (await file.exists()) {
        final actual = (await sha256.bind(file.openRead()).first).toString();
        if (actual == expected) {
          readyPath.value = file.path;
          return;
        }
        await file.delete();
      }
      final client = http.Client();
      try {
        final res = await client.send(http.Request('GET', Uri.parse(url)));
        if (res.statusCode != 200) throw '下载失败（HTTP ${res.statusCode}）';
        final sink = file.openWrite(mode: FileMode.write);
        await for (final chunk in res.stream) {
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
      } finally {
        client.close();
      }
      final actual = (await sha256.bind(file.openRead()).first).toString();
      if (actual != expected) {
        await file.delete();
        throw 'SHA-256 不一致';
      }
      readyPath.value = file.path;
      await Notify.i.updateReady(version: '${m['version']}', path: file.path);
    } catch (e) {
      AppLog.i.write('updater.download', e);
    } finally {
      _downloading = null;
    }
  }

  static Future<String> _sha(String shaUrl, String name) async {
    final r = await http
        .get(Uri.parse(shaUrl), headers: {'User-Agent': 'hermes-mobile'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw '校验文件下载失败（HTTP ${r.statusCode}）';
    final sha = parseSha256Sums(utf8.decode(r.bodyBytes), name);
    if (sha == null) throw '校验文件里没有 $name';
    return sha;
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
