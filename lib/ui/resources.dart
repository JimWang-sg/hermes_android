part of '../main.dart';

/// Opens the resource browser for the gateway host: browse directories, preview
/// files, reference them into the draft, and download them to the phone.
Future<void> openResources(BuildContext context, HermesStore store) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => ResourcesPage(store: store)),
  );
}

/// Parent directory of an absolute POSIX path (`/` stays `/`).
String resParent(String path) {
  var p = path.trim();
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  if (p.isEmpty || p == '/') return '/';
  final i = p.lastIndexOf('/');
  return i <= 0 ? '/' : p.substring(0, i);
}

/// Joins a directory and a child name with a single slash.
String resJoin(String dir, String name) {
  if (dir.isEmpty || dir == '/') return '/$name';
  return dir.endsWith('/') ? '$dir$name' : '$dir/$name';
}

/// Breadcrumb trail of an absolute path, root first: `(label, fullPath)`.
List<(String, String)> resCrumbs(String path) {
  final out = <(String, String)>[('/', '/')];
  var acc = '';
  for (final part in path.split('/').where((s) => s.isNotEmpty)) {
    acc = '$acc/$part';
    out.add((part, acc));
  }
  return out;
}

enum ResKind { image, text, video, audio, other }

const _resImageExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp', 'svg'};
const _resVideoExts = {'mp4', 'mov', 'mkv', 'webm', 'avi', 'm4v', '3gp'};
const _resAudioExts = {'mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac', 'amr'};
const _resTextExts = {
  'txt', 'md', 'markdown', 'json', 'yaml', 'yml', 'toml', 'ini', 'cfg', 'conf', 'log', //
  'csv', 'tsv', 'xml', 'html', 'htm', 'css', 'js', 'ts', 'tsx', 'jsx', 'py', 'dart',
  'kt', 'java', 'go', 'rs', 'c', 'h', 'cpp', 'sh', 'bash', 'sql', 'env', 'gitignore',
};

String _resExtOf(String name) {
  final base = name.split('/').last;
  final i = base.lastIndexOf('.');
  if (i <= 0 || i == base.length - 1) return '';
  return base.substring(i + 1).toLowerCase();
}

ResKind resKindOf(String name) {
  final ext = _resExtOf(name);
  if (_resImageExts.contains(ext)) return ResKind.image;
  if (_resVideoExts.contains(ext)) return ResKind.video;
  if (_resAudioExts.contains(ext)) return ResKind.audio;
  if (_resTextExts.contains(ext)) return ResKind.text;
  return ResKind.other;
}

