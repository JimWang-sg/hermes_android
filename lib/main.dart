import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:gal/gal.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:http/http.dart' as http;
import 'package:local_auth/local_auth.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;
import 'package:video_player/video_player.dart';

import 'about.dart';
import 'api.dart';
import 'chat_links.dart';
import 'bots.dart';
import 'connections.dart';
import 'design.dart';
import 'log.dart';
import 'glass.dart';
import 'notify.dart';
import 'background_connection.dart';
import 'store.dart';

// Hermes Desktop dark tokens (apps/desktop/src/styles.css).
const kBg = D.bg;
const kSide = D.surface;
const kCard = D.surface;
const kMuted = D.surfaceHi;
const kBorder = D.border;
const kFg = D.fg;
const kMfg = D.muted;
const kPrimary = D.accent;
const kOk = D.ok;
const kRec = D.danger;

final _auth = LocalAuthentication();
HermesApi? currentApi;

Future<bool> canUseBiometric() async {
  try {
    return await _auth.canCheckBiometrics && (await _auth.getAvailableBiometrics()).isNotEmpty;
  } catch (_) {
    return false;
  }
}

Future<bool> biometricCheck() async {
  try {
    return await _auth.authenticate(
      localizedReason: '确认身份以打开 Hermes',
      persistAcrossBackgrounding: true,
    );
  } catch (_) {
    return false;
  }
}

typedef IconCtor = Widget Function({Color? color, double? width, double? height});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: kBg,
    systemNavigationBarColor: kBg,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const HermesApp());
  unawaited(Notify.i.init());
}

ShadColorScheme _scheme() => const ShadColorScheme(
      background: D.bg,
      foreground: D.fg,
      card: kCard,
      cardForeground: kFg,
      popover: kCard,
      popoverForeground: kFg,
      primary: D.accent,
      primaryForeground: D.onAccent,
      secondary: D.surfaceHi,
      secondaryForeground: kFg,
      muted: D.surfaceHi,
      mutedForeground: kMfg,
      accent: D.surfaceHi,
      accentForeground: kFg,
      destructive: D.danger,
      destructiveForeground: D.onAccent,
      border: D.border,
      input: D.border,
      ring: D.accent,
      selection: D.accentWash,
    );

Widget ic(IconCtor f, {double size = 18, Color color = kMfg}) => f(color: color, width: size, height: size);

class HermesApp extends StatelessWidget {
  const HermesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ShadApp.custom(
      themeMode: ThemeMode.dark,
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: _scheme(),
        radius: BorderRadius.circular(12),
      ),
      appBuilder: (context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Hermes',
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: kBg,
          colorScheme: const ColorScheme.dark(primary: kPrimary, surface: kBg, error: D.danger),
          splashFactory: NoSplash.splashFactory,
          textSelectionTheme: TextSelectionThemeData(
            cursorColor: D.accent,
            selectionColor: D.accent.withValues(alpha: 0.32),
            selectionHandleColor: D.accent,
          ),
          tooltipTheme: TooltipThemeData(
            decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(8),
                border: Border.all(color: D.borderSoft)),
            textStyle: const TextStyle(color: D.fg, fontSize: 12),
          ),
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: DPageTransitions(),
          }),
        ),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        // Layout is LTR now (Chinese/Latin UI). The upstream app forced RTL
        // for its Arabic audience; for Chinese this mirrored the composer and
        // made Chinese text render right-to-left.
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => Directionality(textDirection: TextDirection.ltr, child: ShadAppBuilder(child: child!)),
        home: const Boot(),
      ),
    );
  }
}

/// Loads saved credentials; routes to login or home.
class Boot extends StatefulWidget {
  const Boot({super.key});
  @override
  State<Boot> createState() => _BootState();
}

class _BootState extends State<Boot> {
  HermesApi? api;
  bool ready = false;
  bool locked = false;
  int _epoch = 0; // bumps on every gateway switch so HomePage rebuilds its store

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final a = await HermesApi.load();
    final bio = a != null && await HermesApi.biometricEnabled();
    setState(() {
      api = a;
      locked = bio;
      ready = true;
    });
    if (bio) unawaited(_unlock());
  }

  Future<void> _unlock() async {
    if (await biometricCheck()) setState(() => locked = false);
  }

  Future<void> _afterFirstLogin(HermesApi a) async {
    setState(() => api = a);
    if (!await canUseBiometric() || !mounted) return;
    final yes = await showDDialog<bool>(context, (c) => DDialog(
      title: '生物识别登录',
      body: '登录信息已保存在此设备。打开应用时是否需要生物识别？',
      actions: [
        DBtn(label: '稍后', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
        DBtn(label: '启用', onPressed: () => Navigator.of(c).pop(true)),
      ],
    ));
    if (yes == true && await biometricCheck()) await HermesApi.setBiometric(true);
  }

  Future<void> _openConnections() async {
    final a = api;
    if (a == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ConnectionsPage(
        api: a,
        onSwitched: (n) {
          Navigator.of(context).pop();
          setState(() {
            api = n;
            _epoch++;
          });
        },
        onLoggedOut: () {
          Navigator.of(context).pop();
          setState(() => api = null);
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) return const Scaffold(body: Center(child: CircularProgressIndicator(color: kPrimary)));
    if (api == null) return LoginPage(onDone: _afterFirstLogin);
    if (locked) {
      return Scaffold(
        body: DAmbient(child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ic(tb.Fingerprint.new, size: 56, color: kFg),
            const SizedBox(height: 16),
            const Text('Hermes 已锁定', textDirection: TextDirection.ltr, style: TextStyle(color: kFg, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 20),
            DBtn(label: '使用生物识别解锁', icon: tb.Fingerprint.new, onPressed: _unlock),
          ]),
        )),
      );
    }
    return HomePage(
      key: ValueKey('$_epoch|${api!.connId}|${api!.baseUrl}|${api!.user}'),
      api: api!,
      onConnections: _openConnections,
      onLogout: () async {
        await api!.logout();
        setState(() => api = null);
      },
    );
  }
}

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
                  const RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary)))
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
    final base = Connections.normalizeUrl(url.text);
    final bad = Connections.cleartextProblem(base);
    if (bad != null) {
      if (mounted) {
        setState(() {
          busy = false;
          usingId = null;
          error = bad;
        });
      }
      return;
    }
    final a = HermesApi(base, user.text.trim(), pass.text)..connId = of ?? usingId;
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
                  _field('服务器地址', url, tb.World.new),
                  const SizedBox(height: 14),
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

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api, required this.onLogout, this.onConnections});
  final HermesApi api;
  final VoidCallback onLogout;
  final VoidCallback? onConnections;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final backgroundConnection = BackgroundConnection();
  late final Gateway gw;
  late final HermesStore store;
  final scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    currentApi = widget.api;
    gw = Gateway(widget.api);
    store = HermesStore(gw);
    store.addListener(_toast);
    store.addListener(_pullOffer);
    WidgetsBinding.instance.addObserver(this);
    backgroundConnection.onNetworkAvailable = () => unawaited(gw.ensureHealthy());
    backgroundConnection.listen();
    gw.addListener(_backgroundStatus);
    unawaited(_startBackground());
    gw.connect();
    Notify.i.tapped.addListener(_openTapped);
    if (Notify.i.tapped.value != null) {
      _openTapped();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => scaffoldKey.currentState?.openDrawer());
    }
  }

  Future<void> _startBackground() async {
    final ok = await backgroundConnection.start();
    if (!mounted) return;
    if (!ok) {
      _snack('无法启动后台服务。请打开应用后重试。');
    } else {
      _backgroundStatus();
    }
  }

  void _backgroundStatus() {
    final status = switch (gw.state) {
      LinkState.connected => '已连接——回复完成时会提醒你',
      LinkState.connecting => '正在恢复与服务器的连接',
      LinkState.offline => '已断开——将自动重试',
    };
    unawaited(backgroundConnection.update(status));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    store.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      unawaited(gw.ensureHealthy());
    }
  }

  Future<void> _backgroundSettings() async {
    final status = await backgroundConnection.status();
    if (!mounted) return;
    await showDDialog<void>(context, (c) => DDialog(
      title: '后台连接',
      body: '${status['running'] == true ? '后台连接服务正在运行。' : '后台连接服务已停止。'} '
          '${status['batteryExempt'] == true ? '已为此应用关闭电池优化。' : '要在息屏后继续运行，请打开电池设置，选择 Hermes，然后选“不优化”或“无限制”。Tailscale 可能也需要同样设置。'} '
          '该服务会比较耗电。从 Android 强制停止会终止它。',
      actions: [
        DBtn(label: '电池设置', kind: DBtnKind.outline,
            onPressed: () => backgroundConnection.openBatterySettings()),
        DBtn(label: status['running'] == true ? '停止后台' : '启动后台',
            onPressed: () {
              Navigator.of(c).pop();
              if (status['running'] == true) {
                unawaited(backgroundConnection.stop());
              } else {
                unawaited(_startBackground());
              }
            }),
      ],
    ));
  }

  /// Notification tapped: wait for transport readiness before opening history.
  Future<void> _openTapped() async {
    final id = Notify.i.tapped.value;
    if (id == null || id.isEmpty) return;
    await gw.ensureHealthy();
    if (!mounted || gw.state != LinkState.connected) return;
    Notify.i.tapped.value = null;
    if (id != store.storedId) unawaited(store.openSession(SessionRow(id, '', '', 0, 0)));
    scaffoldKey.currentState?.closeDrawer();
  }

  void _toast() {
    final t = store.toast;
    if (t == null || !mounted) return;
    store.toast = null;
    _snack(t);
  }

  bool _pullDialogOpen = false;
  // Heights of the glass bars floating over the transcript. Notifiers, not
  // state: a growing composer must only re-pad the list, never rebuild the
  // whole screen on every animation frame.
  final _topH = ValueNotifier<double>(60), _botH = ValueNotifier<double>(0);

  /// A send was refused because another device owns the session: offer to pull it here.
  Future<void> _pullOffer() async {
    if (store.pendingPull == null || store.pulling || _pullDialogOpen || !mounted) return;
    _pullDialogOpen = true;
    try {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
            title: '会话已在另一台设备打开',
            body: store.pullError ??
                '该会话正在另一台设备上打开。拉取到手机后可在此继续；'
                    '如果有任务正在运行,会先请求那台设备停止它。',
            actions: [
              DBtn(label: '拉取到手机', onPressed: () => Navigator.of(c).pop(true)),
              DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
            ],
          ));
      if (ok == true) {
        unawaited(store.acceptPull());
      } else {
        store.dismissPull();
      }
    } finally {
      _pullDialogOpen = false;
    }
  }

  void _snack(String t) => DFeedback.show(context, t);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Notify.i.tapped.removeListener(_openTapped);
    gw.removeListener(_backgroundStatus);
    unawaited(backgroundConnection.stop());
    backgroundConnection.dispose();
    _topH.dispose();
    _botH.dispose();
    store.dispose();
    gw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        key: scaffoldKey,
        backgroundColor: kBg,
        drawer: SessionsDrawer(store: store, onLogout: widget.onLogout, onBackground: _backgroundSettings, onConnections: widget.onConnections),
        drawerEdgeDragWidth: 60,
        drawerScrimColor: Colors.black.withValues(alpha: 0.38),
        // The transcript runs the full height; the top bar and the composer
        // float over it as glass, so messages scroll visibly beneath them.
        body: DAmbient(
          child: SafeArea(
            child: DGlassRoot(child: Stack(children: [
              Positioned.fill(
                child: RepaintBoundary(child: ValueListenableBuilder<double>(
                  valueListenable: _topH,
                  builder: (context, top, _) => ValueListenableBuilder<double>(
                    valueListenable: _botH,
                    builder: (context, bottom, _) =>
                        ChatView(store: store, insets: EdgeInsets.only(top: top, bottom: bottom)),
                  ),
                )),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: DMeasure(
                  onSize: (sz) {
                    if ((sz.height - _topH.value).abs() > 0.5) _topH.value = sz.height;
                  },
                  child: RepaintBoundary(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TopBar(store: store, onMenu: () => scaffoldKey.currentState?.openDrawer()),
                    DReveal(show: gw.state != LinkState.connected, alignment: Alignment.topCenter, child: LinkBanner(gw: gw)),
                  ])),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DMeasure(
                  onSize: (sz) {
                    if ((sz.height - _botH.value).abs() > 0.5) _botH.value = sz.height;
                  },
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    DReveal(
                      show: store.pending != null,
                      child: store.pending == null ? const SizedBox.shrink() : RequestCard(store: store),
                    ),
                    // Opening or closing a session materializes the composer
                    // instead of popping it in.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      reverseDuration: const Duration(milliseconds: 140),
                      switchInCurve: D.ease,
                      switchOutCurve: D.easeIn,
                      transitionBuilder: glassSwitch,
                      child: store.sid != null
                          ? KeyedSubtree(key: const ValueKey('composer'), child: Composer(store: store, api: widget.api))
                          : const SizedBox(key: ValueKey('none'), width: double.infinity),
                    ),
                  ]),
                ),
              ),
            ])),
          ),
        ),
      ),
    );
  }
}

