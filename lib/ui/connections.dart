part of '../main.dart';

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({super.key, required this.api, required this.onSwitched, required this.onLoggedOut});

  final HermesApi api;
  final void Function(HermesApi) onSwitched;
  final VoidCallback onLoggedOut;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  List<Conn> conns = [];
  String? activeId;
  String busyId = '';
  String? error;
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final s = await Connections.instance.list();
    final id = await Connections.instance.activeId();
    if (!mounted) return;
    setState(() {
      conns = s;
      activeId = id;
      loaded = true;
    });
  }

  Future<void> _switchTo(Conn c) async {
    setState(() {
      busyId = c.id;
      error = null;
    });
    final a = HermesApi(Connections.normalizeUrl(c.url), c.user, c.pass)
      ..connId = c.id
      ..altUrls = [...c.urls];
    try {
      await a.login();
      await a.ticket(); // prove the WS leg before leaving the page
      await a.save();
      if (!mounted) return;
      widget.onSwitched(a);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busyId = '';
        error = '无法连接“${c.name.isEmpty ? Connections.defaultName(c.url) : c.name}”：$e';
      });
    }
  }

  Future<void> _addNew() async {
    final r = await Navigator.of(context).push<Object>(
        MaterialPageRoute(builder: (_) => const ConnectionEditorPage()));
    if (!mounted) return;
    if (r is HermesApi) {
      widget.onSwitched(r);
    } else if (r == 'deleted') {
      await _reload();
    }
  }

  Future<void> _edit(Conn c) async {
    final r = await Navigator.of(context)
        .push<Object>(MaterialPageRoute(builder: (_) => ConnectionEditorPage(existing: c)));
    if (!mounted) return;
    if (r is HermesApi) {
      // Saved and verified: it is now the active gateway, reconnect to it.
      widget.onSwitched(r);
    } else if (r == 'deleted') {
      if (c.id == activeId) {
        widget.onLoggedOut();
      } else {
        await _reload();
      }
    }
  }

  Widget _row(Conn c) {
    final active = c.id == activeId;
    final busy = busyId == c.id;
    final label = c.name.isEmpty ? Connections.defaultName(c.url) : c.name;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : () => active ? _edit(c) : _switchTo(c),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: active ? D.accentWash : D.surfaceHi,
                  borderRadius: BorderRadius.circular(D.rSm),
                  border: Border.all(color: active ? D.accentDim.withValues(alpha: 0.5) : D.borderSoft),
                ),
                child: Center(child: ic(active ? tb.PlugConnected.new : tb.World.new, size: 17, color: active ? D.accent : D.muted)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label, textDirection: dDirOf(label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: txt(14.5, weight: FontWeight.w600, height: 1.3)),
                      const SizedBox(height: 2),
                      Text(c.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: txt(11.5, color: D.faint, height: 1.3)),
                    ]),
              ),
              if (busy)
                RepaintBoundary(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary)))
              else if (active)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: ic(tb.CircleCheck.new, size: 19, color: D.accent),
                ),
              DIconBtn(icon: tb.Edit.new, size: 36, tooltip: '编辑', onPressed: busy ? null : () => _edit(c)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _addRow() => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _addNew,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: D.surfaceHi,
                    borderRadius: BorderRadius.circular(D.rSm),
                    border: Border.all(color: D.borderSoft),
                  ),
                  child: Center(child: ic(tb.Plus.new, size: 17, color: D.accent)),
                ),
                const SizedBox(width: 12),
                Expanded(
                    child: Text('添加网关', textDirection: TextDirection.ltr, style: txt(14.5, weight: FontWeight.w600, color: D.accent))),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: DAmbient(child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const _PageBar(title: '网关与连接'),
          Expanded(
            child: !loaded
                ? Center(child: CircularProgressIndicator(color: kPrimary))
                : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 22), children: [
                    if (error != null) ...[
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: D.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(D.rSm),
                          border: Border.all(color: D.danger.withValues(alpha: 0.4)),
                        ),
                        child: Row(children: [
                          ic(tb.AlertCircle.new, size: 15, color: D.danger),
                          const SizedBox(width: 8),
                          Expanded(child: Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger))),
                        ]),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const DSection('已保存的网关'),
                    DGlass(
                      tint: G.panelTint,
          panel: true,
                      pad: const EdgeInsets.symmetric(vertical: 3),
                      child: Column(children: [
                        for (var i = 0; i < conns.length; i++) ...[
                          if (i > 0)
                            Container(
                                height: 1,
                                margin: const EdgeInsets.symmetric(horizontal: 12),
                                color: D.borderSoft),
                          _row(conns[i]),
                        ],
                        if (conns.isNotEmpty)
                          Container(
                              height: 1,
                              margin: const EdgeInsets.symmetric(horizontal: 12),
                              color: D.borderSoft),
                        _addRow(),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '本地走 Tailscale，远程走 HTTPS（无需 Tailscale）。切换会关闭当前会话，并与所选网关建立新连接。', textDirection: TextDirection.ltr,
                        style: txt(11.5, color: D.faint, height: 1.5),
                      ),
                    ),
                  ]),
          ),
        ]),
      )),
    );
  }
}

