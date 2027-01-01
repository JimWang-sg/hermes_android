import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;

import 'design.dart';
import 'glass.dart';
import 'log.dart';
import 'version.dart';


/// Pure parser for a GitHub `releases/latest` payload. Tag shape is
/// `vX.Y.Z+<build>`; the build number (not the version string) fences
/// versionCode. Keep this free of widget/network state for tests.
Map<String, dynamic> parseReleaseManifest(Map rel) {
  final tag = (rel['tag_name'] as String? ?? '').split('+');
  final code = int.tryParse(tag.length > 1 ? tag[1] : '') ?? 0;
  if (code == 0) throw '发布信息无法解析（tag ${rel['tag_name']}）';
  final assets = (rel['assets'] as List? ?? const []);
  final apk = assets.map((a) => a as Map).firstWhere(
      (a) => (a['name'] as String? ?? '').endsWith('.apk'),
      orElse: () => throw '发布里没有 APK 安装包');
  final sums = assets.map((a) => a as Map).where(
      (a) => (a['name'] as String? ?? '') == 'SHA256SUMS.txt');
  return {
    'version': tag[0].replaceFirst(RegExp(r'^v'), ''),
    'versionCode': code,
    'url': apk['browser_download_url'],
    'name': apk['name'],
    'shaUrl': sums.isEmpty ? null : sums.first['browser_download_url'],
    'notes': rel['body'] is String ? rel['body'] as String : '',
  };
}

/// Picks the SHA-256 for [fileName] out of a `sha256sum`-style listing
/// (`<hex>  <name>` per line). Returns lowercase hex, or null when the file
/// is not listed. Pure so the installer's check is unit-testable.
String? parseSha256Sums(String content, String fileName) {
  final line = RegExp(r'^([0-9a-fA-F]{64})[ ]+[*]?(.+)$');
  for (final raw in const LineSplitter().convert(content)) {
    final m = line.firstMatch(raw.trim());
    if (m == null) continue;
    if (m.group(2)!.trim() == fileName) return m.group(1)!.toLowerCase();
  }
  return null;
}

/// Release identity + in-app updater (About page). The update manifest comes
/// from GitHub `releases/latest`; comparing versionCode (not the version
/// string) decides the offer. Downloads are checked against the release's
/// SHA256SUMS.txt before the installer is launched.
class ReleaseInfoDialog extends StatefulWidget {
  const ReleaseInfoDialog({super.key, required this.baseUrl, this.initialManifest, this.onSkip});
  final String baseUrl;

  /// A newer release already found by [UpdateCheck]: the dialog opens straight
  /// on the offer instead of waiting for a 检查更新 tap (auto-update prompt).
  final Map<String, dynamic>? initialManifest;

  /// Called when the user taps 忽略此版本 (only offered with [initialManifest]).
  final Future<void> Function(int versionCode)? onSkip;
  @override
  State<ReleaseInfoDialog> createState() => ReleaseInfoDialogState();
}