class LinkBanner extends StatelessWidget {
  const LinkBanner({super.key, required this.gw});
  final Gateway gw;
  @override
  Widget build(BuildContext context) {
    final connecting = gw.state == LinkState.connecting;
    return DGlass(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      pad: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 6),
      radius: D.rLg,
      tint: G.cardTint,
      body: connecting ? D.surface : const Color(0xFF3A1F1B),
      child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(children: [
        ic(connecting ? tb.Loader2.new : tb.WifiOff.new, size: 16, color: connecting ? D.muted : D.danger),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            connecting ? '正在连接服务器...' : '未连接。 ${gw.lastError ?? ''}', textDirection: dDirOf(connecting ? '正在连接服务器...' : '未连接。 ${gw.lastError ?? ''}'),
            style: const TextStyle(color: kMfg, fontSize: 12),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!connecting) DBtn(label: '重试', kind: DBtnKind.ghost, dense: true, onPressed: gw.retryNow),
      ]),
      ),
    );
  }
}

TextDirection _dirOf(String s) => dDirOf(s);

class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.store, required this.onMenu});
  final HermesStore store;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final title = store.sid == null ? 'Hermes' : (store.title.isEmpty ? '新建会话' : store.title);
    return DGlass(
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      pad: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      radius: 26,
            child: Row(children: [
        _BarBtn(icon: tb.Menu2.new, tooltip: '会话', onPressed: onMenu),
        const SizedBox(width: 4),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            DTextSwap(
              title,
              textDirection: _dirOf(title),
              style: txt(15.5, weight: FontWeight.w600, height: 1.3),
            ),
            // A bot chat shows whether its bot is running a turn right now.
            if (store.sid != null && store.currentBot != null)
              BotStatus(key: const ValueKey('bot-header-status'), working: store.botWorking(store.currentBot!)),
          ]),
        ),
        if (store.sid != null) ...[
          _BarBtn(
            icon: tb.Pencil.new,
            tooltip: '修改会话标题',
            tone: _BarTone.accent,
            onPressed: () async {
              final id = store.storedId;
              if (id == null) return;
              await showDDialog<bool>(
                  context,
                  (c) => _RenameSessionDialog(
                        initial: store.title,
                        onRename: (t) => store.renameSession(id, t),
                      ));
            },
          ),
          const SizedBox(width: 2),
          _BarBtn(
            icon: tb.CircleX.new,
            tooltip: '关闭此会话',
            onPressed: () async {
              final ok = await showDDialog<bool>(context, (c) => DDialog(
                  title: '关闭此会话',
                  kind: DNoticeKind.warning,
                  body: '手机将退出该会话，对话已保存，可随时重新打开；正在运行的后台任务不受影响。',
                  actions: [
                    DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
                    DBtn(label: '关闭', icon: tb.CircleX.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop(true)),
                  ],
                ));
              if (ok == true) unawaited(store.closeSession());
            },
          ),
        ],
      ]),
    );
  }
}

enum _BarTone { plain, accent }

/// 38px rounded-square header button: a soft plate keeps the two actions
/// visible against busy transcript content without a heavy disc.
class _BarBtn extends StatelessWidget {
  const _BarBtn({required this.icon, required this.tooltip, required this.onPressed, this.tone = _BarTone.plain});
  final IconCtor icon;
  final String tooltip;
  final VoidCallback onPressed;
  final _BarTone tone;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: dGlassTap(
          onTap: onPressed,
          label: tooltip,
          width: 40,
          height: 40,
          clip: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tone == _BarTone.accent
                      ? D.accent.withValues(alpha: 0.14)
                      : D.surfaceTop.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                    child: ic(icon,
                        size: 18,
                        color: tone == _BarTone.accent ? D.accent : D.muted)),
              ),
            ),
          ),
        ),
      );
}

