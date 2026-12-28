part of '../main.dart';

/// Opens the settings page (appearance, storage, about).
Future<void> openSettings(BuildContext context) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => const SettingsPage()),
  );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int? _imgBytes;
  int? _dlBytes;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSizes());
  }

  Future<void> _loadSizes() async {
    final img = await ImgCache.instance.diskBytes();
    var dl = 0;
    try {
      dl = await dirBytes(await receivedDir());
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _imgBytes = img;
      _dlBytes = dl;
    });
  }

  Future<void> _clearImages() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ImgCache.instance.clear();
    await _loadSizes();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _clearDownloads() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await sweepDir(await receivedDir(), cap: 0);
    } catch (_) {}
    await _loadSizes();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final scaleIdx = fontChoices.indexWhere((c) => (c - fontScale.value).abs() < 0.001);
    return Scaffold(
      backgroundColor: kBg,
      body: DAmbient(
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _PageBar(title: '设置'),
            const TopNoticeHost(),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 24), children: [
                _section('外观'),
                _card(Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: Row(children: [
                      Expanded(child: Text('字号', style: txt(14, weight: FontWeight.w600))),
                      Text('小 · 标准 · 大', style: txt(11.5, color: D.faint)),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: DSegmented(
                      options: const ['0', '1', '2'],
                      labels: const ['小', '标准', '大'],
                      value: scaleIdx < 0 ? '1' : '$scaleIdx',
                      onChanged: (v) {
                        final i = int.tryParse(v) ?? 1;
                        H.fire(Hx.select);
                        unawaited(setFontScale(fontChoices[i.clamp(0, fontChoices.length - 1)]));
                        setState(() {});
                      },
                    ),
                  ),
                  Divider(height: 1, color: D.hairline),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: Row(children: [
                      Expanded(child: Text('主题', style: txt(14, weight: FontWeight.w600))),
                      Text('跟随系统时随手机深浅色切换', style: txt(11.5, color: D.faint)),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: DSegmented(
                      options: const ['system', 'light', 'dark'],
                      labels: const ['跟随系统', '浅色', '深色'],
                      value: themePref.value,
                      onChanged: (v) {
                        H.fire(Hx.select);
                        unawaited(setThemePref(v));
                        setState(() {});
                      },
                    ),
                  ),
                ])),
                _section('存储'),
                _card(Column(children: [
                  _storageRow(
                    icon: tb.Photo.new,
                    title: '图片缓存',
                    sub: _imgBytes == null ? '统计中…' : bytesLabel(_imgBytes!),
                    action: '清除',
                    onTap: _imgBytes == null ? null : _clearImages,
                  ),
                  Divider(height: 1, color: D.hairline),
                  _storageRow(
                    icon: tb.Download.new,
                    title: '下载的视频与文件',
                    sub: _dlBytes == null ? '统计中…' : bytesLabel(_dlBytes!),
                    action: '清理',
                    onTap: _dlBytes == null ? null : _clearDownloads,
                  ),
                ])),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('图片缓存按最近使用保留 200 MB 以内的图片，清理后旧图片会重新从服务器加载；下载的文件超过 300 MB 时自动清理最早的。',
                      style: txt(11.5, color: D.faint, height: 1.5)),
                ),
                _section('关于'),
                _card(Column(children: [
                  ValueListenableBuilder<String?>(
                    valueListenable: UpdateCheck.latest,
                    builder: (context, v, _) => _linkRow(tb.InfoCircle.new, '版本与更新', () {
                      unawaited(showDDialog(context,
                          (c) => ReleaseInfoDialog(baseUrl: currentApi?.baseUrl ?? '')));
                    }, badge: v == null ? null : '新版本 $v'),
                  ),
                  Divider(height: 1, color: D.hairline),
                  _linkRow(tb.HelpCircle.new, '帮助与反馈', () {
                    unawaited(openExternalUrl('https://github.com/JimWang-sg/hermes_android'));
                  }),
                ])),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
        child: Text(t, style: txt(12, color: D.muted, weight: FontWeight.w600)),
      );

  Widget _card(Widget child) => DGlass(
        radius: 18.0,
        tint: G.panelTint,
        pad: EdgeInsets.zero,
        child: child,
      );

  Widget _storageRow({
    required IconCtor icon,
    required String title,
    required String sub,
    required String action,
    VoidCallback? onTap,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18.0),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(children: [
            ic(icon, size: 18, color: D.muted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: txt(14, weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(sub, style: txt(12, color: D.muted)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(action, style: txt(13, color: onTap == null ? D.faint : D.accent, weight: FontWeight.w600)),
            ),
          ]),
        ),
      );

  Widget _linkRow(IconCtor icon, String title, VoidCallback onTap, {String? badge}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18.0),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          child: Row(children: [
            ic(icon, size: 18, color: D.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: txt(14, weight: FontWeight.w600))),
            if (badge != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: D.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(badge, style: txt(11, color: D.accent, weight: FontWeight.w600)),
              ),
              const SizedBox(width: 6),
            ],
            ic(tb.ChevronRight.new, size: 16, color: D.faint),
          ]),
        ),
      );
}