/// `1.2 MB` style size label.
String resSizeLabel(num bytes) {
  if (bytes < 1024) return '${bytes.round()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// `2026-12-20 10:44` style time label from epoch milliseconds.
String resTimeLabel(num mtimeMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(mtimeMs.round());
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// Filters directory rows by a case-insensitive name substring.
List<Map<String, dynamic>> resFilter(List<Map<String, dynamic>> entries, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return entries;
  return entries.where((e) => (e['name'] ?? '').toString().toLowerCase().contains(q)).toList();
}

/// Moves [dir] to the front of the recent list, de-duplicated and capped.
List<String> resPushRecent(List<String> recent, String dir, {int max = 8}) {
  if (dir.isEmpty) return recent;
  return [dir, ...recent.where((p) => p != dir)].take(max).toList();
}

IconCtor _resIcon(bool isDir, ResKind kind) {
  if (isDir) return tb.Folder.new;
  return switch (kind) {
    ResKind.image => tb.Photo.new,
    ResKind.video => tb.Video.new,
    ResKind.audio => tb.Music.new,
    ResKind.text => tb.FileText.new,
    ResKind.other => tb.File.new,
  };
}

/// Visible entries of a directory listing, folders first then by name; dot
/// files are hidden.
List<Map<String, dynamic>> resRows(List<Map<String, dynamic>> list) {
  bool isDir(Map<String, dynamic> e) => e['isDirectory'] == true || e['is_directory'] == true;
  return list
      .where((e) {
        final n = (e['name'] ?? '').toString();
        return n.isNotEmpty && !n.startsWith('.');
      })
      .toList()
    ..sort((a, b) {
      final fa = isDir(a), fb = isDir(b);
      if (fa != fb) return fa ? -1 : 1;
      return (a['name'] ?? '').toString().toLowerCase().compareTo((b['name'] ?? '').toString().toLowerCase());
    });
}

/// Browses the gateway host's files (read only): directories, preview, quote
/// into the conversation, download to the phone.
class ResourcesPage extends StatefulWidget {
  const ResourcesPage({super.key, required this.store});
  final HermesStore store;

  @override
  State<ResourcesPage> createState() => _ResourcesPageState();
}

class _ResourcesPageState extends State<ResourcesPage> with WidgetsBindingObserver {
  HermesApi? _api;
  String _dir = '';
  List<Map<String, dynamic>> _entries = const [];
  bool _loading = true;
  String? _error;
  final Set<String> _picked = {};
  final Map<String, String> _roots = {};
  String _rootLabel = '';
  final TextEditingController _search = TextEditingController();
  String _query = '';
  final Map<String, Map<String, dynamic>?> _stats = {};
  int _statGen = 0;
  List<String> _recent = const [];

  // Upload progress banner: which file of how many, its name, bytes sent/total.
  int _upIndex = 0;
  int _upCount = 0;
  String _upName = '';
  int _upSent = 0;
  int _upTotal = 0;
  DateTime _upTick = DateTime.now();

  static const _recentKey = 'res.recent';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadRecent());
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    super.dispose();
  }

  /// Coming back from the background re-reads the folder, so files written in
  /// the meantime appear without leaving and re-entering.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _dir.isNotEmpty && !_loading) {
      unawaited(_reload());
    }
  }

  /// Re-reads the current directory in place (pull-to-refresh, app resume):
  /// keeps the search query and selection, and drops cached stat entries so
  /// changed files show their new size and time.
  Future<void> _reload() async {
    final api = _api;
    final dir = _dir;
    if (api == null || dir.isEmpty) return;
    try {
      final list = await api.fsList(dir);
      if (!mounted || _dir != dir) return;
      final rows = resRows(list);
      _stats.removeWhere((k, _) => k.startsWith(dir == '/' ? '/' : '$dir/'));
      setState(() {
        _entries = rows;
        _error = null;
        _statGen++;
      });
      unawaited(_loadStats(rows));
    } catch (e) {
      if (mounted) DFeedback.show(context, '刷新失败：$e');
    }
  }

  Future<void> _loadRecent() async {
    try {
      final raw = await Connections.instance.kv.read(_recentKey);
      if (raw == null || raw.isEmpty) return;
      final arr = jsonDecode(raw);
      if (arr is List && mounted) setState(() => _recent = arr.whereType<String>().toList());
    } catch (e) {
      AppLog.i.write('res.recent', e);
    }
  }

  Future<void> _remember(String dir) async {
    if (dir.isEmpty) return;
    final next = resPushRecent(_recent, dir);
    if (mounted) setState(() => _recent = next);
    try {
      await Connections.instance.kv.write(_recentKey, jsonEncode(next));
    } catch (e) {
      AppLog.i.write('res.recent', e);
    }
  }

  /// Size + mtime for the visible files, fetched with at most 4 requests in
  /// flight and cached per path (the list endpoint carries no metadata).
  Future<void> _loadStats(List<Map<String, dynamic>> rows) async {
    final api = _api;
    if (api == null) return;
    final gen = _statGen;
    final todo = <String>[];
    for (final e in rows) {
      if (e['isDirectory'] == true || e['is_directory'] == true) continue;
      final p = (e['path'] ?? '').toString();
      if (p.isEmpty || _stats.containsKey(p)) continue;
      todo.add(p);
      if (todo.length >= 200) break;
    }
    if (todo.isEmpty) return;
    var i = 0;
    Future<void> worker() async {
      while (i < todo.length) {
        final p = todo[i++];
        if (gen != _statGen) return;
        try {
          _stats[p] = await api.fsStat(p);
        } catch (_) {
          _stats[p] = null;
        }
        if (mounted && gen == _statGen) setState(() {});
      }
    }

    await Future.wait([for (var k = 0; k < 4 && k < todo.length; k++) worker()]);
  }

  Future<void> _boot() async {
    final api = currentApi;
    _api = api;
    if (api == null) {
      setState(() {
        _loading = false;
        _error = '未连接网关';
      });
      return;
    }
    try {
      final cwd = await api.fsDefaultCwd();
      var home = resParent(cwd);
      try {
        final ws = await api.getJsonAuthed('/api/chat/workspaces');
        final h = (ws['home'] ?? '').toString();
        if (h.isNotEmpty) home = h;
      } catch (e) {
        AppLog.i.write('res.workspaces', e);
      }
      _roots['工作目录'] = cwd;
      _roots['主目录'] = home;
      _roots['下载'] = resJoin(home, 'Downloads');
      if (!mounted) return;
      await _open(cwd, label: '工作目录');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _open(String dir, {String? label}) async {
    final api = _api;
    if (api == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _picked.clear();
      _query = '';
      _search.clear();
      _statGen++;
    });
    try {
      final list = await api.fsList(dir);
      if (!mounted) return;
      final rows = resRows(list);
      setState(() {
        _dir = dir;
        _entries = rows;
        _loading = false;
        if (label != null) _rootLabel = label;
      });
      unawaited(_loadStats(rows));
      unawaited(_remember(dir));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '无法读取目录：$e';
      });
    }
  }

  Future<void> _preview(String path, String name) async {
    final act = await showDSheet<String>(context, (c) => _ResourcePreview(path: path, name: name));
    if (!mounted || act == null) return;
    if (act == 'ref') {
      final ok = widget.store.referenceFile(path, name: name);
      DFeedback.show(context, ok ? '已引用到对话' : '该文件已在输入框中');
      if (ok) Navigator.of(context).maybePop();
    } else if (act == 'download') {
      await _downloadAndOpen(path);
    }
  }

  Future<File?> _saveToPhone(String path) async {
    final api = _api;
    if (api == null) return null;
    final b = await api.download(path);
    final dir = await getApplicationDocumentsDirectory();
    final f = File('${dir.path}/received/${path.split('/').last}');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(b);
    return f;
  }

  Future<void> _downloadAndOpen(String path) async {
    try {
      final f = await _saveToPhone(path);
      if (f == null) return;
      final r = await OpenFilex.open(f.path);
      if (r.type != ResultType.done && mounted) {
        DFeedback.show(context, '已保存到手机，但没有可打开此文件的应用');
      }
    } catch (e) {
      if (mounted) DFeedback.show(context, '下载失败：$e');
    }
  }

  void _referencePicked() {
    var n = 0;
    for (final p in _picked) {
      if (widget.store.referenceFile(p, name: p.split('/').last)) n++;
    }
    if (n == 0) {
      DFeedback.show(context, '这些文件已在输入框中');
      return;
    }
    DFeedback.show(context, '已引用 $n 个文件到对话');
    Navigator.of(context).maybePop();
  }

  Future<void> _downloadPicked() async {
    final paths = _picked.toList();
    if (paths.isEmpty) return;
    if (paths.length == 1) {
      await _downloadAndOpen(paths.first);
      return;
    }
    var n = 0;
    try {
      for (final p in paths) {
        final f = await _saveToPhone(p);
        if (f != null) n++;
      }
      if (mounted) DFeedback.show(context, '已下载 $n 个文件到手机');
    } catch (e) {
      if (mounted) DFeedback.show(context, '下载失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: DAmbient(
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _PageBar(title: '资源'),
            const TopNoticeHost(),
            _rootsBar(),
            _crumbBar(),
            _searchBar(),
            if (_upCount > 0) _uploadBanner(),
            Expanded(child: _body()),
            if (_picked.isNotEmpty) _actionBar(),
          ]),
        ),
      ),
    );
  }

  Widget _rootsBar() => SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            _rootChip('本会话产物', null),
            for (final e in _roots.entries) _rootChip(e.key, e.value),
            if (_recent.isNotEmpty) _rootChip('最近', '__recent__'),
          ],
        ),
      );

  Widget _rootChip(String label, String? path) {
    final on = path != null && _rootLabel == label && _dir == path;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(D.rPill),
        child: InkWell(
          borderRadius: BorderRadius.circular(D.rPill),
          onTap: () {
            H.fire(Hx.light);
            if (path == null) {
              unawaited(showArtifactsSheet(context, widget.store));
            } else if (path == '__recent__') {
              unawaited(_showRecent());
            } else {
              unawaited(_open(path, label: label));
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? D.accent.withValues(alpha: 0.18) : D.surfaceHi.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(D.rPill),
              border: Border.all(color: on ? D.accent.withValues(alpha: 0.6) : D.borderSoft),
            ),
            child: Text(label,
                textDirection: dDirOf(label),
                style: txt(12.5, color: on ? D.accent : D.fg, weight: on ? FontWeight.w700 : FontWeight.w500)),
          ),
        ),
      ),
    );
  }

  String _joinPath(String dir, String name) => dir == '/' ? '/$name' : (dir.isEmpty ? '/$name' : '$dir/$name');

  static String _mimeOfName(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'pdf':
        return 'application/pdf';
      case 'txt':
      case 'md':
      case 'json':
      case 'yaml':
      case 'yml':
      case 'py':
      case 'dart':
      case 'sh':
      case 'csv':
      case 'log':
        return 'text/plain';
      case 'mp4':
        return 'video/mp4';
      case 'mp3':
        return 'audio/mpeg';
      default:
        return 'application/octet-stream';
    }
  }

  /// Asks for a name and runs [onSubmit] until it succeeds; returns the name
  /// when the dialog closed on success, null when cancelled.
  Future<void> _nameDialog({
    required String title,
    required String hint,
    required String confirmLabel,
    String initial = '',
    required Future<bool> Function(String name) onSubmit,
  }) async {
    await showDDialog<void>(context, (c) => _FsNameDialog(
          title: title,
          hint: hint,
          confirmLabel: confirmLabel,
          initial: initial,
          onSubmit: onSubmit,
        ));
  }

  Future<void> _mkdir() async {
    final api = _api;
    if (api == null) return;
    var created = false;
    await _nameDialog(
      title: '新建文件夹',
      hint: '文件夹名称',
      confirmLabel: '创建',
      onSubmit: (n) async {
        try {
          await api.fsMkdir(_joinPath(_dir, n));
          created = true;
          return true;
        } catch (e) {
          if (mounted) DFeedback.show(context, '$e');
          return false;
        }
      },
    );
    if (created && mounted) unawaited(_reload());
  }

  Future<void> _renamePicked() async {
    final api = _api;
    if (api == null || _picked.length != 1) return;
    final path = _picked.first;
    final old = path.split('/').last;
    var done = false;
    await _nameDialog(
      title: '重命名',
      hint: '新名称',
      initial: old,
      confirmLabel: '保存',
      onSubmit: (n) async {
        if (n == old) return true;
        try {
          await api.fsRename(path, n);
          done = true;
          return true;
        } catch (e) {
          if (mounted) DFeedback.show(context, '$e');
          return false;
        }
      },
    );
    if (mounted && done) {
      setState(_picked.clear);
      unawaited(_reload());
    }
  }

  Future<void> _deletePicked() async {
    final api = _api;
    if (api == null || _picked.isEmpty) return;
    final paths = _picked.toList();
    final ok = await showDDialog<bool>(context, (c) => _ConfirmDialog(
          title: paths.length == 1 ? '删除「${paths.first.split('/').last}」？' : '删除选中的 ${paths.length} 项？',
          message: '文件会从服务器上直接删除，无法在应用内恢复。',
          confirmLabel: '删除',
          danger: true,
        ));
    if (ok != true || !mounted) return;
    var failed = 0;
    String? lastErr;
    for (final p in paths) {
      try {
        await api.fsDelete(p, recursive: true);
      } catch (e) {
        failed++;
        lastErr = '$e';
      }
    }
    if (!mounted) return;
    setState(_picked.clear);
    if (failed > 0) DFeedback.show(context, '$failed 项删除失败：$lastErr');
    unawaited(_reload());
  }

  Future<void> _upload() async {
    final api = _api;
    if (api == null) return;
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles();
    } catch (e) {
      if (mounted) DFeedback.show(context, '无法打开文件选择器：$e');
      return;
    }
    if (files.isEmpty) return;
    var okCount = 0;
    String? lastErr;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      if (mounted) {
        setState(() {
          _upCount = files.length;
          _upIndex = i + 1;
          _upName = f.name;
          _upSent = 0;
          _upTotal = 0;
        });
      }
      try {
        final len = await f.length() ?? 0;
        if (len > 1024 * 1024 * 1024) {
          lastErr = '${f.name} 超过 1 GB';
          continue;
        }
        final target = _joinPath(_dir, f.name);
        final mime = _mimeOfName(f.name);
        void onProgress(int sent, int total) {
          if (!mounted) return;
          final now = DateTime.now();
          if (now.difference(_upTick).inMilliseconds < 120 && sent < total) return;
          _upTick = now;
          setState(() {
            _upSent = sent;
            _upTotal = total;
          });
        }

        // Images are read into memory anyway (compression); everything else
        // streams from the phone to the gateway in chunks with progress.
        if (mime.startsWith('image/') || f.path == null) {
          final raw = await f.readAsBytes();
          final small = await compressImageBytes(raw);
          await api.fsUpload(target, small ?? raw, mime: mime, overwrite: true);
        } else {
          await api.fsUploadStream(target,
              open: f.readAsByteStream, length: len, filename: f.name, overwrite: true, onProgress: onProgress);
        }
        okCount++;
      } catch (e) {
        lastErr = '${f.name}：$e';
      }
    }
    if (mounted) {
      setState(() {
        _upCount = 0;
        _upSent = 0;
        _upTotal = 0;
      });
    }
    if (!mounted) return;
    if (okCount > 0) {
      DFeedback.show(context, '已上传 $okCount 个文件');
      unawaited(_reload());
    }
    if (lastErr != null) DFeedback.show(context, '上传失败 $lastErr');
  }

  Widget _uploadBanner() {
    final p = _upTotal > 0 ? (_upSent / _upTotal).clamp(0.0, 1.0) : null;
    final pct = p == null ? '' : ' ${(p * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: DGlass(
        pad: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            ic(tb.Upload.new, size: 14, color: D.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text('正在上传 $_upIndex/$_upCount · $_upName$pct',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: dDirOf(_upName),
                  style: txt(12, color: D.fg)),
            ),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
                value: p, minHeight: 3, backgroundColor: D.surfaceHi, color: D.accent),
          ),
        ]),
      ),
    );
  }

  /// Directory-level actions: create a folder, upload a file from the phone.
  Future<void> _dirMenu() async {
    final pick = await showDDialog<String>(context, (c) => _FsMenu(items: const [
          (tb.FolderPlus.new, '新建文件夹', 'mkdir'),
          (tb.Upload.new, '上传文件', 'upload'),
        ]));
    if (!mounted) return;
    if (pick == 'mkdir') unawaited(_mkdir());
    if (pick == 'upload') unawaited(_upload());
  }

  Widget _crumbBar() {
    final crumbs = resCrumbs(_dir);
    final parent = resParent(_dir);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 8, 4),
      child: Row(children: [
        DIconBtn(
          icon: tb.ArrowBackUp.new,
          size: 34,
          tooltip: '上级目录',
          onPressed: _dir.isEmpty || _dir == '/' ? null : () => unawaited(_open(parent)),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(children: [
              for (var i = 0; i < crumbs.length; i++) ...[
                if (i > 0) ic(tb.ChevronRight.new, size: 14, color: D.faint),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    H.fire(Hx.light);
                    unawaited(_open(crumbs[i].$2));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                    child: Text(
                      crumbs[i].$1,
                      textDirection: TextDirection.ltr,
                      style: txt(12.5,
                          color: i == crumbs.length - 1 ? D.fg : D.muted,
                          weight: i == crumbs.length - 1 ? FontWeight.w600 : FontWeight.w400),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ),
        DIconBtn(icon: tb.Dots.new, size: 34, tooltip: '文件夹操作', onPressed: () => unawaited(_dirMenu())),
      ]),
    );
  }

  Widget _body() {
    if (_loading) return Center(child: CircularProgressIndicator(color: kPrimary));
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ic(tb.AlertCircle.new, size: 26, color: D.danger),
            const SizedBox(height: 10),
            Text(_error!, textDirection: dDirOf(_error!), textAlign: TextAlign.center, style: txt(13, color: D.muted, height: 1.5)),
            const SizedBox(height: 12),
            DBtn(label: '重试', dense: true, kind: DBtnKind.outline, onPressed: () => unawaited(_open(_dir.isEmpty ? '/' : _dir))),
          ]),
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(child: Text('此目录没有文件', textDirection: TextDirection.ltr, style: txt(13, color: D.muted)));
    }
    final shown = resFilter(_entries, _query);
    if (shown.isEmpty) {
      return Center(child: Text('没有匹配「$_query」的文件', textDirection: dDirOf(_query), style: txt(13, color: D.muted)));
    }
    return RefreshIndicator(
      color: kPrimary,
      backgroundColor: D.surfaceTop,
      onRefresh: _reload,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (c, i) => _row(shown[i]),
      ),
    );
  }

  Widget _row(Map<String, dynamic> e) {
    final name = (e['name'] ?? '').toString();
    final isDir = e['isDirectory'] == true || e['is_directory'] == true;
    final path = (e['path'] ?? resJoin(_dir, name)).toString();
    final kind = resKindOf(name);
    final on = _picked.contains(path);
    return Material(
      color: on ? D.accent.withValues(alpha: 0.10) : Colors.transparent,
      borderRadius: BorderRadius.circular(D.rMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(D.rMd),
        onTap: () {
          H.fire(Hx.light);
          isDir ? unawaited(_open(path)) : unawaited(_preview(path, name));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: D.surfaceHi,
                borderRadius: BorderRadius.circular(D.rSm),
                border: Border.all(color: D.borderSoft),
              ),
              child: Center(child: ic(_resIcon(isDir, kind), size: 17, color: isDir ? D.accent : D.muted)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: dDirOf(name),
                    style: txt(14, weight: FontWeight.w500)),
                if (!isDir) _rowMeta(path),
              ]),
            ),
            if (isDir)
              ic(tb.ChevronRight.new, size: 17, color: D.faint)
            else
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  H.fire(Hx.light);
                  setState(() => on ? _picked.remove(path) : _picked.add(path));
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: ic(on ? tb.CircleCheck.new : tb.Circle.new, size: 20, color: on ? D.accent : D.faint),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: DGlass(
          radius: 18,
          tint: G.cardTint,
          pad: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            ic(tb.Search.new, size: 16, color: D.faint),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v.trim()),
                style: txt(13.5),
                cursorColor: D.accent,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索当前目录',
                  hintStyle: txt(13.5, color: D.faint),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
            if (_query.isNotEmpty)
              DIconBtn(
                icon: tb.X.new,
                size: 28,
                tooltip: '清除搜索',
                onPressed: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
          ]),
        ),
      );

  Widget _rowMeta(String path) {
    final st = _stats[path];
    if (st == null) return const SizedBox(height: 2);
    final size = st['size'];
    final mt = st['mtimeMs'];
    final bits = <String>[
      if (size is num) resSizeLabel(size),
      if (mt is num) resTimeLabel(mt),
    ];
    if (bits.isEmpty) return const SizedBox(height: 2);
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Text(bits.join(' · '), textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint)),
    );
  }

  Future<void> _showRecent() async {
    final pick = await showDSheet<String>(context, (c) => _RecentPanel(recent: _recent));
    if (pick != null && mounted) unawaited(_open(pick));
  }

  Widget _actionBar() => Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        child: DGlass(
          radius: 24,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Text('已选 ${_picked.length} 个',
                  textDirection: TextDirection.ltr, style: txt(13, color: D.muted)),
            ),
            DBtn(label: '引用', dense: true, icon: tb.Link.new, onPressed: _referencePicked),
            const SizedBox(width: 8),
            DBtn(label: '下载', dense: true, kind: DBtnKind.outline, icon: tb.Download.new, onPressed: () => unawaited(_downloadPicked())),
            if (_picked.length == 1) ...[
              const SizedBox(width: 6),
              DIconBtn(icon: tb.Pencil.new, size: 32, tooltip: '重命名', onPressed: () => unawaited(_renamePicked())),
            ],
            const SizedBox(width: 6),
            DIconBtn(icon: tb.Trash.new, size: 32, tooltip: '删除', onPressed: () => unawaited(_deletePicked())),
            const SizedBox(width: 4),
            DIconBtn(icon: tb.X.new, size: 32, tooltip: '取消选择', onPressed: () => setState(_picked.clear)),
          ]),
        ),
      );
}