String _when(double ts) {
  if (ts <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (day == today) return hm;
  if (today.difference(day).inDays == 1) return '昨天';
  const months = ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'];
  return '${months[d.month - 1]}${d.day}日';
}

String _sourceLabel(String s) => switch (s) {
      'desktop' => '桌面',
      'mobile' => '手机',
      'cli' || 'tui' => '终端',
      'telegram' => 'Telegram',
      'whatsapp' => 'WhatsApp',
      'cron' => '定时任务',
      'import-claude' => '从 Claude 导入',
      '' => 'Session',
      _ => s,
    };

class SessionsDrawer extends StatefulWidget {
  const SessionsDrawer(
      {super.key, required this.store, required this.onLogout, this.onBackground, this.onConnections});
  final VoidCallback? onBackground;
  final VoidCallback? onConnections;
  final HermesStore store;
  final VoidCallback onLogout;
  @override
  State<SessionsDrawer> createState() => _SessionsDrawerState();
}

class _SessionsDrawerState extends State<SessionsDrawer> {
  String q = '';
  bool _bots = false; // Sessions tab (default) or Bots tab
  bool _footerOpen = false; // footer entries folded until tapped
  bool _refreshing = false;
  int _spin = 0; // each tap adds a quarter turn to the refresh glyph
  bool _selMode = false; // multi-select: tap toggles, actions apply in bulk
  final Set<String> _sel = {};
  String? _connName;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final act = await Connections.instance.active();
        if (mounted) setState(() => _connName = act?.name);
      } catch (e) { AppLog.i.write('home.connName', e); }
    }();
  }

  /// Refresh with visible feedback: the glyph spins for the duration, then a
  /// short toast confirms the list was reloaded.
  Future<void> _doRefresh() async {
    if (_refreshing) return;
    H.fire(Hx.light);
    setState(() {
      _refreshing = true;
      _spin++;
    });
    try {
      await Future.wait([
        widget.store.refreshSessions(),
        widget.store.refreshActive(),
        widget.store.refreshBots(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
    if (!mounted) return;
    DFeedback.show(context, '会话列表已刷新');
  }

  /// Long-press housekeeping on a drawer row: rename, archive or delete, all
  /// served by the gateway's ``session.mutate`` verbs (see HermesStore.mutateSession).
  Future<void> _sessionActions(SessionRow r) async {
    H.fire(Hx.light);
    final label = r.title.isEmpty ? '未命名会话' : r.title;
    final act = await showDDialog<String>(
        context,
        (c) => DDialog(
              title: label,
              kind: DNoticeKind.info,
              body: '选择要对此会话执行的操作。',
              // Stacked decision-first, so the list reads top-down: the last
              // entry here is the cancel row at the bottom of the dialog.
              actions: [
                DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(null)),
                DBtn(label: '删除', icon: tb.Trash.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop('delete')),
                DBtn(label: '归档', icon: tb.Archive.new, kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop('archive')),
                DBtn(label: '改名', icon: tb.Pencil.new, onPressed: () => Navigator.of(c).pop('rename')),
                DBtn(
                    label: r.pinned ? '取消置顶' : '置顶',
                    icon: r.pinned ? tb.PinnedOff.new : tb.Pinned.new,
                    onPressed: () => Navigator.of(c).pop('pin')),
              ],
            ),
      );
    if (act == null || !mounted) return;
    if (act == 'pin') {
      await widget.store.pinSession(r.id, !r.pinned);
    } else if (act == 'rename') {
      final initial = label == '未命名会话' ? '' : label;
      final ok = await showDDialog<bool>(context, (c) => _RenameSessionDialog(initial: initial, onRename: (t) => widget.store.renameSession(r.id, t)));
      if (ok == true && mounted) setState(() {});
    } else if (act == 'archive') {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
            title: '归档会话',
            kind: DNoticeKind.info,
            body: '“$label”将从列表中隐藏，历史仍保留在服务器上。',
            actions: [
              DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
              DBtn(label: '归档', icon: tb.Archive.new, onPressed: () => Navigator.of(c).pop(true)),
            ],
          ));
      if (ok == true) await widget.store.archiveSession(r.id, true);
    } else if (act == 'delete') {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
            title: '删除会话',
            kind: DNoticeKind.warning,
            body: '“$label”将从服务器永久删除，无法恢复。',
            actions: [
              DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
              DBtn(label: '删除', icon: tb.Trash.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop(true)),
            ],
          ));
      if (ok == true) {
        FocusManager.instance.primaryFocus?.unfocus();
        await widget.store.deleteSession(r.id);
      }
    }
  }

  /// Footer swapped in while multi-select is on: a select-all toggle plus the
  /// three bulk actions, disabled until something is picked.
  Widget _selBar(List<SessionRow> rows) {
    final n = _sel.length;
    final all = rows.isNotEmpty && _sel.length == rows.length;
    final none = n == 0;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 6), color: D.borderSoft),
      Row(children: [
        Expanded(
          child: Text('已选 $n 项', textDirection: dDirOf('已选 $n 项'),
              style: txt(12.5, color: D.muted, weight: FontWeight.w500)),
        ),
        DBtn(
          label: all ? '取消全选' : '全选',
          kind: DBtnKind.ghost,
          dense: true,
          onPressed: rows.isEmpty
              ? null
              : () => setState(() {
                    if (all) {
                      _sel.clear();
                    } else {
                      _sel.addAll(rows.map((r) => r.id));
                    }
                  }),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Row(children: [
          Expanded(
            child: DBtn(
              label: '置顶',
              icon: tb.Pinned.new,
              kind: DBtnKind.outline,
              dense: true,
              onPressed: none ? null : () => _bulkAction('pin'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: DBtn(
              label: '归档',
              icon: tb.Archive.new,
              kind: DBtnKind.outline,
              dense: true,
              onPressed: none ? null : () => _bulkAction('archive'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: DBtn(
              label: '删除',
              icon: tb.Trash.new,
              kind: DBtnKind.danger,
              dense: true,
              onPressed: none ? null : () => _bulkAction('delete'),
            ),
          ),
        ]),
      ),
    ]);
  }

  /// Applies a bulk action to the current selection. Archive and delete are
  /// destructive, so they confirm first with the count.
  Future<void> _bulkAction(String action) async {
    final ids = _sel.toList();
    if (ids.isEmpty) return;
    final n = ids.length;
    if (action == 'archive' || action == 'delete') {
      final ok = await showDDialog<bool>(
          context,
          (c) => DDialog(
                title: action == 'delete' ? '删除 $n 个会话' : '归档 $n 个会话',
                kind: action == 'delete' ? DNoticeKind.warning : DNoticeKind.info,
                body: action == 'delete'
                    ? '选中的 $n 个会话将从服务器永久删除，无法恢复。'
                    : '选中的 $n 个会话将从列表中隐藏，历史仍保留在服务器上。',
                actions: [
                  DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
                  DBtn(
                      label: action == 'delete' ? '删除' : '归档',
                      icon: action == 'delete' ? tb.Trash.new : tb.Archive.new,
                      kind: action == 'delete' ? DBtnKind.danger : DBtnKind.fill,
                      haptic: action == 'delete' ? Hx.heavy : null,
                      onPressed: () => Navigator.of(c).pop(true)),
                ],
              ));
      if (ok != true || !mounted) return;
    }
    H.fire(Hx.light);
    // The confirm dialog hands focus back to the search field (and its IME) on
    // dismiss; drop it before the rows disappear so the keyboard stays down.
    FocusManager.instance.primaryFocus?.unfocus();
    final store = widget.store;
    final failed = switch (action) {
      'pin' => await store.pinSessions(ids, true),
      'archive' => await store.archiveSessions(ids),
      _ => await store.deleteSessions(ids),
    };
    if (!mounted) return;
    setState(() {
      if (failed.isEmpty) {
        _selMode = false;
        _sel.clear();
      } else {
        // Keep only the rows that refused so they can be retried; the list is
        // re-read from the server, so anything still there is really still there.
        _sel
          ..clear()
          ..addAll(failed);
      }
    });
    final okCount = n - failed.length;
    final verb = action == 'pin' ? '置顶' : action == 'archive' ? '归档' : '删除';
    DFeedback.show(
        context,
        failed.isEmpty
            ? '已$verb $okCount 个会话'
            : '已$verb $okCount 个，${failed.length} 个未能$verb，已保留勾选');
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final rows = store.sessions
        .where((s) => q.isEmpty || s.title.toLowerCase().contains(q.toLowerCase()) || s.id.contains(q))
        .toList();
    final botRows = store.bots
        .where((b) =>
            q.isEmpty ||
            b.title.toLowerCase().contains(q.toLowerCase()) ||
            b.name.toLowerCase().contains(q.toLowerCase()) ||
            b.preview.toLowerCase().contains(q.toLowerCase()))
        .toList();

    Widget tabBtn(String label, IconCtor icon, bool on, VoidCallback onTap) => Expanded(
          child: Material(
            color: on ? D.surfaceTop.withValues(alpha: 0.75) : Colors.transparent,
            borderRadius: BorderRadius.circular(D.rPill),
            child: InkWell(
              key: ValueKey('tab-$label'),
              borderRadius: BorderRadius.circular(D.rPill),
              onTap: () {
                H.fire(Hx.light);
                onTap();
              },
              child: SizedBox(
                height: 38,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ic(icon, size: 16, color: on ? D.fg : D.muted),
                  const SizedBox(width: 7),
                  Text(label, textDirection: dDirOf(label), style: txt(13.5, weight: FontWeight.w600, color: on ? D.fg : D.muted)),
                ]),
              ),
            ),
          ),
        );

    Widget botTile(BotInfo b) {
      final chatId = b.openId;
      return BotRowTile(
        bot: b,
        selected: chatId != null && (chatId == store.storedId || b.canonicalId == store.storedId),
        busy: store.botWorking(b),
        opening: store.openingBot == b.name,
        onTap: () {
          H.fire(Hx.light);
          Navigator.of(context).pop();
          store.openBot(b);
        },
      );
    }

    Future<void> confirmLogout() async {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
          title: '退出登录',
          kind: DNoticeKind.warning,
          body: '当前网关的会话将结束。已保存的网关仍在“网关与连接”中。',
          actions: [
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
            DBtn(label: '退出登录', icon: tb.Logout.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop(true)),
          ],
        ),
      );
      if (ok == true) widget.onLogout();
    }

    void open(SessionRow r) {
      H.fire(Hx.light);
      Navigator.of(context).pop();
      store.openSession(r);
    }

    /// Plain text row: title, then source and time. Only the open session is
    /// shaded; a live session carries its status as a trailing pill (merged
    /// with the old 进行中的会话 section — running sessions are rows here).
    Widget tile(SessionRow r) {
      final on = r.id == store.storedId;
      final picked = _sel.contains(r.id);
      final act = store.activeFor(r.id);
      final busy = act?.busy == true;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: picked
              ? D.accent.withValues(alpha: 0.14)
              : (on ? D.surfaceTop.withValues(alpha: 0.55) : Colors.transparent),
          borderRadius: BorderRadius.circular(D.rMd),
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rMd),
            onTap: () {
              if (_selMode) {
                setState(() => picked ? _sel.remove(r.id) : _sel.add(r.id));
                return;
              }
              open(r);
            },
            onLongPress: () {
              if (_selMode) {
                setState(() => picked ? _sel.remove(r.id) : _sel.add(r.id));
                return;
              }
              _sessionActions(r);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 5, 12, 5),
                child: Row(children: [
                  if (_selMode)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ic(picked ? tb.SquareCheckFilled.new : tb.Square.new,
                          size: 20, color: picked ? D.accent : D.faint),
                    )
                  else ...[
                    AnimatedContainer(
                      duration: D.tIn,
                      curve: D.ease,
                      width: 3,
                      height: on ? 20 : 0,
                      decoration: BoxDecoration(color: D.accent, borderRadius: BorderRadius.circular(D.rPill)),
                    ),
                    const SizedBox(width: 9),
                  ],
                  // Title and the source/time caption share one line so the
                  // drawer fits roughly half again as many sessions.
                  Expanded(
                    child: Row(children: [
                      Flexible(
                        child: Text(r.title.isEmpty ? '未命名会话' : r.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: _dirOf(r.title),
                            style: txt(14, weight: on ? FontWeight.w600 : FontWeight.w400, height: 1.3)),
                      ),
                      const SizedBox(width: 8),
                      Text('${_sourceLabel(r.source)} · ${_when(r.startedAt)}',
                          maxLines: 1,
                          textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint, height: 1.3)),
                    ]),
                  ),
                  if (r.pinned) ...[
                    const SizedBox(width: 6),
                    ic(tb.Pinned.new, size: 13, color: D.accent),
                  ],
                  if (act != null) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (busy ? D.ok : D.muted).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(D.rPill),
                      ),
                      child: Text(_statusLabel(act.status),
                          textDirection: dDirOf(_statusLabel(act.status)),
                          style: txt(11, color: busy ? D.ok : D.muted, weight: FontWeight.w600, height: 1.2)),
                    ),
                  ],
                  if (busy) ...[const SizedBox(width: 10), const StatusDot(busy: true)],
                ]),
              ),
            ),
          ),
        ),
      );
    }

    Widget footerBtn(IconCtor icon, String label, VoidCallback onTap, {String? value}) => Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(D.rSm),
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rSm),
            onTap: () {
              H.fire(Hx.light);
              onTap();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(children: [
                  ic(icon, size: 18, color: D.muted),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label, textDirection: dDirOf(label), style: txt(14, color: D.fg.withValues(alpha: 0.86)))),
                  if (value != null)
                    Flexible(
                      child: Text(value, textDirection: dDirOf(value),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: txt(11.5, color: D.faint)),
                    ),
                ]),
              ),
            ),
          ),
        );

    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      width: MediaQuery.of(context).size.width * 0.88,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: DGlass(
          margin: const EdgeInsetsDirectional.fromSTEB(8, 8, 0, 8),
          radius: 30,
                    tint: G.panelTint,
          panel: true,
          pad: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 2, 10),
              child: Row(children: [
                Expanded(child: Text('Hermes', textDirection: TextDirection.ltr, style: txt(22, weight: FontWeight.w700, height: 1.2))),
                if (!_bots) ...[
                  Tooltip(
                    message: _selMode ? '退出多选' : '多选',
                    child: DIconBtn(
                      icon: _selMode ? tb.X.new : tb.ListCheck.new,
                      size: 40,
                      active: _selMode,
                      onPressed: () => setState(() {
                        // Drop the search box's focus so the keyboard does not
                        // stay up over the list while picking rows.
                        FocusManager.instance.primaryFocus?.unfocus();
                        _selMode = !_selMode;
                        _sel.clear();
                      }),
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                Tooltip(
                  message: _refreshing ? '正在刷新…' : '刷新',
                  child: AnimatedRotation(
                    turns: _spin.toDouble(),
                    duration: const Duration(milliseconds: 450),
                    curve: D.ease,
                    child: DIconBtn(
                      icon: tb.Refresh.new,
                      size: 40,
                      tint: _refreshing ? D.accent : null,
                      haptic: Hx.light,
                      onPressed: _doRefresh,
                    ),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: D.surfaceHi.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(D.rPill)),
                child: Row(children: [
                  tabBtn('会话', tb.Messages.new, !_bots, () => setState(() => _bots = false)),
                  tabBtn('机器人', tb.Robot.new, _bots, () => setState(() {
                        _bots = true;
                        _selMode = false;
                        _sel.clear();
                      })),
                ]),
              ),
            ),
            Row(children: [
              Expanded(
                child: DInput(
                  pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(children: [
                    ic(tb.Search.new, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        onChanged: (v) => setState(() => q = v),
                        style: txt(14),
                        cursorColor: D.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: _bots ? '搜索机器人' : '搜索会话',
                          hintStyle: const TextStyle(color: D.faint, fontSize: 14),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              DIconBtn(
                icon: tb.Edit.new,
                size: 44,
                primary: true,
                tooltip: '新建会话',
                onPressed: () {
                  Navigator.of(context).pop();
                  store.newSession();
                },
              ),
            ]),
            Expanded(
              child: _bots
                  ? (store.loadingBots && store.bots.isEmpty
                      ? const Center(child: CircularProgressIndicator(color: kPrimary))
                      : ListView(key: ValueKey('bots-list'), padding: const EdgeInsets.only(top: 4), children: [
                          if (store.botsError != null && store.bots.isEmpty) BotsEmpty(store.botsError!),
                          if (store.botsError == null && botRows.isEmpty) BotsEmpty(q.isEmpty ? '没有机器人' : '无结果'),
                          ...botRows.map(botTile),
                        ]))
                  : store.loadingSessions && store.sessions.isEmpty
                  ? const Center(child: CircularProgressIndicator(color: kPrimary))
                  : ListView(padding: const EdgeInsets.only(top: 4), children: [
                      if (rows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 48),
                          child: Center(child: Text(q.isEmpty ? '没有会话' : '无结果', textDirection: dDirOf(q.isEmpty ? '没有会话' : '无结果'), style: txt(13.5, color: D.muted))),
                        ),
                      // No section headers: pinned rows sort to the top (marked
                      // with the pin glyph) and the rest follow by recency, so
                      // the drawer shows more sessions per screen.
                      ...rows.map(tile),
                    ]),
            ),
            if (_selMode)
              _selBar(rows)
            else ...[
            // The footer collapses to one line by default so the session list
            // gets the vertical space; tap to unfold the four entries.
            InkWell(
              key: const ValueKey('drawer-footer-toggle'),
              borderRadius: BorderRadius.circular(D.rSm),
              onTap: () {
                H.fire(Hx.light);
                setState(() => _footerOpen = !_footerOpen);
              },
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  ic(tb.Dots.new, size: 18, color: D.muted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('更多', textDirection: TextDirection.ltr,
                        style: txt(13.5, color: D.muted, weight: FontWeight.w500)),
                  ),
                  AnimatedRotation(
                    turns: _footerOpen ? 0.5 : 0,
                    duration: D.tIn,
                    curve: D.ease,
                    child: ic(tb.ChevronDown.new, size: 18, color: D.muted),
                  ),
                ]),
              ),
            ),
            DReveal(
              show: _footerOpen,
              alignment: Alignment.topCenter,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 6), color: D.borderSoft),
                if (widget.onConnections != null)
                  footerBtn(tb.Server2.new, '网关与连接', widget.onConnections!, value: _connName),
                footerBtn(tb.HelpCircle.new, '关于', () =>
                    showDDialog(context, (c) => ReleaseInfoDialog(baseUrl: widget.store.gw.api.baseUrl))),
                if (widget.onBackground != null) footerBtn(tb.Bolt.new, '后台连接', widget.onBackground!),
                Row(children: [
                  Expanded(child: footerBtn(tb.Logout.new, '退出登录', confirmLogout)),
                  const BioToggle(),
                ]),
              ]),
            ),
            ],
          ]),
        ),
      ),
    );
  }
}

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.store, this.insets = EdgeInsets.zero});
  final HermesStore store;

  /// Room taken by the glass bars floating over the transcript.
  final EdgeInsets insets;

  static const _starters = <(IconCtor, String)>[
    (tb.ListCheck.new, '总结我上一次会话做了什么'),
    (tb.Terminal2.new, '检查服务器状态并告诉我有没有问题'),
    (tb.FileText.new, '阅读附件并提取要点'),
  ];

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _sc = ScrollController();
  bool _stick = true; // follow the tail while the turn streams
  String? _sid;

  @override
  void initState() {
    super.initState();
    _sc.addListener(_onScroll);
  }

  @override
  void dispose() {
    _sc.removeListener(_onScroll);
    _sc.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_sc.hasClients) return;
    final p = _sc.position;
    _stick = p.pixels >= p.maxScrollExtent - 80;
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sc.hasClients) return;
      if (_sid != widget.store.sid) {
        _sid = widget.store.sid;
        _stick = true;
        _sc.jumpTo(_sc.position.maxScrollExtent);
        return;
      }
      if (!_stick) return;
      final max = _sc.position.maxScrollExtent;
      if ((max - _sc.position.pixels).abs() > 1) _sc.jumpTo(max);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Loading, empty and transcript states cross-dissolve into each other.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 120),
      switchInCurve: D.ease,
      switchOutCurve: D.easeIn,
      child: KeyedSubtree(
    // The key must only change on a REAL view transition. Including the
    // transient `running` flag here made every turn start/stop (and every
    // active-list poll) cross-fade the whole transcript — visible flicker.
        key: ValueKey(widget.store.opening ? 'opening' : widget.store.sid == null ? 'none' : widget.store.items.isEmpty ? 'empty:${widget.store.sid}' : 'chat:${widget.store.sid}'),
        child: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final store = widget.store;
    final insets = widget.insets;
    if (store.opening) return const Center(child: CircularProgressIndicator(color: kPrimary));
    if (store.sid == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ic(tb.Messages.new, size: 36),
            const SizedBox(height: 14),
            Text('从列表选择一个会话,或新建一个', textDirection: TextDirection.ltr,
                textAlign: TextAlign.center, style: txt(14, color: D.muted)),
            const SizedBox(height: 18),
            DBtn(label: '新建会话', icon: tb.Edit.new, onPressed: store.newSession),
          ]),
        ),
      );
    }
    if (store.items.isEmpty && !store.running) {
      return LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 24 + insets.top, 20, 12 + insets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: (box.maxHeight - 36 - insets.vertical).clamp(0, double.infinity), minWidth: box.maxWidth - 40),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('想从哪里开始?', textDirection: TextDirection.ltr, style: txt(28, weight: FontWeight.w700, height: 1.25)),
                const SizedBox(height: 6),
                Text('Hermes 运行在你的服务器上,带它的工具和文件。', textDirection: TextDirection.ltr, style: txt(14, color: D.muted)),
                const SizedBox(height: 22),
                for (final (icon, label) in ChatView._starters)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DSuggestion(icon: icon, label: label, onTap: () => store.requestDraft(label)),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    _follow();
    // Oldest-first with a plain (non-reversed) list: when the running turn
    // appends or grows, only the tail moves — the message being read keeps its
    // offset instead of being dragged up every frame.
    final items = store.items;
    final extra = store.running ? 1 : 0;
    return ListView.builder(
      controller: _sc,
      padding: EdgeInsets.fromLTRB(16, 12 + insets.top, 16, 12 + insets.bottom),
      itemCount: items.length + extra,
      itemBuilder: (context, i) {
        if (extra == 1 && i == items.length) return RunningLine(store: store);
        final it = items[i];
        // Steps sit tight together; conversation turns get room to breathe.
        final older = i > 0 ? items[i - 1] : null;
        final step = it.kind == 'tool' || it.kind == 'thinking';
        final prevStep = older != null && (older.kind == 'tool' || older.kind == 'thinking');
        final gap = older == null ? 0.0 : (step && prevStep ? 0.0 : (it.kind == 'user' ? 18.0 : 10.0));
        return EnterAnim(
          key: ObjectKey(it),
          child: RepaintBoundary(child: Padding(padding: EdgeInsets.only(top: gap), child: MessageTile(item: it))),
        );
      },
    );
  }
}