class ConnectionEditorPage extends StatefulWidget {
  const ConnectionEditorPage({super.key, this.existing});

  final Conn? existing;

  @override
  State<ConnectionEditorPage> createState() => _ConnectionEditorPageState();
}

class _ConnectionEditorPageState extends State<ConnectionEditorPage> {
  late final TextEditingController name = TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController url = TextEditingController(
      text: [widget.existing?.url ?? '', ...?widget.existing?.urls].where((e) => e.isNotEmpty).join('\n'));
  late final TextEditingController user = TextEditingController(text: widget.existing?.user ?? '');
  late final TextEditingController pass = TextEditingController(text: widget.existing?.pass ?? '');
  bool obscure = true;
  bool busy = false;
  bool testBusy = false;
  String? error;
  String? okMsg;

  /// Normalized URL the user explicitly accepted as plain-http (e.g. their own
  /// frp tunnel to a public IP). Cleared whenever the address changes.
  String? allowHttpFor;

  @override
  void dispose() {
    name.dispose();
    url.dispose();
    user.dispose();
    pass.dispose();
    super.dispose();
  }

  String? _validate() {
    final routes = parseRoutes(url.text);
    if (routes.isEmpty) return '请输入服务器地址。';
    for (final r in routes) {
      final bad = Connections.cleartextProblem(r);
      if (bad != null && allowHttpFor != r) return bad;
    }
    if (user.text.trim().isEmpty) return '请输入用户名。';
    if (pass.text.isEmpty) return '请输入密码。';
    return null;
  }

  HermesApi? _candidate() {
    final err = _validate();
    if (err != null) {
      setState(() {
        error = err;
        okMsg = null;
      });
      return null;
    }
    final routes = parseRoutes(url.text);
    return HermesApi(routes.first, user.text.trim(), pass.text)
      ..connId = widget.existing?.id
      ..connName = name.text.trim()
      ..altUrls = routes.skip(1).toList();
  }

