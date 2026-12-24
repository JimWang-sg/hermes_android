part of '../main.dart';

class AttachChip extends StatelessWidget {
  const AttachChip({super.key, required this.a, required this.onRemove, this.onRetry});
  final Attachment a;
  final void Function(Attachment) onRemove;
  final void Function(Attachment)? onRetry;

  @override
  Widget build(BuildContext context) {
    final thumb = a.isImage && a.bytes.isNotEmpty && a.error == null;
    if (thumb) {
      return Tooltip(
        message: a.name,
        child: Stack(clipBehavior: Clip.none, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(D.rSm),
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(fit: StackFit.expand, children: [
                Image.memory(a.bytes is Uint8List ? a.bytes as Uint8List : Uint8List.fromList(a.bytes),
                    fit: BoxFit.cover, gaplessPlayback: true,
                    errorBuilder: (_, _, _) => Container(color: D.surfaceHi, child: Center(child: ic(tb.Photo.new, size: 18)))),
                if (a.uploading)
                  Container(
                    color: Colors.black.withValues(alpha: 0.45),
                    child: Center(
                      child: RepaintBoundary(
                        child: a.progress == null
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.fg))
                            : SizedBox(
                                width: 30,
                                height: 30,
                                child: Stack(fit: StackFit.expand, children: [
                                  CircularProgressIndicator(
                                      value: a.progress, strokeWidth: 2.2, color: D.fg, backgroundColor: Colors.white24),
                                  Center(
                                      child: Text('${(a.progress! * 100).round()}',
                                          style: txt(9.5, color: D.fg, weight: FontWeight.w700))),
                                ]),
                              ),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          PositionedDirectional(
            top: -6,
            end: -6,
            child: Material(
              color: D.surfaceHi,
              shape: CircleBorder(side: BorderSide(color: D.bg, width: 2)),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  H.fire(Hx.light);
                  onRemove(a);
                },
                child: SizedBox(width: 24, height: 24, child: Center(child: ic(tb.X.new, size: 12, color: D.fg))),
              ),
            ),
          ),
        ]),
      );
    }
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: D.surfaceHi,
        borderRadius: BorderRadius.circular(D.rSm),
        border: Border.all(color: a.error == null ? D.borderSoft : D.danger),
      ),
      child: InkWell(
        onTap: a.error != null && onRetry != null ? () => onRetry!(a) : null,
        borderRadius: BorderRadius.circular(D.rSm),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
        a.uploading
            ? RepaintBoundary(
                child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        value: a.progress, strokeWidth: 1.8, color: D.accent, backgroundColor: D.borderSoft)))
            : Tooltip(
                message: a.error == null ? a.name : '上传失败，点此重试：${a.error}',
                child: ic(a.error == null ? _fileIcon(a.name) : tb.AlertCircle.new,
                    size: 15, color: a.error == null ? D.accent : D.danger),
              ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: txt(12.5)),
              if (a.uploading && a.progress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                        width: 64,
                        height: 3,
                        child: LinearProgressIndicator(
                            value: a.progress, minHeight: 3, backgroundColor: D.borderSoft, color: D.accent)),
                    const SizedBox(width: 6),
                    Text('${(a.progress! * 100).round()}%', style: txt(10.5, color: D.muted)),
                  ]),
                ),
            ],
          ),
        ),
        const SizedBox(width: 2),
        DIconBtn(icon: tb.X.new, size: 28, onPressed: () => onRemove(a)),
      ]),
      ),
    );
  }
}