class RunningLine extends StatelessWidget {
  const RunningLine({super.key, required this.store});
  final HermesStore store;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        const StatusDot(busy: true),
        const SizedBox(width: 10),
        Expanded(
          child: Text(store.statusText.isEmpty ? 'Hermes 正在工作...' : store.statusText, textDirection: dDirOf(store.statusText.isEmpty ? 'Hermes 正在工作...' : store.statusText),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: txt(12.5, color: D.muted)),
        ),
      ]),
    );
  }
}

class MessageTile extends StatefulWidget {
  const MessageTile({super.key, required this.item});
  final ChatItem item;
  @override
  State<MessageTile> createState() => _MessageTileState();
}

class _MessageTileState extends State<MessageTile> {
  bool open = false;

  void _snack(String t) => DFeedback.show(context, t);

  void _copy(String t) {
    unawaited(HapticFeedback.mediumImpact());
    Clipboard.setData(ClipboardData(text: t));
    _snack('已复制');
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    switch (it.kind) {
      case 'user':
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              for (final f in it.files)
                Padding(padding: const EdgeInsets.only(bottom: 6), child: MediaCard(path: f, compact: true)),
              if (it.text.isNotEmpty)
                DCard(
                  color: D.bubble,
                  radius: D.rLg,
                  shadow: const [],
                  pad: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                  // Selectable text with tappable links: long-press selects
                  // a range (native handles + copy menu) instead of copying
                  // the whole bubble; a tap on a link opens the browser.
                  child: SelectableText.rich(
                    TextSpan(children: linkSpans(it.text, txt(15, height: 1.55))),
                    textDirection: _dirOf(it.text),
                  ),
                ),
            ]),
          ),
        );
      case 'assistant':
        final (body, media) = splitMedia(it.text);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (body.isNotEmpty)
            // Long-press selects text (native handles + copy menu) instead of
            // copying the whole reply; tapping a link opens the system
            // browser. Verified against the real widget behaviour: link taps
            // fire inside a SelectionArea in this Flutter version.
            SelectionArea(
              child: GptMarkdownTheme(
                gptThemeData: _mdTheme,
                child: GptMarkdown(
                  linkifyBareUrls(body),
                  textDirection: _dirOf(body),
                  style: txt(15, height: 1.7),
                  inlinePatterns: [chatUrlPattern(context)],
                  onLinkTap: (url, _) => openChatLink(context, url),
                  imageBuilder: (context, url, width, height) {
                    if (isServerPath(url) && isVideoUrl(url)) {
                      return ServerVideoCard(path: serverPathOf(url));
                    }
                    if (isVideoUrl(url)) return VideoCard(url: url);
                    return InlineImage(source: url, width: width, height: height);
                  },
                  codeBuilder: (context, name, code, closed) {
                    // Agents wrap download URLs in code fences and the URL
                    // soft-wraps across lines; a fence full of one URL is a
                    // link, not code.
                    final flatUrl = flatUrlOf(code);
                    if (flatUrl != null) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(D.rSm),
                          onTap: () => openChatLink(context, flatUrl),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(flatUrl,
                                textDirection: TextDirection.ltr,
                                style: txt(13, color: D.accent).copyWith(decoration: TextDecoration.underline)),
                          ),
                        ),
                      );
                    }
                    return DCodeBlock(
                      language: name,
                      code: code,
                      onCopy: () => _copy(code),
                    );
                  },
                ),
              ),
            ),
          for (final path in media)
            Padding(padding: const EdgeInsets.only(top: 8), child: MediaCard(path: path)),
          if (body.isNotEmpty && it.done)
            DActionRow(textDirection: _dirOf(body), actions: [
              // Text-span taps under SelectionArea are unreliable on some
              // devices, so every APK link also gets a real button here.
              for (final u in apkAttachmentUrls(body))
                (tb.Download.new,
                    u.pathSegments.isNotEmpty ? u.pathSegments.last : '下载安装包',
                    () => openChatLink(context, u.toString())),
              (tb.Copy.new, '复制', () => _copy(body)),
            ]),
        ]);
      case 'thinking':
        final live = !it.done;
        final label = live
            ? '思考中...'
            : it.seconds != null && it.seconds! > 0
                ? '思考了 ${_arDuration(it.seconds!)}'
                : '思考中';
        return DStepRow(
          icon: tb.Brain.new,
          tone: live ? D.accent : D.muted,
          label: label,
          labelDirection: TextDirection.ltr,
          detail: !open && live ? _tail(it.text, 80) : '',
          trailing: live ? DElapsed(from: it.started) : null,
          open: open,
          onTap: it.text.trim().isEmpty ? null : () => setState(() => open = !open),
          body: Text(
            it.text.trim(),
            textDirection: _dirOf(it.text),
            style: txt(13, color: D.muted, height: 1.6),
          ),
        );
      case 'tool':
        return DStepRow(
          icon: _toolIcon(it.text),
          tone: it.done ? D.muted : D.accent,
          label: it.text,
          labelDirection: TextDirection.ltr,
          detail: it.detail,
          open: open,
          onTap: it.detail.isEmpty ? null : () => setState(() => open = !open),
          trailing: DSwap(
            id: it.done,
            turn: false,
            child: it.done
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    if (it.duration != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: Text(dSeconds(it.duration!), textDirection: TextDirection.ltr, style: txt(11, color: D.muted)),
                      ),
                    ic(tb.Check.new, size: 14, color: D.ok),
                  ])
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    DElapsed(from: it.started),
                    const SizedBox(width: 6),
                    const RepaintBoundary(child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: D.accent))),
                  ]),
          ),
          body: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectableText(it.detail,
                style: txt(11.5, color: D.muted, height: 1.5).copyWith(fontFamily: 'monospace')),
          ),
        );
      default:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: D.danger.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(D.rMd),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: ic(tb.AlertCircle.new, size: 15, color: D.danger)),
            const SizedBox(width: 9),
            Expanded(
              child: SelectableText(it.text,
                  textDirection: _dirOf(it.text), style: txt(12.5, color: D.fg, height: 1.5)),
            ),
          ]),
        );
    }
  }
}