/// Preview panel for one host file. Pops `'ref'` (quote into the draft) or
/// `'download'` (save + open); copies the path in place.
class _ResourcePreview extends StatefulWidget {
  const _ResourcePreview({required this.path, required this.name});
  final String path;
  final String name;

  @override
  State<_ResourcePreview> createState() => _ResourcePreviewState();
}

class _ResourcePreviewState extends State<_ResourcePreview> {
  bool _busy = true;
  String? _error;
  Map<String, dynamic>? _stat;
  List<int>? _bytes;
  Map<String, dynamic>? _text;

  ResKind get _kind => resKindOf(widget.name);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final api = currentApi;
    if (api == null) {
      setState(() {
        _busy = false;
        _error = '未连接网关';
      });
      return;
    }
    try {
      try {
        _stat = await api.fsStat(widget.path);
      } catch (e) {
        AppLog.i.write('res.stat', e);
      }
      switch (_kind) {
        case ResKind.image:
          _bytes = await api.download(widget.path);
        case ResKind.text:
          _text = await api.fsReadText(widget.path);
        case ResKind.video:
        case ResKind.audio:
        case ResKind.other:
          break;
      }
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  Widget _meta() {
    final s = _stat;
    if (s == null) return const SizedBox.shrink();
    final size = s['size'];
    final mtime = s['mtimeMs'];
    final bits = <String>[
      if (size is num) resSizeLabel(size),
      if (mtime is num) resTimeLabel(mtime),
    ];
    if (bits.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2, left: 2),
      child: Text(bits.join(' · '), textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint)),
    );
  }

  Widget _content() {
    if (_busy) return Center(child: CircularProgressIndicator(color: kPrimary));
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!, textDirection: dDirOf(_error!), textAlign: TextAlign.center, style: txt(13, color: D.danger)),
        ),
      );
    }
    switch (_kind) {
      case ResKind.image:
        final b = _bytes;
        if (b == null || b.isEmpty) return const SizedBox.shrink();
        // Tap opens the full-screen viewer, where zooming uses the whole
        // screen instead of being clipped to this preview pane.
        return GestureDetector(
          onTap: () {
            H.fire(Hx.light);
            final name = widget.name;
            unawaited(showDialog<void>(
              context: context,
              barrierColor: Colors.black,
              builder: (c) => ImageViewerDialog(bytes: b, name: name),
            ));
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(D.rMd),
            child: Stack(fit: StackFit.expand, children: [
              Image.memory(Uint8List.fromList(b), fit: BoxFit.contain, gaplessPlayback: true),
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(D.rPill),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    ic(tb.ArrowsMaximize.new, size: 13, color: Colors.white),
                    const SizedBox(width: 4),
                    Text('点击放大', textDirection: TextDirection.ltr, style: txt(11, color: Colors.white)),
                  ]),
                ),
              ),
            ]),
          ),
        );
      case ResKind.text:
        final t = (_text?['text'] ?? '').toString();
        final cut = _text?['truncated'] == true;
        return SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(
              t,
              textDirection: dDirOf(t),
              style: TextStyle(fontSize: 12.5, height: 1.45, fontFamily: 'monospace', color: D.fg),
            ),
            if (cut)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('文件较长，仅显示前一部分。', textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint)),
              ),
          ]),
        );
      case ResKind.video:
        return SingleChildScrollView(child: ServerVideoCard(path: widget.path));
      case ResKind.audio:
      case ResKind.other:
        return SingleChildScrollView(child: MediaCard(path: widget.path));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: DGlass(
          height: h * 0.68,
          radius: 30,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
              ),
            ),
            Row(children: [
              ic(_resIcon(false, _kind), size: 18, color: D.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: dDirOf(widget.name),
                      style: txt(15.5, weight: FontWeight.w700)),
                  _meta(),
                ]),
              ),
              DIconBtn(icon: tb.X.new, size: 36, tooltip: '关闭', onPressed: () => Navigator.of(context).pop()),
            ]),
            const SizedBox(height: 10),
            Expanded(child: _content()),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: DBtn(
                  label: '引用到对话',
                  dense: true,
                  icon: tb.Link.new,
                  onPressed: () => Navigator.of(context).pop('ref'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DBtn(
                  label: '下载',
                  dense: true,
                  kind: DBtnKind.outline,
                  icon: tb.Download.new,
                  onPressed: () => Navigator.of(context).pop('download'),
                ),
              ),
              const SizedBox(width: 4),
              DIconBtn(
                icon: tb.Copy.new,
                size: 36,
                tooltip: '复制路径',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: widget.path));
                  if (context.mounted) DFeedback.show(context, '已复制路径');
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}