  Future<void> _test() async {
    final a = _candidate();
    if (a == null) return;
    setState(() {
      testBusy = true;
      error = null;
      okMsg = null;
    });
    try {
      await a.login();
      await a.ticket();
      if (mounted) setState(() => okMsg = '连接成功——服务器有响应。');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
    if (mounted) setState(() => testBusy = false);
  }

  Future<void> _save() async {
    final a = _candidate();
    if (a == null) return;
    setState(() {
      busy = true;
      error = null;
      okMsg = null;
    });
    try {
      await a.login();
      await a.ticket();
      await a.save();
      if (!mounted) return;
      Navigator.of(context).pop(a);
      return;
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          busy = false;
        });
      }
    }
  }

  Future<void> _delete() async {
    final c = widget.existing;
    if (c == null) return;
    final label = c.name.isEmpty ? Connections.defaultName(c.url) : c.name;
    final ok = await showDDialog<bool>(context, (x) => DDialog(
          title: '删除网关',
          kind: DNoticeKind.warning,
          body: '“$label”将从此设备移除，随时可以重新添加。',
          actions: [
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(x).pop(false)),
            DBtn(label: '删除', icon: tb.Trash.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(x).pop(true)),
          ],
        ));
    if (ok != true || !mounted) return;
    await Connections.instance.remove(c.id);
    if (!mounted) return;
    Navigator.of(context).pop('deleted');
  }

  Widget _efield(String label, TextEditingController c, IconCtor icon,
      {String? hint, bool obscureField = false, Widget? suffix, bool multiline = false}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(label, textDirection: dDirOf(label), style: txt(12.5, color: D.muted, weight: FontWeight.w600)),
      ),
      DInput(
        child: Row(children: [
          ic(icon, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: c,
              obscureText: obscureField,
              textDirection: TextDirection.ltr,
              maxLines: multiline ? null : 1,
              keyboardType: multiline ? TextInputType.multiline : null,
              style: txt(14.5),
              cursorColor: D.accent,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: hint,
                hintStyle: txt(13.5, color: D.faint),
              ),
            ),
          ),
          ?suffix,
        ]),
      ),
    ]);
  }

  /// The current error is only the plain-http warning: offer the opt-in.
  bool get _cleartextError {
    return parseRoutes(url.text).any((r) {
      final bad = Connections.cleartextProblem(r);
      return bad != null && bad == error && allowHttpFor != r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return Scaffold(
      backgroundColor: kBg,
      body: DAmbient(child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _PageBar(title: editing ? '编辑网关' : '新建网关'),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
              DGlass(
                pad: const EdgeInsets.all(16),
                radius: 24,
                                tint: G.panelTint,
          panel: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _efield('名称', name, tb.Tag.new, hint: '可选'),
                  const SizedBox(height: 14),
                  _efield('服务器地址（备用地址可换行或逗号分隔）', url, tb.World.new, multiline: true),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4, right: 4),
                    child: Text('示例: 100.64.0.1:9131 或 https://gateway.example.com', textDirection: TextDirection.ltr,
                        style: txt(11, color: D.faint, height: 1.4)),
                  ),
                  const SizedBox(height: 12),
                  _efield('用户名', user, tb.User.new),
                  const SizedBox(height: 14),
                  _efield(
                    '密码',
                    pass,
                    tb.Lock.new,
                    obscureField: obscure,
                    suffix: DIconBtn(
                      icon: (obscure ? tb.Eye.new : tb.EyeOff.new),
                      size: 32,
                      tooltip: obscure ? '显示' : '隐藏',
                      onPressed: () => setState(() => obscure = !obscure),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: D.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(D.rSm),
                        border: Border.all(color: D.danger.withValues(alpha: 0.4)),
                      ),
                      child: Row(children: [
                        ic(tb.AlertCircle.new, size: 15, color: D.danger),
                        const SizedBox(width: 8),
                        Expanded(child: Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger))),
                      ]),
                    ),
                    if (_cleartextError)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() {
                            allowHttpFor = parseRoutes(url.text).firstOrNull;
                            error = null;
                          }),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                            child: Row(children: [
                              ic(tb.ShieldCheck.new, size: 15, color: D.accent),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text('我了解风险，仍要使用明文 HTTP 连接（不加密）',
                                    textDirection: dDirOf('我了解风险，仍要使用明文 HTTP 连接（不加密）'),
                                    style: txt(12.5, color: D.accent, weight: FontWeight.w600)),
                              ),
                            ]),
                          ),
                        ),
                      ),
                  ],
                  if (okMsg != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: D.ok.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(D.rSm),
                        border: Border.all(color: D.ok.withValues(alpha: 0.4)),
                      ),
                      child: Row(children: [
                        ic(tb.CircleCheck.new, size: 15, color: D.ok),
                        const SizedBox(width: 8),
                        Expanded(child: Text(okMsg!, textDirection: dDirOf(okMsg!), style: txt(12.5, color: D.ok))),
                      ]),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(children: [
                    Expanded(
                      child: DBtn(
                        label: testBusy ? '测试中...' : '测试连接',
                        kind: DBtnKind.outline,
                        icon: tb.PlugConnected.new,
                        onPressed: (busy || testBusy) ? null : _test,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DBtn(
                        label: busy ? '保存中...' : (editing ? '保存并连接' : '添加并连接'),
                        icon: tb.Check.new,
                        onPressed: (busy || testBusy) ? null : _save,
                      ),
                    ),
                  ]),
                ]),
              ),
              if (editing) ...[
                const SizedBox(height: 22),
                DBtn(
                  label: '删除网关',
                  kind: DBtnKind.danger,
                  icon: tb.Trash.new,
                  onPressed: busy ? null : _delete,
                ),
              ],
            ]),
          ),
        ]),
      )),
    );
  }
}