/// Answer typography: accent links, quiet inline code chips, heading weights
/// that step down instead of shouting, hairline rules.
final _mdTheme = GptMarkdownThemeData(
  brightness: Brightness.dark,
  highlightColor: D.surfaceHi,
  linkColor: D.accent,
  linkHoverColor: D.accent,
  hrLineColor: D.borderSoft,
  hrLineThickness: 1,
  h1: txt(21, weight: FontWeight.w700, height: 1.45),
  h2: txt(18.5, weight: FontWeight.w700, height: 1.45),
  h3: txt(16.5, weight: FontWeight.w600, height: 1.5),
  h4: txt(15.5, weight: FontWeight.w600, height: 1.5),
  inlineCode: InlineCodeStyle(
    color: D.fg,
    backgroundColor: D.surfaceHi,
    borderColor: D.borderSoft,
    borderWidth: 1,
    borderRadius: Radius.circular(6),
    fontSizeFactor: 0.88,
  ),
);

String _arDuration(int s) {
  if (s < 60) return '$s秒';
  return '${s ~/ 60}分${(s % 60).toString().padLeft(2, '0')}秒';
}

String _tail(String s, int n) {
  final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t.length <= n ? t : '...${t.substring(t.length - n)}';
}

/// Icon per tool family so a column of steps can be scanned without reading.
IconCtor _toolIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('terminal') || n.contains('shell') || n.contains('bash') || n.contains('process')) return tb.Terminal2.new;
  if (n.contains('search') || n.contains('grep') || n.contains('find')) return tb.Search.new;
  if (n.contains('read') || n.contains('file') || n.contains('write') || n.contains('patch')) return tb.FileText.new;
  if (n.contains('web') || n.contains('browser') || n.contains('fetch') || n.contains('extract')) return tb.World.new;
  if (n.contains('delegate') || n.contains('agent')) return tb.BinaryTree.new;
  if (n.contains('image') || n.contains('vision')) return tb.Photo.new;
  if (n.contains('memory') || n.contains('skill')) return tb.Bookmark.new;
  return tb.Tool.new;
}

class RequestCard extends StatefulWidget {
  const RequestCard({super.key, required this.store});
  final HermesStore store;
  @override
  State<RequestCard> createState() => _RequestCardState();
}

class _RequestCardState extends State<RequestCard> {
  final ctl = TextEditingController();

  String _firstQuestion(Map<String, dynamic> p) {
    final qs = p['questions'] as List?;
    return (qs != null && qs.isNotEmpty) ? '${qs.first['question']}' : '';
  }

  List<String> _firstChoices(Map<String, dynamic> p) {
    final qs = p['questions'] as List?;
    if (qs == null || qs.isEmpty) return const [];
    return ((qs.first['choices'] as List?) ?? const []).map((e) => '$e').toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.store.pending!;
    final isApproval = p.method == 'approval';
    final direct = ((p.params['choices'] as List?) ?? const []).map((e) => '$e').toList();
    final choices = direct.isEmpty ? _firstChoices(p.params) : direct;
    return DGlass(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      pad: const EdgeInsets.all(12),
      radius: D.rLg,
      tint: G.panelTint,
          panel: true,
      body: const Color(0xFF2A1E1A), // warm accent-tinted panel: needs attention
      child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            ic(isApproval ? tb.ShieldCheck.new : tb.HelpCircle.new, size: 16, color: kFg),
            const SizedBox(width: 8),
            Text(isApproval ? '需要权限才能运行' : '来自 Hermes 的问题', textDirection: dDirOf(isApproval ? '需要权限才能运行' : '来自 Hermes 的问题'),
                style: const TextStyle(fontWeight: FontWeight.w600, color: kFg)),
          ]),
          const SizedBox(height: 8),
          if (isApproval) ...[
            if ('${p.params['description'] ?? ''}'.isNotEmpty)
              Text('${p.params['description']}', textDirection: dDirOf('${p.params['description']}'), style: const TextStyle(color: kMfg, fontSize: 12)),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 120),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: kBg.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                child: Text('${p.params['command'] ?? ''}',
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(color: kFg, fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: DBtn(label: '允许', dense: true, haptic: Hx.heavy, onPressed: () => widget.store.answer({'choice': 'once'}))),
              const SizedBox(width: 8),
              if (p.params['allow_session'] != false) ...[
                Expanded(
                    child: DBtn(
                        label: '本会话',
                        dense: true,
                        kind: DBtnKind.outline,
                        onPressed: () => widget.store.answer({'choice': 'session'}))),
                const SizedBox(width: 8),
              ],
              Expanded(
                  child: DBtn(
                      label: '拒绝',
                      dense: true,
                      kind: DBtnKind.outline,
                      haptic: Hx.heavy,
                      onPressed: () => widget.store.answer({'choice': 'deny'}))),
            ]),
          ] else ...[
            Text('${p.params['question'] ?? _firstQuestion(p.params)}', textDirection: dDirOf('${p.params['question'] ?? _firstQuestion(p.params)}'), style: const TextStyle(color: kFg, height: 1.5)),
            const SizedBox(height: 8),
            for (final c in choices)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: DBtn(
                  label: c,
                  kind: DBtnKind.outline,
                  onPressed: () => widget.store.answer({'回答': c}),
                ),
              ),
            Row(children: [
              Expanded(
                child: DInput(
                  child: TextField(
                    controller: ctl,
                    style: txt(13.5),
                    cursorColor: D.accent,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '换个回答',
                      hintStyle: TextStyle(color: D.muted, fontSize: 13.5),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              DIconBtn(
                icon: tb.ArrowUp.new,
                primary: true,
                onPressed: () {
                  if (ctl.text.trim().isNotEmpty) widget.store.answer({'answer': ctl.text.trim()});
                },
              ),
            ]),
          ],
        ]),
      ),
      ),
    );
  }
}

class Composer extends StatefulWidget {
  const Composer({super.key, required this.store, required this.api});
  final HermesStore store;
  final HermesApi api;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final ctl = TextEditingController();
  final rec = AudioRecorder();
  bool recording = false;
  bool transcribing = false;
  Duration elapsed = Duration.zero;
  Timer? ticker;

  /// The session whose draft is in [ctl]; a change means the user switched chats.
  String? _draftKey;

  @override
  void initState() {
    super.initState();
    ctl.addListener(_onText);
    widget.store.addListener(_onStore);
    _loadDraft();
  }