/// Recent directories sheet: tap a row to jump there.
class _RecentPanel extends StatelessWidget {
  const _RecentPanel({required this.recent});
  final List<String> recent;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: DGlass(
          height: h * 0.5,
          radius: 30,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
              ),
            ),
            Row(children: [
              ic(tb.Clock.new, size: 17, color: D.accent),
              const SizedBox(width: 8),
              Expanded(child: Text('最近访问', textDirection: TextDirection.ltr, style: txt(15, weight: FontWeight.w700))),
              DIconBtn(icon: tb.X.new, size: 34, tooltip: '关闭', onPressed: () => Navigator.of(context).pop()),
            ]),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: recent.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (c, i) {
                  final p = recent[i];
                  final name = p.split('/').where((s) => s.isNotEmpty).lastOrNull ?? p;
                  return Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(D.rMd),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(D.rMd),
                      onTap: () {
                        H.fire(Hx.light);
                        Navigator.of(context).pop(p);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                        child: Row(children: [
                          ic(tb.Folder.new, size: 17, color: D.accent),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: dDirOf(name),
                                  style: txt(14, weight: FontWeight.w500)),
                              Text(p,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.ltr,
                                  style: txt(11.5, color: D.faint)),
                            ]),
                          ),
                          ic(tb.ChevronRight.new, size: 17, color: D.faint),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}