class ReleaseInfoDialogState extends State<ReleaseInfoDialog> {
  static const _repo = 'JimWang-sg/hermes_android';
  String? note;
  String? error;
  /// The offered update: [version, code, downloadUrl] parsed from the latest
  /// GitHub release (tag `v1.4.6+13`).
  Map<String, dynamic>? manifest;
  double? progress;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final m = widget.initialManifest;
    if (m != null) {
      manifest = m;
      note = '发现新版本 ${m['version']}（构建 ${m['versionCode']}）'
          '${(m['notes'] as String? ?? '').isNotEmpty ? '：${m['notes']}' : ''}';
    }
  }

  Future<Map<String, dynamic>> _fetchGitHub() async {
    final r = await http
        .get(Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
            headers: {'User-Agent': 'hermes-mobile', 'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw 'GitHub 无响应（代码 ${r.statusCode}）';
    return parseReleaseManifest(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }

  Future<void> _check() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      note = '正在检查更新…';
      manifest = null;
      progress = null;
    });
    try {
      final m = await _fetchGitHub();
      final code = m['versionCode'] as int;
      if (code <= kAppBuild) {
        setState(() {
          busy = false;
          manifest = null;
          note = '已是最新版本（$kAppVersion，构建 $kAppBuild）。';
        });
        return;
      }
      setState(() {
        busy = false;
        manifest = m;
        note = '发现新版本 ${m['version']}（构建 $code）'
            '${(m['notes'] as String).isNotEmpty ? '：${m['notes']}' : ''}';
      });
    } on TimeoutException {
      setState(() {
        busy = false;
        error = '连接 GitHub 超时，请检查网络。';
      });
    } catch (e) {
      setState(() {
        busy = false;
        error = '检查更新失败：$e';
      });
    }
  }

  Future<String> _expectedSha256(String shaUrl, String fileName) async {
    final r = await http.get(Uri.parse(shaUrl), headers: {'User-Agent': 'hermes-mobile'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw '校验文件下载失败（代码 ${r.statusCode}）';
    final sha = parseSha256Sums(utf8.decode(r.bodyBytes), fileName);
    if (sha == null) throw '校验文件里没有 $fileName 的 SHA-256';
    return sha;
  }

  Future<void> _downloadAndInstall() async {
    final m = manifest;
    if (m == null || busy) return;
    final name = m['name'] is String && (m['name'] as String).isNotEmpty ? m['name'] as String : 'app-release.apk';
    final shaUrl = m['shaUrl'];
    if (shaUrl is! String || shaUrl.isEmpty) {
      setState(() => error = '发布缺少 SHA256SUMS.txt，无法校验安装包，已取消更新。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
      note = '获取校验值…';
      progress = 0;
    });
    File? file;
    try {
      final expected = await _expectedSha256(shaUrl, name);
      // 自动推送可能已经把安装包下好并校验过：直接用，不再重复下载。
      final cachedDir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}apks');
      final cached = File('${cachedDir.path}${Platform.pathSeparator}$name');
      if (await cached.exists()) {
        final have = await sha256.bind(cached.openRead()).first;
        if (have.toString() == expected) {
          setState(() {
            busy = false;
            progress = null;
            note = '安装包已就绪，正在启动安装…';
          });
          await const MethodChannel('app/updater').invokeMethod('installApk', {'path': cached.path});
          if (mounted) setState(() => note = '安装器已启动，按提示确认安装。');
          return;
        }
        await cached.delete();
      }
      setState(() => note = '开始下载…');
      final client = http.Client();
      final res = await client.send(http.Request('GET', Uri.parse(m['url'] as String)));
      if (res.statusCode != 200) throw '下载失败（代码 ${res.statusCode}）';
      final total = res.contentLength ?? 0;
      final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}apks');
      await dir.create(recursive: true);
      // Drop installers left over from earlier updates.
      for (final old in dir.listSync().whereType<File>()) {
        if (old.uri.pathSegments.isNotEmpty && old.uri.pathSegments.last != name) {
          try {
            await old.delete();
          } catch (e) {
            AppLog.i.write('update.cleanup', e);
          }
        }
      }
      file = File('${dir.path}${Platform.pathSeparator}$name');
      final sink = file.openWrite(mode: FileMode.write);
      var received = 0;
      await for (final chunk in res.stream) {
        received += chunk.length;
        sink.add(chunk);
        if (total > 0 && mounted) setState(() => progress = received / total);
      }
      await sink.flush();
      await sink.close();
      client.close();
      setState(() => note = '正在校验安装包…');
      final actual = await sha256.bind(file.openRead()).first;
      if (actual.toString() != expected) {
        await file.delete();
        throw '安装包校验失败（SHA-256 不一致），已删除下载文件';
      }
      setState(() {
        busy = false;
        progress = null;
        note = '校验通过，正在启动安装…';
      });
      await const MethodChannel('app/updater').invokeMethod('installApk', {'path': file.path});
      if (mounted) setState(() => note = '安装器已启动，按提示确认安装。');
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
          error = '下载更新失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final offered = manifest != null && (manifest!['versionCode'] as int? ?? 0) > kAppBuild;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: DGlass(
          radius: 28,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(manifest != null && widget.initialManifest != null
                    ? '发现新版本 ${manifest!['version']}'
                    : '关于',
                textDirection: dDirOf('关于'), style: txt(17, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 14),
            Row(children: [
              ic(tb.InfoCircle.new, size: 18, color: D.accent),
              const SizedBox(width: 10),
              Expanded(child: Text('Hermes 手机端', style: txt(14.5, weight: FontWeight.w600))),
              Text('版本 $kAppVersion（构建 $kAppBuild）', style: txt(12.5, color: D.muted)),
            ]),
            if (note != null) ...[
              const SizedBox(height: 12),
              Text(note!, textDirection: dDirOf(note!), style: txt(13, color: D.muted, height: 1.55)),
            ],
            if (progress != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(D.rPill),
                child: LinearProgressIndicator(value: progress, minHeight: 5, backgroundColor: D.surfaceHi, color: D.accent),
              ),
              const SizedBox(height: 6),
              Text('已下载 ${(progress! * 100).toStringAsFixed(0)}%', textDirection: TextDirection.ltr, style: txt(11.5, color: D.muted)),
            ],
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 18),
            DBtn(
              label: offered ? '下载并安装 ${manifest!['version']}' : (busy ? '请稍候…' : '检查更新'),
              icon: offered ? tb.Download.new : tb.Refresh.new,
              onPressed: busy ? null : (offered ? _downloadAndInstall : _check),
            ),
            const SizedBox(height: 8),
            DBtn(label: '诊断日志', icon: tb.Bookmark.new, onPressed: () async {
              await showDDialog(context, (c) => const _LogDialog());
            }),
            if (widget.onSkip != null && manifest != null) ...[
              const SizedBox(height: 8),
              DBtn(
                label: '忽略此版本',
                kind: DBtnKind.outline,
                onPressed: busy ? null : () async {
                  await widget.onSkip!(manifest!['versionCode'] as int);
                  if (mounted) Navigator.of(context).pop(false);
                },
              ),
            ],
            const SizedBox(height: 8),
            DBtn(label: '关闭', kind: DBtnKind.outline, onPressed: busy ? null : () => Navigator.of(context).pop(false)),
          ]),
        ),
      ),
    );
  }
}


/// Copyable view of recent swallowed errors (bounded ring buffer).
class _LogDialog extends StatelessWidget {
  const _LogDialog();
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppLog.i.revision,
      builder: (context, _, _) {
        final lines = AppLog.i.snapshot();
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 520),
            child: DGlass(
              radius: 28,
              panel: true,
              tint: G.panelTint,
              pad: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('诊断日志', textDirection: dDirOf('诊断日志'), style: txt(17, weight: FontWeight.w700)),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    child: SelectableText(
                      lines.isEmpty ? '暂无错误记录' : lines.join('\n'),
                      style: txt(11.5, color: D.muted, height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                DBtn(label: '复制全部', icon: tb.Copy.new, onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: lines.join('\n')));
                  if (context.mounted) Navigator.of(context).pop();
                }),
                const SizedBox(height: 8),
                DBtn(label: '关闭', kind: DBtnKind.outline, onPressed: () => Navigator.of(context).pop()),
              ]),
            ),
          ),
        );
      },
    );
  }
}