  void _onText() {
    setState(() {});
    if (_draftKey == widget.store.draftKey) widget.store.saveDraft(ctl.text);
  }

  /// Each session keeps its own draft: switching chats swaps the text instead of
  /// carrying the previous session's draft into the new one.
  void _loadDraft() {
    final k = widget.store.draftKey;
    _draftKey = k;
    final d = widget.store.currentDraft;
    if (ctl.text != d) {
      ctl.value = TextEditingValue(text: d, selection: TextSelection.collapsed(offset: d.length));
    }
  }

  void _onStore() {
    if (!mounted) return;
    if (widget.store.draftKey != _draftKey) _loadDraft();
    _takeDraft();
  }

  /// A suggestion chip filled the composer: place it, focus nothing, send nothing.
  void _takeDraft() {
    final d = widget.store.draftRequest;
    if (d == null || !mounted) return;
    widget.store.takeDraft();
    ctl.text = d;
    ctl.selection = TextSelection.collapsed(offset: d.length);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    ticker?.cancel();
    rec.dispose();
    ctl.dispose();
    super.dispose();
  }

  void _snack(String t) => DFeedback.show(context, t);

  String get slashQuery {
    final t = ctl.text;
    if (!t.startsWith('/') || t.contains(' ') || t.contains('\n')) return '';
    return t;
  }

  void _say(String t) => _snack(t);

  Future<void> startRec() async {
    if (!await rec.hasPermission()) {
      if (mounted) _say('需要麦克风权限');
      return;
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/hermes-${DateTime.now().millisecondsSinceEpoch}.m4a';
    await rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, sampleRate: 16000, numChannels: 1, bitRate: 48000),
        path: path);
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      recording = true;
      elapsed = Duration.zero;
    });
    ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => elapsed += const Duration(seconds: 1)));
  }

  Future<void> stopRec({bool cancel = false}) async {
    ticker?.cancel();
    final path = await rec.stop();
    setState(() => recording = false);
    if (path == null) return;
    if (cancel) {
      File(path).delete().ignore();
      return;
    }
    setState(() => transcribing = true);
    try {
      final bytes = await File(path).readAsBytes();
      final text = await widget.api.transcribe(bytes, 'audio/m4a');
      if (text.isNotEmpty) {
        final cur = ctl.text.trim();
        ctl.text = cur.isEmpty ? text : '$cur $text';
        ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
      } else if (mounted) {
        _say('未捕获到语音');
      }
    } catch (e) {
      if (mounted) _say('$e');
    } finally {
      File(path).delete().ignore();
      if (mounted) setState(() => transcribing = false);
    }
  }

  Future<void> send() async {
    final t = ctl.text;
    final accepted = await widget.store.send(t);
    if (mounted && accepted && ctl.text == t) ctl.clear();
  }

  Future<void> pickFiles() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles();
    } catch (e) {
      _say('无法打开文件选择器：$e');
      return;
    }
    for (final f in files) {
      final len = await f.length() ?? 0;
      if (len > 25 * 1024 * 1024) {
        _say('${f.name} 超过 25 MB');
        continue;
      }
      unawaited(widget.store.attach(f.name, await f.readAsBytes()));
    }
  }

  Future<void> steerOrQueue({required bool steer}) async {
    final t = ctl.text;
    final accepted = steer ? await widget.store.steer(t) : await widget.store.enqueue(t);
    if (mounted && accepted && ctl.text == t) ctl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final q = slashQuery.toLowerCase();
    final matches = q.isEmpty
        ? <CommandEntry>[]
        : (store.commands.where((c) => c.name.toLowerCase().startsWith(q)).toList()
          ..sort((a, b) => a.name.length.compareTo(b.name.length)));
    final shown = matches.take(40).toList();
    final effort = '${store.info['reasoning_effort'] ?? ''}';
    final canAct = ctl.text.trim().isNotEmpty || store.attachments.isNotEmpty;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      BackgroundStrip(
        items: store.background,
        onStop: store.stopBackground,
        onDismiss: store.dismissBackground,
      ),
      DReveal(
        show: store.currentQueue.isNotEmpty,
        child: DGlass(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          pad: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          radius: D.rLg,
          tint: G.cardTint,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              ic(tb.Clock.new, size: 15),
              const SizedBox(width: 7),
              Expanded(child: Text('已排队（${store.currentQueue.length}）', textDirection: dDirOf('已排队（${store.currentQueue.length}）'), style: txt(12.5, weight: FontWeight.w600))),
              if (!store.running)
                DIconBtn(
                  icon: tb.Refresh.new, size: 28, tooltip: '重发队列',
                  onPressed: store.submitting ? null : store.retryQueue,
                ),
            ]),
            for (final item in store.currentQueue)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(
                      child: Text(item.text.isEmpty ? '附件' : item.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: _dirOf(item.text),
                          style: txt(12.5, color: D.muted)),
                    ),
                    const SizedBox(width: 6),
                    DIconBtn(icon: tb.X.new, size: 26, onPressed: () => store.unqueue(item)),
                  ]),
                  for (final file in item.files)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: MediaCard(path: file.path, compact: true),
                    ),
                ]),
              ),
          ]),
        ),
      ),
      DReveal(
        show: shown.isNotEmpty,
        child: DGlass(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          radius: D.rLg,
          tint: G.panelTint,
          panel: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.42),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              shrinkWrap: true,
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final c = shown[i];
                final isSkill = c.group == 'Skills';
                final warn = c.name == '/yolo';
                return InkWell(
                  borderRadius: BorderRadius.circular(D.rMd),
                  onTap: () {
                    H.fire(Hx.select);
                    ctl.text = '${c.name} ';
                    ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    constraints: const BoxConstraints(minHeight: 44),
                    decoration: BoxDecoration(
                      color: warn ? D.danger.withValues(alpha: 0.10) : Colors.transparent,
                      borderRadius: BorderRadius.circular(D.rMd),
                    ),
                    child: Row(children: [
                      Text(c.name,
                          textDirection: TextDirection.ltr,
                          style: txt(13.5, color: warn ? D.danger : D.fg, weight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isSkill ? '技能' : c.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: _dirOf(c.description),
                          style: txt(12, color: D.faint),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ic(isSkill ? tb.Sparkles.new : tb.Slash.new, size: 15, color: isSkill ? D.accent : D.muted),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),
      ),
      DGlass(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        pad: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        radius: 28,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
          DReveal(
            show: store.attachments.isNotEmpty,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: SizedBox(
                height: store.attachments.any((a) => a.isImage && a.bytes.isNotEmpty) ? 56 : 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: store.attachments.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => AttachChip(a: store.attachments[i], onRemove: store.detach),
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: D.tIn,
            reverseDuration: D.tOut,
            switchInCurve: D.ease,
            switchOutCurve: D.easeIn,
            transitionBuilder: (w, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                child: w,
              ),
            ),
            child: recording
            ? Padding(
              key: const ValueKey('rec'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(width: 8, height: 8, decoration: const BoxDecoration(color: D.danger, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text('${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
                    textDirection: TextDirection.ltr, style: txt(13, color: D.danger)),
                const SizedBox(width: 10),
                Expanded(child: Text('录音中;停止后用 Groq 转写', textDirection: TextDirection.ltr, style: txt(12, color: D.muted))),
              ]),
            )
          : Padding(
              key: const ValueKey('text'),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TextField(
              controller: ctl,
              minLines: 1,
              maxLines: 6,
              textDirection: _dirOf(ctl.text.isEmpty ? 'a' : ctl.text),
              style: txt(15, height: 1.45),
              cursorColor: D.accent,
              decoration: InputDecoration(
                hintText: transcribing
                    ? '转写中...'
                    : store.running
                        ? 'Hermes 正在工作:输入可指引或排队'
                        : '输入消息,或输入 / 查看命令',
                hintStyle: txt(14, color: D.muted),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            ),
          ),
          DReveal(
            show: store.running && canAct && !recording,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  DBtn(
                    label: '指引',
                    icon: tb.Directions.new,
                    dense: true,
                    haptic: Hx.heavy,
                    onPressed: store.submitting ? null : () => steerOrQueue(steer: true),
                  ),
                  DBtn(
                    label: '排队',
                    icon: tb.Clock.new,
                    kind: DBtnKind.outline,
                    dense: true,
                    haptic: Hx.medium,
                    onPressed: store.submitting ? null : () => steerOrQueue(steer: false),
                  ),
                ]),
              ),
            ),
          ),

          Row(children: [
            if (recording) ...[
              DBtn(
                label: '取消',
                icon: tb.X.new,
                kind: DBtnKind.ghost,
                dense: true,
                onPressed: () => stopRec(cancel: true),
              ),
              const Spacer(),
            ] else ...[
              DIconBtn(icon: tb.Paperclip.new, size: 40, tooltip: '附加文件', onPressed: pickFiles),
              DIconBtn(
                icon: tb.Slash.new,
                size: 40,
                tooltip: '命令',
                onPressed: () {
                  ctl.text = '/';
                  ctl.selection = const TextSelection.collapsed(offset: 1);
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DModelChip(
                    model: store.currentModel,
                    effort: _effortLabel(effort),
                    onTap: () => showModelSheet(context, store),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (transcribing)
              const Padding(
                padding: EdgeInsets.all(8),
                child: RepaintBoundary(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: D.muted))),
              )
            else
              DIconBtn(
                icon: recording ? tb.PlayerStop.new : tb.Microphone.new,
                active: recording,
                size: 40,
                tooltip: recording ? '停止录音' : '语音听写',
                haptic: recording ? Hx.medium : Hx.heavy,
                onPressed: recording ? () => stopRec() : startRec,
              ),
            if (!recording) ...[
              const SizedBox(width: 4),
              DIconBtn(
                icon: store.running ? tb.PlayerStop.new : tb.ArrowUp.new,
                primary: true,
                active: store.running,
                size: 40,
                tooltip: store.running ? '停止' : '发送',
                haptic: store.running ? Hx.heavy : Hx.medium,
                onPressed: store.running ? store.interrupt : (canAct ? send : null),
              ),
            ],
          ]),
        ]),
      ),
    ]);
  }
}

String _effortLabel(String e) => switch (e) {
      'none' => '无',
      'minimal' => '最低',
      'low' => '低',
      'medium' => '中',
      'high' => '高',
      'xhigh' => '极高',
      'max' => '最大',
      '' => 'Default',
      _ => e,
    };

/// Compact Thinking level for tight segment cells (always English).
String _effortShort(String e) => switch (e) {
      'medium' => '中',
      'xhigh' => '极高',
      _ => _effortLabel(e),
    };

