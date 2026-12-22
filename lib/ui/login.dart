part of '../main.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onDone});
  final void Function(HermesApi) onDone;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final url = TextEditingController();
  final user = TextEditingController();
  final pass = TextEditingController();
  bool busy = false;
  String? error;

  /// Normalized URL the user explicitly accepted as plain-http.
  String? allowHttpFor;
  List<Conn> saved = [];
  String? usingId;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final s = await Connections.instance.list();
        final act = await Connections.instance.active();
        if (!mounted) return;
        setState(() {
          saved = s;
          if (act != null) {
            url.text = act.url;
            user.text = act.user;
            pass.text = act.pass;
          }
        });
      } catch (e) { AppLog.i.write('login.restore', e); }
    }();
  }

  Future<void> _use(Conn c) async {
    setState(() {
      url.text = c.url;
      user.text = c.user;
      pass.text = c.pass;
      usingId = c.id;
    });
    await submit(of: c.id);
  }

  Future<void> _addRemote() async {
    final r = await Navigator.of(context).push<Object>(MaterialPageRoute(
      builder: (_) => const ConnectionEditorPage(),
    ));
    if (!mounted) return;
    if (r is HermesApi) widget.onDone(r);
  }

  Widget _savedRow(Conn c) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: busy ? null : () => _use(c),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                ic(tb.World.new, size: 17, color: D.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          c.name.isEmpty ? Connections.defaultName(c.url) : c.name, textDirection: dDirOf(c.name.isEmpty ? Connections.defaultName(c.url) : c.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: txt(14, weight: FontWeight.w600, height: 1.3),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          c.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: txt(11.5, color: D.faint, height: 1.3),
                        ),
                      ]),
                ),
                if (busy && usingId == c.id)
                  RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary)))
                else
                  ic(tb.ArrowLeft.new, size: 16, color: D.faint),
              ]),
            ),
          ),
        ),
      );

  Widget _field(String label, TextEditingController c, IconCtor icon,
          {bool obscure = false, ValueChanged<String>? onSubmitted}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                obscureText: obscure,
                textDirection: TextDirection.ltr,
                onSubmitted: onSubmitted,
                style: txt(14.5),
                cursorColor: D.accent,
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ]),
        ),
      ]);

  /// Opens the camera scanner and fills the fields from a gateway invite.
  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (!mounted || raw == null) return;
    final inv = parseInvite(raw);
    if (inv == null) {
      setState(() => error = '这个二维码不是网关邀请（需要 hermes://pair 或 JSON）');
      return;
    }
    setState(() {
      url.text = inv.urls.join('\n');
      if (inv.user.isNotEmpty) user.text = inv.user;
      error = null;
    });
    DFeedback.show(context, '已导入 ${inv.urls.length} 个地址，请输入密码后登录');
  }

  /// The current error is only the plain-http warning: offer the opt-in.
  bool get _cleartextError {
    final routes = parseRoutes(url.text);
    return routes.any((r) {
      final bad = Connections.cleartextProblem(r);
      return bad != null && bad == error && allowHttpFor != r;
    });
  }

  Future<void> submit({String? of}) async {
    setState(() {
      busy = true;
      error = null;
    });
    // 手机端登录必须通过指纹/生物识别验证（设备不支持时照常登录）。
    if (await canUseBiometric()) {
      if (!await biometricCheck()) {
        if (mounted) {
          setState(() {
            busy = false;
            usingId = null;
            error = '需要指纹验证才能登录';
          });
        }
        return;
      }
    }
    // A pasted invite fills the address/user fields instead of being dialled.
    final inv = parseInvite(url.text);
    if (inv != null) {
      url.text = inv.urls.join('\n');
      if (inv.user.isNotEmpty) user.text = inv.user;
      if (mounted) {
        setState(() {
          busy = false;
          usingId = null;
          error = null;
        });
        DFeedback.show(context, '已导入 ${inv.urls.length} 个地址，请输入密码后登录');
      }
      return;
    }
    final routes = parseRoutes(url.text);
    if (routes.isEmpty) {
      if (mounted) {
        setState(() {
          busy = false;
          usingId = null;
          error = '请输入服务器地址';
        });
      }
      return;
    }
    final base = routes.first;
    for (final r in routes) {
      final bad = Connections.cleartextProblem(r);
      if (bad != null && allowHttpFor != r) {
        if (mounted) {
          setState(() {
            busy = false;
            usingId = null;
            error = bad;
          });
        }
        return;
      }
    }
    final a = HermesApi(base, user.text.trim(), pass.text)
      ..connId = of ?? usingId
      ..altUrls = routes.skip(1).toList();
    try {
      await a.login();
      await a.ticket(); // prove the WS leg, not just HTTP
      await a.save();
      widget.onDone(a);
    } catch (e) {
      setState(() => error = e.toString());
    }
    if (mounted) {
      setState(() {
        busy = false;
        usingId = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DAmbient(child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(children: [
              Container(
                width: 72, height: 72,
                decoration: BoxDecoration(
                  color: D.accentWash,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: D.accentDim.withValues(alpha: 0.5)),
                ),
                child: Center(child: ic(tb.Brain.new, size: 36, color: D.accent)),
              ),
              const SizedBox(height: 16),
              Text('Hermes', textDirection: TextDirection.ltr, style: txt(24, weight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('运行在你设备上的个人助理', textDirection: TextDirection.ltr, style: txt(13, color: D.muted)),
              const SizedBox(height: 22),
              DGlass(
                pad: const EdgeInsets.all(18),
                radius: 26,
                                tint: G.panelTint,
          panel: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _field('服务器地址（备用地址可换行或逗号分隔）', url, tb.World.new),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: busy ? null : _scan,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          ic(tb.Qrcode.new, size: 15, color: D.accent),
                          const SizedBox(width: 6),
                          Text('扫一扫导入邀请', textDirection: dDirOf('扫一扫导入邀请'),
                              style: txt(12.5, color: D.accent, weight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _field('用户名', user, tb.User.new),
                  const SizedBox(height: 14),
                  _field('密码', pass, tb.Lock.new, obscure: true, onSubmitted: (_) => submit()),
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
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() {
                          allowHttpFor = parseRoutes(url.text).firstOrNull;
                          error = null;
                        }),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 2),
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
                  ],
                  const SizedBox(height: 20),
                  DBtn(
                    label: busy ? '连接中...' : '登录',
                    icon: tb.Login.new,
                    onPressed: busy ? null : submit,
                  ),
                ]),
              ),
              if (saved.isNotEmpty) ...[
                const SizedBox(height: 14),
                DGlass(
                  pad: const EdgeInsets.symmetric(vertical: 3),
                  tint: G.panelTint,
          panel: true,
                  child: Column(children: [
                    for (var i = 0; i < saved.length; i++) ...[
                      if (i > 0)
                        Container(
                            height: 1,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                            color: D.borderSoft),
                      _savedRow(saved[i]),
                    ],
                  ]),
                ),
              ],
              const SizedBox(height: 14),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                DBtn(
                  label: '添加网关',
                  kind: DBtnKind.ghost,
                  dense: true,
                  icon: tb.Plus.new,
                  onPressed: busy ? null : _addRemote,
                ),
              ]),
            ]),
          ),
        ),
      )),
    );
  }
}
