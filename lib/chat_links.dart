import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;

import 'design.dart';
import 'glass.dart';

/// Inline pattern that claims bare http(s) URLs — including ones inside
/// inline code spans (`backticks`), which the bare-URL markdown pass skips —
/// and renders them as tappable links. Markdown link syntax stays untouched
/// via the lookbehinds (label after `[`, target after `](`).
InlinePattern chatUrlPattern(BuildContext context) => InlinePattern(
      pattern: RegExp(r"(?<!\]\()(?<!\[)https?://[^\s`<>）】」』》\]]+"),
      builder: (context, match, style) {
        final shown = match.group(0)!;
        return TextSpan(
          text: shown,
          style: (style).copyWith(
              color: D.accent, decoration: TextDecoration.underline),
          recognizer: TapGestureRecognizer()
            ..onTap = () => openChatLink(context, trimLinkUrl(shown)),
        );
      },
    );

/// Strip sentence punctuation a message trails onto a bare URL.
String trimLinkUrl(String raw) {
  const trailing = '.,;:!?。，、；：！？）】」』》)]}>';
  var s = raw;
  while (s.isNotEmpty && trailing.contains(s[s.length - 1])) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// A code fence whose whitespace-stripped content is exactly one http(s) URL
/// (agents wrap download links in fences, and long ones wrap mid-URL).
/// Returns the joined URL, or null when the fence is real code.
String? flatUrlOf(String code) {
  final flat = code.trim().replaceAll(RegExp(r'\s+'), '');
  if (flat.length > 2048 || !flat.startsWith('http')) return null;
  final u = Uri.tryParse(flat);
  if (u == null || (u.host.isEmpty && u.path.isEmpty)) return null;
  return flat;
}

/// Every APK file URL in a message body, in order, deduplicated — the
/// message's action row renders one Download button per entry. Scans both
/// line-by-line (backticked URLs stay isolated per line) and the
/// whitespace/backtick-stripped whole body (URLs soft-wrapped across lines
/// inside a fence rejoin), keeping only matches that really end in `.apk`.
List<Uri> apkAttachmentUrls(String body) {
  const trailing = '.,;:!?。，、；：！？）】」』》)]}>';
  const stopAt = r'[^\s<>()\[\]{}"•，。；：！？（）【】「」『』》]+';
  final urls = <Uri>[];
  void scan(String text) {
    for (final m in RegExp('https?://$stopAt').allMatches(text)) {
      var raw = m[0]!;
      while (raw.isNotEmpty && trailing.contains(raw[raw.length - 1])) {
        raw = raw.substring(0, raw.length - 1);
      }
      final u = Uri.tryParse(raw);
      if (u == null || u.host.isEmpty) continue;
      if (!u.path.toLowerCase().endsWith('.apk')) continue;
      if (urls.any((x) => x.toString() == u.toString())) continue;
      urls.add(u);
    }
  }

  scan(body.replaceAll(RegExp(r'[\s`]'), ''));
  for (final line in body.split('\n')) {
    scan(line.replaceAll(RegExp(r'[\s`]'), ''));
  }
  return urls;
}

/// A chat link tap: APK files download in-app and hand straight to the
/// system installer; everything else opens in the system browser, with a
/// copy-dialog fallback when the browser refuses the URL.
Future<void> openChatLink(BuildContext context, String url) async {
  final raw = url.trim();
  final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
  if (uri != null && uri.path.toLowerCase().endsWith('.apk')) {
    await showDDialog(context, (c) => ApkProgressDialog(url: raw, name: uri.pathSegments.last));
    return;
  }
  final ok = await openExternalUrl(raw);
  if (!ok && context.mounted) {
    await showDDialog(context, (c) => LinkFallbackDialog(url: raw));
  }
}

/// Download an APK in-app (progress dialog) and launch the system installer
/// through the same FileProvider grant the updater uses.
class ApkProgressDialog extends StatefulWidget {
  const ApkProgressDialog({super.key, required this.url, required this.name});
  final String url;
  final String name;
  @override
  State<ApkProgressDialog> createState() => ApkProgressDialogState();
}

class ApkProgressDialogState extends State<ApkProgressDialog> {
  double? progress;
  String? error;
  String? note;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final client = http.Client();
      final res = await client.send(http.Request('GET', Uri.parse(widget.url)));
      if (res.statusCode != 200) throw '下载失败（代码 ${res.statusCode}）';
      final total = res.contentLength ?? 0;
      final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}apks');
      await dir.create(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}${widget.name}');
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
      await const MethodChannel('app/updater').invokeMethod('installApk', {'path': file.path});
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
          note = '安装器已启动，按提示确认安装。';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
          error = '下载失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
            Text('安装包下载', textDirection: dDirOf('安装包下载'), style: txt(17, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 10),
            Text(widget.name, textDirection: TextDirection.ltr, maxLines: 2, overflow: TextOverflow.ellipsis, style: txt(13, color: D.muted)),
            if (progress != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(D.rPill),
                child: LinearProgressIndicator(value: progress, minHeight: 5, backgroundColor: D.surfaceHi, color: D.accent),
              ),
              const SizedBox(height: 6),
              Text('已下载 ${(progress! * 100).toStringAsFixed(0)}%', textDirection: TextDirection.ltr, style: txt(11.5, color: D.muted)),
            ],
            if (note != null) ...[
              const SizedBox(height: 12),
              Text(note!, textDirection: dDirOf(note!), style: txt(13, color: D.muted)),
            ],
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 16),
            DBtn(label: busy ? '请稍候…' : '关闭', kind: DBtnKind.outline, onPressed: busy ? null : () => Navigator.of(context).pop()),
          ]),
        ),
      ),
    );
  }
}

/// The system browser refused a link: offer the URL verbatim, copyable.
class LinkFallbackDialog extends StatelessWidget {
  const LinkFallbackDialog({super.key, required this.url});
  final String url;
  @override
  Widget build(BuildContext context) {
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
            Text('无法打开链接', textDirection: dDirOf('无法打开链接'), style: txt(17, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 10),
            Text(url, textDirection: TextDirection.ltr, style: txt(12.5, color: D.muted, height: 1.5)),
            const SizedBox(height: 16),
            DBtn(label: '复制链接', icon: tb.Copy.new, onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) Navigator.of(context).pop();
            }),
            const SizedBox(height: 8),
            DBtn(label: '关闭', kind: DBtnKind.outline, onPressed: () => Navigator.of(context).pop()),
          ]),
        ),
      ),
    );
  }
}