class VideoCard extends StatefulWidget {
  const VideoCard({super.key, required String this.url}) : filePath = null;
  const VideoCard.file({super.key, required String this.filePath}) : url = null;
  final String? url;
  final String? filePath;
  @override
  State<VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<VideoCard> {
  VideoPlayerController? _c;
  bool _loading = false;
  String? _error;
  bool _wasPlaying = false;

  Future<void> _toggle() async {
    final c = _c;
    if (c == null) {
      if (_loading) return;
      setState(() {
        _loading = true;
        _error = null;
      });
      final ctrl = widget.filePath != null
          ? VideoPlayerController.file(File(widget.filePath!))
          : VideoPlayerController.networkUrl(Uri.parse(widget.url!));
      try {
        await ctrl.initialize();
        await ctrl.play();
      } catch (_) {
        unawaited(ctrl.dispose());
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '视频无法播放';
          });
        }
        return;
      }
      if (!mounted) {
        unawaited(ctrl.dispose());
        return;
      }
      ctrl.addListener(_onTick);
      setState(() {
        _c = ctrl;
        _loading = false;
      });
      return;
    }
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.isCompleted) await c.seekTo(Duration.zero);
      await c.play();
    }
  }

  // Rebuild only when the playing state flips, so the play/pause icon tracks
  // the video without rebuilding on every position update.
  void _onTick() {
    final c = _c;
    if (c == null || !mounted) return;
    if (c.value.isPlaying != _wasPlaying || c.value.isCompleted) {
      _wasPlaying = c.value.isPlaying;
      setState(() {});
    }
  }

  @override
  void dispose() {
    _c?.removeListener(_onTick);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final initialized = c != null && c.value.isInitialized;
    return DCard(
      color: D.surfaceHi,
      radius: D.rMd,
      border: D.borderSoft,
      pad: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        GestureDetector(
          onTap: _toggle,
          child: initialized
              ? AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c))
              : AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Container(
                    color: Colors.black,
                    child: Center(
                      child: _loading
                          ? RepaintBoundary(
                              child: SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: D.accent)))
                          : _error != null
                              ? Column(mainAxisSize: MainAxisSize.min, children: [
                                  ic(tb.PhotoOff.new, size: 26, color: D.muted),
                                  const SizedBox(height: 8),
                                  Text(_error!,
                                      textDirection: TextDirection.ltr,
                                      style: txt(12.5, color: D.muted)),
                                ])
                              : Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                      color: D.accent.withValues(alpha: 0.92),
                                      shape: BoxShape.circle),
                                  child: Center(
                                      child: ic(tb.PlayerPlay.new,
                                          size: 26, color: D.onAccent)),
                                ),
                    ),
                  ),
                ),
        ),
        if (initialized)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              DIconBtn(
                icon: c.value.isPlaying ? tb.PlayerPause.new : tb.PlayerPlay.new,
                size: 34,
                tooltip: c.value.isPlaying ? '暂停' : '播放',
                onPressed: _toggle,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: VideoProgressIndicator(c,
                    allowScrubbing: true,
                    colors: VideoProgressColors(
                        playedColor: D.accent,
                        bufferedColor: D.borderSoft,
                        backgroundColor: D.borderSoft)),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: c,
                builder: (context, v, _) => Text(
                    '${_fmtTime(v.position)} / ${_fmtTime(v.duration)}',
                    textDirection: TextDirection.ltr,
                    style: txt(11.5, color: D.muted)),
              ),
              if (widget.url != null)
                DIconBtn(
                  icon: tb.ExternalLink.new,
                  size: 34,
                  tooltip: '在浏览器中打开',
                  onPressed: () => openExternalUrl(widget.url!),
                ),
            ]),
          )
        else if (_error != null && widget.url != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: DBtn(
              label: '在浏览器中打开',
              icon: tb.ExternalLink.new,
              kind: DBtnKind.outline,
              onPressed: () => openExternalUrl(widget.url!),
            ),
          ),
      ]),
    );
  }
}

class InlineImage extends StatefulWidget {
  const InlineImage({super.key, required this.source, this.width, this.height});
  final String source;
  final double? width;
  final double? height;
  @override
  State<InlineImage> createState() => _InlineImageState();
}