/// Drawer rename: one text field, committed through the store's
/// ``session.mutate rename``. Pops true only when the gateway accepted it.
class _RenameSessionDialog extends StatefulWidget {
  const _RenameSessionDialog({required this.initial, required this.onRename});
  final String initial;
  final Future<bool> Function(String title) onRename;
  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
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
      setState(() => error = '标题不能为空。');
      return;
    }
    if (t == widget.initial) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.onRename(t);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop(true);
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
            Text('重命名会话', textDirection: dDirOf('重命名会话'), style: txt(17, weight: FontWeight.w700, height: 1.35)),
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
                      hintText: '新的会话标题',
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
            DBtn(label: busy ? '保存中…' : '保存', icon: tb.Check.new, onPressed: busy ? null : _save),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: busy ? null : () => Navigator.of(context).pop(false)),
          ]),
        ),
      ),
    );
  }
}
Future<void> showModelSheet(BuildContext context, HermesStore store) {
  store.loadModels();
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 300),
      reverseDuration: Duration(milliseconds: 180),
      curve: Cubic(0.2, 1.1, 0.3, 1), // rises with a soft liquid overshoot
      reverseCurve: D.easeIn,
    ),
    builder: (c) => ModelSheet(store: store),
  );
}

class ModelSheet extends StatefulWidget {
  const ModelSheet({super.key, required this.store});
  final HermesStore store;
  @override
  State<ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<ModelSheet> {
  String q = '';
  bool busy = false;

  Widget _switchRow(IconCtor icon, String label, bool value, ValueChanged<bool> onChanged) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 8, 4),
        child: Row(children: [
          ic(icon, size: 17, color: value ? D.accent : D.muted),
          const SizedBox(width: 12),
          Expanded(child: Text(label, textDirection: dDirOf(label), style: txt(14))),
          Switch(
            value: value,
            onChanged: (v) {
              H.fire(Hx.select);
              onChanged(v);
            },
            activeThumbColor: Colors.white,
            activeTrackColor: D.accent,
            inactiveThumbColor: D.muted,
            inactiveTrackColor: D.surfaceTop,
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
        ]),
      );

  Widget _effortRow(String effort) {
    const options = ['low', 'medium', 'high', 'xhigh', 'max'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ic(tb.Brain.new, size: 17, color: D.accent),
          const SizedBox(width: 12),
          Text('思考中', textDirection: TextDirection.ltr, style: txt(14, weight: FontWeight.w500)),
          const Spacer(),
          Text(_effortLabel(effort), textDirection: TextDirection.ltr, style: txt(12, color: D.faint)),
        ]),
        const SizedBox(height: 10),
        DSegmented(
          options: options,
          // Segment cells are ~60 px on a phone: short labels so every level
          // fits on one line. The full name stays in the header row above.
          labels: [for (final e in options) _effortShort(e)],
          value: effort,
          onChanged: (e) => widget.store.setConfig('reasoning', e),
        ),
      ]),
    );
  }

  Future<void> _showAddCustomModelDialog(BuildContext context) async {
    final added = await showDDialog<bool>(
        context, (c) => _AddCustomModelDialog(store: widget.store));
    if (added == true && context.mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final kb = MediaQuery.of(context).viewInsets.bottom;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final s = widget.store;
        final terms = q.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
        final list = s.models
            .where((m) => terms.every((t) => '${m.model} ${m.provider} ${m.providerName}'.toLowerCase().contains(t)))
            .toList();
        // The current provider's group comes first so the selected model is in view.
        if (q.isEmpty) {
          final mine = list.where((m) => m.provider == s.currentProvider).toList();
          list
            ..removeWhere((m) => m.provider == s.currentProvider)
            ..insertAll(0, mine);
        }
        final fast = s.info['fast'] == true;
        final yolo = s.info['yolo'] == true;
        final effort = '${s.info['reasoning_effort'] ?? ''}';
        String? lastProv;
        final rows = <Widget>[];
        for (final m in list.take(150)) {
          if (m.provider != lastProv) {
            lastProv = m.provider;
            rows.add(Padding(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
              child: Text(m.providerName.toUpperCase(),
                  textDirection: TextDirection.ltr,
                  style: txt(11, color: D.faint, weight: FontWeight.w700).copyWith(letterSpacing: 0.6)),
            ));
          }
          final cur = m.model == s.currentModel && m.provider == s.currentProvider;
          rows.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Material(
              color: cur ? D.surfaceHi.withValues(alpha: 0.9) : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(D.rLg),
                side: BorderSide(color: cur ? D.hairline : Colors.transparent),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(D.rMd),
                onTap: busy
                    ? null
                    : () async {
                        H.fire(Hx.medium);
                        setState(() => busy = true);
                        final ok = await s.setConfig('model', '${m.model} --provider ${m.provider}',
                          confirm: (message) async {
                            if (!context.mounted) return false;
                            return await showDDialog<bool>(context, (c) => DDialog(
                              title: '确认切换模型',
                              kind: DNoticeKind.warning,
                              body: '已选模型：${m.model}\n\n'
                                  '更换可能影响上下文大小或对话费用。请查看服务器警告：\n\n'
                                  '$message',
                              actions: [
                                DBtn(label: '保持当前模型', kind: DBtnKind.outline,
                                    onPressed: () => Navigator.of(c).pop(false)),
                                DBtn(label: '切换模型', icon: tb.Check.new,
                                    onPressed: () => Navigator.of(c).pop(true)),
                              ],
                            )) ?? false;
                          },
                        );
                        if (!context.mounted) return;
                        setState(() => busy = false);
                        if (ok) Navigator.of(context).pop();
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(dModelShort(m.model), textDirection: dDirOf(dModelShort(m.model)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: txt(14, weight: cur ? FontWeight.w600 : FontWeight.w500, height: 1.3)),
                            if (dModelShort(m.model) != m.model)
                              Text(m.model, textDirection: dDirOf(m.model),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: txt(11, color: D.muted, height: 1.35)),
                            if (m.isCustom)
                              Container(
                                margin: const EdgeInsets.only(top: 3),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: D.accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(D.rPill),
                                ),
                                child: Text('自定义', textDirection: TextDirection.ltr, style: txt(10, color: D.accent, height: 1.2)),
                              ),
                          ]),
                        ),
                        if (m.isCustom)
                          GestureDetector(
                            onTap: () async {
                              H.fire(Hx.select);
                              final ok = await showDDialog<bool>(context, (c) => DDialog(
                                    title: '删除自定义模型',
                                    kind: DNoticeKind.warning,
                                    body: '“${m.model}”将从自定义模型中删除，服务器上的模型不受影响。',
                                    actions: [
                                      DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
                                      DBtn(
                                          label: '删除',
                                          icon: tb.Trash.new,
                                          kind: DBtnKind.danger,
                                          haptic: Hx.heavy,
                                          onPressed: () => Navigator.of(c).pop(true)),
                                    ],
                                  ));
                              if (ok == true && context.mounted) {
                                await widget.store.removeCustomModel(m.provider, m.model);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: ic(tb.Trash.new, size: 15, color: D.muted),
                            ),
                          ),
                        // Selected mark: a small glass drop (same rim, lit top
                        // edge and soft shadow as every glass control) holding
                        // a coral check, scaling in when the row becomes current.
                        AnimatedSwitcher(
                          duration: D.tIn,
                          switchInCurve: D.spring,
                          switchOutCurve: D.easeIn,
                          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                          child: cur
                              ? Padding(
                                  key: const ValueKey('on'),
                                  padding: const EdgeInsets.only(left: 10),
                                  child: DGlassPill(
                                    width: 28,
                                    height: 28,
                                    radius: 14,
                                    body: D.surfaceTop,
                                    tint: 0.95,
                                    child: Center(child: ic(tb.Check.new, size: 15, color: D.accent)),
                                  ),
                                )
                              : const SizedBox(key: ValueKey('off')),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ));
        }
        return Padding(
          padding: EdgeInsets.only(bottom: kb),
          child: DGlass(
            height: h * 0.86,
            margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            radius: 34,
                        tint: G.panelTint,
          panel: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 14),
                  decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(children: [
                  ic(tb.Cpu.new, size: 18, color: D.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text('模型与设置', textDirection: TextDirection.ltr, style: txt(17, weight: FontWeight.w700))),
                  AnimatedOpacity(
                    opacity: busy ? 1 : 0,
                    duration: D.tIn,
                    child: const RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.accent))),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: D.bg.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(D.rLg),
                    border: Border.all(color: D.hairline),
                  ),
                  child: Column(children: [
                    _effortRow(effort),
                    Container(height: 1, margin: const EdgeInsetsDirectional.only(start: 43), color: D.borderSoft),
                    _switchRow(tb.Bolt.new, '快速模式', fast, (v) => s.setConfig('fast', v ? 'fast' : 'normal')),
                    Container(height: 1, margin: const EdgeInsetsDirectional.only(start: 43), color: D.borderSoft),
                    _switchRow(tb.ShieldOff.new, '本会话自动批准', yolo,
                        (v) => s.setConfig('yolo', v ? 'on' : 'off')),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Text('模型', textDirection: TextDirection.ltr, style: txt(12, color: D.faint, weight: FontWeight.w600, height: 1.3)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: DInput(
                  child: Row(children: [
                    ic(tb.Search.new, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        onChanged: (v) => setState(() => q = v),
                        style: txt(14),
                        cursorColor: D.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '搜索模型或服务商',
                          hintStyle: txt(14, color: D.faint),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    Text('${list.length}', textDirection: dDirOf('${list.length}'), style: txt(11, color: D.faint)),
                  ]),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: AnimatedSwitcher(
                  duration: D.tIn,
                  switchInCurve: D.ease,
                  child: s.models.isEmpty
                      ? const Center(key: ValueKey('load'), child: CircularProgressIndicator(color: D.accent))
                      : list.isEmpty
                          ? Center(key: const ValueKey('none'), child: Text('无结果', textDirection: TextDirection.ltr, style: txt(13, color: D.muted)))
                          : ListView(
                              key: const ValueKey('list'),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              children: rows,
                            ),
                ),
              ),
              if (s.models.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: DBtn(
                  label: '添加自定义模型',
                  icon: tb.Plus.new,
                  kind: DBtnKind.outline,
                  onPressed: () {
                    H.fire(Hx.select);
                    _showAddCustomModelDialog(context);
                  },
                ),
              ),
              const SizedBox(height: 8),
            ]),
          ),
        );
      },
    );
  }
}