/// Name prompt used by 新建文件夹 / 重命名: stays open with an error until
/// [onSubmit] succeeds, then pops.
class _FsNameDialog extends StatefulWidget {
  const _FsNameDialog({
    required this.title,
    required this.hint,
    required this.confirmLabel,
    required this.onSubmit,
    this.initial = '',
  });
  final String title;
  final String hint;
  final String confirmLabel;
  final String initial;
  final Future<bool> Function(String name) onSubmit;

  @override
  State<_FsNameDialog> createState() => _FsNameDialogState();
}

class _FsNameDialogState extends State<_FsNameDialog> {
  late final TextEditingController ctl = TextEditingController(text: widget.initial);
  String? error;
  bool busy = false;

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy) return;
    final t = ctl.text.trim();
    if (t.isEmpty) {
      setState(() => error = '名称不能为空。');
      return;
    }
    if (t.contains('/')) {
      setState(() => error = '名称里不能有 /');
      return;
    }
    if (t == widget.initial) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.onSubmit(t);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop();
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
            Text(widget.title, textDirection: dDirOf(widget.title), style: txt(17, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 14),
            DInput(
              child: Row(children: [
                ic(tb.Edit.new, size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: ctl,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _save(),
                    textDirection: TextDirection.ltr,
                    style: txt(14.5),
                    cursorColor: D.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.hint,
                      hintStyle: txt(14.5, color: D.faint),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ]),
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 20),
            DBtn(label: busy ? '处理中…' : widget.confirmLabel, icon: tb.Check.new, onPressed: busy ? null : _save),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: busy ? null : () => Navigator.of(context).pop()),
          ]),
        ),
      ),
    );
  }
}

/// Yes/no dialog for destructive actions; pops true when confirmed.
class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.danger = false,
  });
  final String title;
  final String message;
  final String confirmLabel;
  final bool danger;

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
            Text(title, textDirection: dDirOf(title), style: txt(16.5, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 10),
            Text(message, textDirection: dDirOf(message), style: txt(13.5, color: D.muted, height: 1.5)),
            const SizedBox(height: 18),
            DBtn(
              label: confirmLabel,
              icon: danger ? tb.Trash.new : tb.Check.new,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(context).pop(false)),
          ]),
        ),
      ),
    );
  }
}

/// Small action sheet for the folder-level menu; pops the picked key.
class _FsMenu extends StatelessWidget {
  const _FsMenu({required this.items});
  final List<(IconCtor, String, String)> items;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DGlass(
          radius: 24,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final it in items)
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.of(context).pop(it.$3),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: Row(children: [
                    ic(it.$1, size: 18, color: D.muted),
                    const SizedBox(width: 12),
                    Expanded(child: Text(it.$2, style: txt(14.5, weight: FontWeight.w600))),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