class _InlineImageState extends State<InlineImage> {
  // Image.memory keys its cache by the bytes object identity. Copying the
  // list on every build re-decodes and visibly flashes the picture on every
  // store notification, so keep ONE Uint8List for the lifetime of the image.
  Uint8List? _bytes;
  String? _error;
  bool _busy = false;
  bool _saving = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  /// A 302 to a login page also returns 200 with HTML — never feed that to
  /// Image.memory (it decodes to nothing and leaves an empty box).
  static bool _looksLikeImage(List<int> b) {
    if (b.length < 12) return false;
    final h = b;
    if (h[0] == 0x89 && h[1] == 0x50 && h[2] == 0x4E && h[3] == 0x47) return true; // PNG
    if (h[0] == 0xFF && h[1] == 0xD8 && h[2] == 0xFF) return true; // JPEG
    if (h[0] == 0x47 && h[1] == 0x49 && h[2] == 0x46) return true; // GIF
    if (h[0] == 0x42 && h[1] == 0x4D) return true; // BMP
    if (h[0] == 0x52 && h[1] == 0x49 && h[2] == 0x46 && h[3] == 0x46 &&
        h[8] == 0x57 && h[9] == 0x45 && h[10] == 0x42 && h[11] == 0x50) {
      return true; // WEBP
    }
    return false;
  }

  /// Fetch an absolute image URL. A dead public host (retired domain) must
  /// not spin forever: try the gateway's own file services for the same file
  /// name IN PARALLEL and take the first success. 10 s cap per attempt.
  Future<List<int>> _downloadWithFallback(Uri uri) async {
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final api = currentApi;
    final base = api?.baseUrl ?? '';
    final host = Uri.tryParse(base)?.host ?? '';
    final candidates = <Uri>[
      uri,
      if (base.isNotEmpty && name.isNotEmpty) ...[
        Uri.parse('$base/files/$name'),
        Uri.parse('$base/$name'),
        if (host.isNotEmpty) Uri.parse('http://$host:8765/$name'),
        if (host.isNotEmpty) Uri.parse('http://$host:33302/$name'),
      ],
    ];

    final first = Completer<List<int>>();
    var pending = candidates.length;
    final failures = <String>[];
    for (final u in candidates) {
      unawaited(() async {
        try {
          final r = await http.get(u).timeout(const Duration(seconds: 10));
          if (r.statusCode == 200 && _looksLikeImage(r.bodyBytes)) {
            if (!first.isCompleted) {
              first.complete(r.bodyBytes);
              AppLog.i.write('image_ok', '${r.bodyBytes.length}B $u');
            }
            return;
          }
          failures.add('${r.statusCode}/${r.headers['content-type'] ?? '?'} $u');
        } catch (e) {
          failures.add('$e $u');
        } finally {
          pending--;
          if (pending == 0 && !first.isCompleted) {
            AppLog.i.write('image_fail', failures.join(' | '));
            first.completeError('图片加载失败：${uri.host}');
          }
        }
      }());
    }
    return first.future;
  }