/// Dialog for adding a hand-entered model (provider + model name) to the
/// picker. Stored on this device only; the gateway never sees it, so it also
/// covers models the server's picker cache has not picked up yet.
class _AddCustomModelDialog extends StatefulWidget {
  const _AddCustomModelDialog({required this.store});
  final HermesStore store;
  @override
  State<_AddCustomModelDialog> createState() => _AddCustomModelDialogState();
}

class _AddCustomModelDialogState extends State<_AddCustomModelDialog> {
  final provider = TextEditingController();
  final model = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    provider.dispose();
    model.dispose();
    super.dispose();
  }

  Widget _field(String label, TextEditingController c, IconCtor icon, String hint) =>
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
                textDirection: TextDirection.ltr,
                style: txt(14.5),
                cursorColor: D.accent,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hint,
                  hintStyle: txt(14.5, color: D.faint),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ]),
        ),
      ]);

  Future<void> _save() async {
    if (busy) return;
    if (provider.text.trim().isEmpty || model.text.trim().isEmpty) {
      setState(() => error = '请填写服务商和模型名。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.store.addCustomModel(provider.text, model.text);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop(true);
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
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: D.accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Center(child: ic(tb.Plus.new, size: 19, color: D.accent)),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Text('添加自定义模型', textDirection: dDirOf('添加自定义模型'),
                      style: txt(17, weight: FontWeight.w700, height: 1.35))),
              DIconBtn(icon: tb.X.new, size: 36, tooltip: '关闭', onPressed: () => Navigator.of(context).maybePop()),
            ]),
            const SizedBox(height: 14),
            Text('填入服务商和模型名，例如服务商 workbuddy、模型 deepseek-v4-pro。保存后会出现在模型列表中，仅保存在本机。',
                textDirection: TextDirection.ltr, style: txt(13.5, color: D.muted, height: 1.65)),
            const SizedBox(height: 14),
            _field('服务商', provider, tb.Cpu.new, '如 workbuddy'),
            const SizedBox(height: 10),
            _field('模型', model, tb.Brain.new, '如 deepseek-v4-pro'),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 20),
            DBtn(label: '保存', icon: tb.Check.new, onPressed: busy ? null : _save),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(context).maybePop()),
          ]),
        ),
      ),
    );
  }
}

String _statusLabel(String s) => switch (s) {
      'working' => '工作中',
      'streaming' => '书写中',
      'waiting' => '等待你输入',
      'starting' => '启动中',
      'resuming' => '恢复中',
      _ => '空闲',
    };

/// Pulsing green dot for sessions/agents that are working.
class StatusDot extends StatefulWidget {
  const StatusDot({super.key, required this.busy});
  final bool busy;
  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.busy) {
      return Container(width: 9, height: 9, decoration: const BoxDecoration(color: kMfg, shape: BoxShape.circle));
    }
    // Own layer: the breathing dot repaints alone, never the glass around it.
    return RepaintBoundary(
      child: FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(c),
        child: Container(width: 9, height: 9, decoration: const BoxDecoration(color: kOk, shape: BoxShape.circle)),
      ),
    );
  }
}

class BioToggle extends StatefulWidget {
  const BioToggle({super.key});
  @override
  State<BioToggle> createState() => _BioToggleState();
}

class _BioToggleState extends State<BioToggle> {
  bool on = false;
  bool avail = false;

  void _snack(String t) => DFeedback.show(context, t);

  @override
  void initState() {
    super.initState();
    () async {
      final a = await canUseBiometric();
      final o = await HermesApi.biometricEnabled();
      if (mounted) {
        setState(() {
          avail = a;
          on = o;
        });
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    if (!avail) return const SizedBox.shrink();
    return DIconBtn(
      icon: tb.Fingerprint.new,
      size: 40,
      tint: on ? kOk : kMfg,
      tooltip: on ? '生物识别锁定已开启' : '生物识别锁定已关闭',
      onPressed: () async {
        if (!await biometricCheck()) return;
        await HermesApi.setBiometric(!on);
        setState(() => on = !on);
        if (context.mounted) {
          _snack(on ? '生物识别锁定已启用' : '生物识别锁定已停用');
        }
      },
    );
  }
}


IconCtor _fileIcon(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  if (const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp'}.contains(ext)) return tb.Photo.new;
  if (const {'md', 'txt', 'pdf', 'docx', 'doc', 'csv', 'json', 'html', 'log'}.contains(ext)) return tb.FileText.new;
  return tb.File.new;
}

/// Pending upload in the composer: spinner while uploading, x to drop it.
class AttachChip extends StatelessWidget {
  const AttachChip({super.key, required this.a, required this.onRemove});
  final Attachment a;
  final void Function(Attachment) onRemove;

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
                    child: const Center(
                        child: RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.fg)))),
                  ),
              ]),
            ),
          ),
          PositionedDirectional(
            top: -6,
            end: -6,
            child: Material(
              color: D.surfaceHi,
              shape: const CircleBorder(side: BorderSide(color: D.bg, width: 2)),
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
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        a.uploading
            ? const RepaintBoundary(child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: D.accent)))
            : Tooltip(
                message: a.error == null ? a.name : '上传失败，重新发送可重试：${a.error}',
                child: ic(a.error == null ? _fileIcon(a.name) : tb.AlertCircle.new,
                    size: 15, color: a.error == null ? D.accent : D.danger),
              ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Text(a.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: txt(12.5)),
        ),
        const SizedBox(width: 2),
        DIconBtn(icon: tb.X.new, size: 28, onPressed: () => onRemove(a)),
      ]),
    );
  }
}

/// Inline player for a markdown image that points at a video file
/// (`![alt](https://.../x.mp4)`). The markdown widget renders any image as a
/// bitmap, so a video URL shows as a broken placeholder; this plays it
/// instead. Tap the frame to start, tap again to pause; the bar below scrubs
/// and shows the time, and the link button opens the same URL in the system
/// browser.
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
                          ? const RepaintBoundary(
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
                    colors: const VideoProgressColors(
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

String _fmtTime(Duration d) {
  final s = d.inSeconds;
  return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

/// An inline markdown image: resolves any source (server path, network URL,
/// base64 data image) to bytes and shows it, with a download entry — tap
/// the picture to view it full-screen, tap the download button to save it
/// to the gallery.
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
      if (mounted) setState(() => _bytes = Uint8List.fromList(b));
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
          ? const RepaintBoundary(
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

/// Full-screen image viewer: pinch to zoom, save to the gallery, close.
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
      child: Stack(children: [
        Center(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 4,
            child: Image.memory(_uiBytes, gaplessPlayback: true),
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
    );
  }
}

/// A video whose file lives on the server's disk: download it to the phone
/// first, then play the local copy.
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
            ? const RepaintBoundary(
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

/// A file the agent sent (`MEDIA:<path>`): tap to download and open it,
/// images preview inline once fetched.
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
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final b = await api.download(widget.path);
      if (mounted) setState(() => bytes = b);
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
                  ? const RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.accent)))
                  : ic(bytes == null ? tb.Download.new : tb.Share.new, size: 17),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// New messages rise 10px and fade in once; rebuilds don't replay it.
class EnterAnim extends StatelessWidget {
  const EnterAnim({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: D.tIn,
      curve: D.ease,
      child: child,
      builder: (context, t, c) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: c),
      ),
    );
  }
}


/// Route transition: incoming page slides 8% from the end edge and fades in on
/// the decelerate curve; the outgoing one drifts back and dims, accelerating away.
class DPageTransitions extends PageTransitionsBuilder {
  const DPageTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Incoming page: slides from the end edge with a slight liquid overshoot.
    final a = CurvedAnimation(parent: animation, curve: const Cubic(0.2, 1.08, 0.3, 1), reverseCurve: D.easeIn);
    final b = CurvedAnimation(parent: secondaryAnimation, curve: D.ease, reverseCurve: D.easeIn);
    // Outgoing page drifts back slightly; transforms only (no scale or fade
    // of a glass-heavy page, which forces its layers to re-render per frame).
    return SlideTransition(
      position: Tween(begin: Offset.zero, end: Offset(rtl ? 0.08 : -0.08, 0)).animate(b),
      child: SlideTransition(
        position: Tween(begin: Offset(rtl ? -1.0 : 1.0, 0), end: Offset.zero).animate(a),
        child: child,
      ),
    );
  }
}

/// Small header for pushed pages: back on the right, title after it.
class _PageBar extends StatelessWidget {
  const _PageBar({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => DGlass(
        margin: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        pad: const EdgeInsets.fromLTRB(4, 4, 12, 4),
        radius: 26,
                child: Row(children: [
          DIconBtn(
            icon: tb.ArrowRight.new,
            size: 40,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(title, textDirection: dDirOf(title), style: txt(17, weight: FontWeight.w700))),
        ]),
      );
}

/// Saved gateways: switch, add, edit, delete. Switching logs in to the chosen
/// gateway and hands the fresh [HermesApi] back to the caller.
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
    final a = HermesApi(Connections.normalizeUrl(c.url), c.user, c.pass)..connId = c.id;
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
                const RepaintBoundary(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary)))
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
                ? const Center(child: CircularProgressIndicator(color: kPrimary))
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

/// Add or edit one gateway. Saving verifies login + WS ticket first, then hands
/// the ready [HermesApi] back; deleting returns the string `deleted`.
class ConnectionEditorPage extends StatefulWidget {
  const ConnectionEditorPage({super.key, this.existing});

  final Conn? existing;

  @override
  State<ConnectionEditorPage> createState() => _ConnectionEditorPageState();
}

class _ConnectionEditorPageState extends State<ConnectionEditorPage> {
  late final TextEditingController name = TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController url = TextEditingController(text: widget.existing?.url ?? '');
  late final TextEditingController user = TextEditingController(text: widget.existing?.user ?? '');
  late final TextEditingController pass = TextEditingController(text: widget.existing?.pass ?? '');
  bool obscure = true;
  bool busy = false;
  bool testBusy = false;
  String? error;
  String? okMsg;

  @override
  void dispose() {
    name.dispose();
    url.dispose();
    user.dispose();
    pass.dispose();
    super.dispose();
  }

  String? _validate() {
    if (url.text.trim().isEmpty) return '请输入服务器地址。';
    final bad = Connections.cleartextProblem(Connections.normalizeUrl(url.text));
    if (bad != null) return bad;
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
    return HermesApi(Connections.normalizeUrl(url.text), user.text.trim(), pass.text)
      ..connId = widget.existing?.id;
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
      {String? hint, bool obscureField = false, Widget? suffix}) {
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
                  _efield('服务器地址', url, tb.World.new),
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