  Future<void> _fetch() async {
    final src = widget.source;
    // Server files and URLs are cached on disk: reopening a session paints the
    // picture straight from the cache instead of pulling it again (no flash).
    final cacheable = isServerPath(src) || src.startsWith('http://') || src.startsWith('https://');
    if (cacheable) {
      final hit = await ImgCache.instance.get(src);
      if (hit != null) {
        if (mounted) {
          setState(() {
            _bytes = hit;
            _error = null;
            _busy = false;
          });
        }
        return;
      }
    }
    setState(() => _busy = true);
    try {
      List<int> b;
      if (isServerPath(src)) {
        final api = currentApi;
        if (api == null) throw '未连接服务器';
        b = await api.download(serverPathOf(src));
      } else if (src.startsWith('data:image/')) {
        final comma = src.indexOf(',');
        if (comma < 0) throw '图片数据无效';
        b = base64Decode(src.substring(comma + 1));
      } else {
        final uri = Uri.tryParse(src);
        if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
          throw '不支持的图片地址';
        }
        b = await _downloadWithFallback(uri);
      }
      final bytes = Uint8List.fromList(b);
      if (mounted) setState(() => _bytes = bytes);
      if (cacheable) unawaited(ImgCache.instance.put(src, bytes));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final b = _bytes;
    if (b == null || _saving) return;
    setState(() {
      _saving = true;
      _saved = false;
    });
    try {
      await Gal.putImageBytes(Uint8List.fromList(b),
          name: galImageName(widget.source));
      if (mounted) setState(() => _saved = true);
    } catch (e) {
      if (mounted) setState(() => _error = '保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openViewer() {
    final b = _bytes;
    if (b == null) return;
    showDialog(
        context: context,
        builder: (_) =>
            ImageViewerDialog(bytes: b, name: galImageName(widget.source)));
  }

  @override
  void didUpdateWidget(InlineImage old) {
    super.didUpdateWidget(old);
    if (widget.source != old.source) {
      _bytes = null;
      _error = null;
      _fetch();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Stack(children: [
        GestureDetector(
          onTap: _openViewer,
          child: RepaintBoundary(
            child: Image.memory(_bytes!, gaplessPlayback: true,
                width: (widget.width ?? 0) > 0 ? widget.width : null,
                height: (widget.height ?? 0) > 0 ? widget.height : null,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Container(
                    padding: const EdgeInsets.all(10),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      ic(tb.PhotoOff.new, size: 24, color: D.muted),
                      const SizedBox(height: 6),
                      Text('图片无法解码', style: txt(12, color: D.muted)),
                    ]))),
          ),
        ),
        Positioned(
          right: 6,
          bottom: 6,
          child: GestureDetector(
            onTap: _save,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle),
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : ic(_saved ? tb.Check.new : tb.Download.new,
                      size: 16, color: Colors.white),
            ),
          ),
        ),
      ]);
    }
    return Container(
      height: 120,
      alignment: Alignment.center,
      child: _busy
          ? RepaintBoundary(
              child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.8, color: D.accent)))
          : Column(mainAxisSize: MainAxisSize.min, children: [
              ic(tb.PhotoOff.new, size: 24, color: D.muted),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(_error!,
                    textDirection: TextDirection.ltr,
                    style: txt(11.5, color: D.muted)),
              ],
            ]),
    );
  }
}

class ImageViewerDialog extends StatefulWidget {
  const ImageViewerDialog({super.key, required this.bytes, required this.name});
  final List<int> bytes;
  final String name;
  @override
  State<ImageViewerDialog> createState() => _ImageViewerDialogState();
}

class _ImageViewerDialogState extends State<ImageViewerDialog> {
  late final Uint8List _uiBytes = Uint8List.fromList(widget.bytes);
  bool _saving = false;
  bool _saved = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saved = false;
      _error = null;
    });
    try {
      await Gal.putImageBytes(Uint8List.fromList(widget.bytes),
          name: widget.name);
      if (mounted) setState(() => _saved = true);
    } catch (e) {
      if (mounted) setState(() => _error = '保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: EdgeInsets.zero,
      // Expand to the whole screen: a Dialog otherwise shrinks to its child,
      // which capped zooming to the image's own box instead of the screen.
      child: SizedBox.expand(
        child: Stack(children: [
        Positioned.fill(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 5,
            boundaryMargin: const EdgeInsets.all(32),
            clipBehavior: Clip.hardEdge,
            child: SizedBox.expand(
              child: Image.memory(_uiBytes, gaplessPlayback: true, fit: BoxFit.contain),
            ),
          ),
        ),
        Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          right: 12,
          child: Container(
            decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                shape: BoxShape.circle),
            child: DIconBtn(
                icon: tb.X.new,
                size: 36,
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).maybePop()),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: MediaQuery.of(context).padding.bottom + 16,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!,
                      textDirection: TextDirection.ltr,
                      style: txt(12.5, color: D.danger)),
                ),
              DBtn(
                label: _saved ? '已保存到相册' : '保存到相册',
                icon: _saved ? tb.Check.new : tb.Download.new,
                onPressed: _saving ? null : _save,
              ),
            ]),
          ),
        ),
        ]),
      ),
    );
  }
}

class ServerVideoCard extends StatefulWidget {
  const ServerVideoCard({super.key, required this.path});
  final String path;
  @override
  State<ServerVideoCard> createState() => _ServerVideoCardState();
}

class _ServerVideoCardState extends State<ServerVideoCard> {
  String? _localPath;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final api = currentApi;
    if (api == null) {
      if (mounted) setState(() => _error = '未连接服务器');
      return;
    }
    setState(() => _busy = true);
    try {
      final b = await api.download(widget.path);
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/received/${widget.path.split('/').last}');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(b);
      if (mounted) setState(() => _localPath = f.path);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_localPath != null) return VideoCard.file(filePath: _localPath!);
    return DCard(
      color: D.surfaceHi,
      radius: D.rMd,
      border: D.borderSoft,
      pad: EdgeInsets.zero,
      child: Container(
        height: 120,
        alignment: Alignment.center,
        child: _busy
            ? RepaintBoundary(
                child: SizedBox(
                    width: 20,
                    height: 20,
                    child:
                        CircularProgressIndicator(strokeWidth: 1.8, color: D.accent)))
            : Column(mainAxisSize: MainAxisSize.min, children: [
                ic(tb.PhotoOff.new, size: 24, color: D.muted),
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  Text(_error!,
                      textDirection: TextDirection.ltr,
                      style: txt(11.5, color: D.muted)),
                ],
              ]),
      ),
    );
  }
}

class MediaCard extends StatefulWidget {
  const MediaCard({super.key, required this.path, this.compact = false});
  final String path;
  final bool compact;
  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool busy = false;
  List<int>? bytes;
  String? error;

  String get name => widget.path.split('/').last;
  bool get isImage => _fileIcon(name) == tb.Photo.new;

  @override
  void initState() {
    super.initState();
    if (isImage) _fetch();
  }

  Future<List<int>?> _fetch() async {
    final api = currentApi;
    if (api == null) return null;
    if (bytes != null) return bytes;
    // Image previews live in the same on-disk cache as inline images: reopening
    // a session paints the thumbnail straight from disk instead of re-pulling
    // it from the gateway every time the bubble is rebuilt.
    if (isImage) {
      final hit = await ImgCache.instance.get(widget.path);
      if (hit != null) {
        if (mounted) setState(() => bytes = hit);
        return hit;
      }
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final b = await api.download(widget.path);
      if (mounted) setState(() => bytes = b);
      if (isImage) unawaited(ImgCache.instance.put(widget.path, b));
      return b;
    } catch (e) {
      if (mounted) setState(() => error = '$e');
      return null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _open() async {
    final b = await _fetch();
    if (b == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final f = File('${dir.path}/received/$name');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(b);
    final r = await OpenFilex.open(f.path);
    if (r.type != ResultType.done && mounted) setState(() => error = '没有可打开此文件的应用程序');
  }

  @override
  Widget build(BuildContext context) {
    return DCard(
      color: D.surfaceHi,
      radius: D.rMd,
      border: D.borderSoft,
      pad: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(D.rMd),
        onTap: busy
            ? null
            : () {
                H.fire(Hx.light);
                _open();
              },
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (isImage && bytes != null)
            ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(D.rMd)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: widget.compact ? 220 : 320),
                child: Image.memory(bytes is Uint8List ? bytes as Uint8List : Uint8List.fromList(bytes!),
                    width: double.infinity, fit: BoxFit.cover, gaplessPlayback: true),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              ic(_fileIcon(name), size: 18, color: D.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: txt(13.5, weight: FontWeight.w600)),
                  Text(error ?? (bytes == null ? '点击下载并打开' : '点击打开'), textDirection: dDirOf(error ?? (bytes == null ? '点击下载并打开' : '点击打开')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: txt(11.5, color: error != null ? D.danger : D.muted)),
                ]),
              ),
              busy
                  ? RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.accent)))
                  : ic(bytes == null ? tb.Download.new : tb.Share.new, size: 17),
            ]),
          ),
        ]),
      ),
    );
  }
}
