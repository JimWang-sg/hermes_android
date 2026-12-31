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
import 'updater.dart';
import 'api.dart';
import 'storage.dart';
import 'chat_links.dart';
import 'bots.dart';
import 'connections.dart';
import 'design.dart';
import 'log.dart';
import 'glass.dart';
import 'img_cache.dart';
import 'img_compress.dart';
import 'notify.dart';
import 'background_connection.dart';
import 'store.dart';

part 'ui/login.dart';
part 'ui/sessions_drawer.dart';
part 'ui/composer.dart';
part 'ui/media.dart';
part 'ui/connections.dart';
part 'ui/resources.dart';
part 'chat_search.dart';
part 'ui/settings.dart';
part 'ui/new_bot_dialog.dart';

// Hermes Desktop tokens (apps/desktop/src/styles.css), resolved from [D] at
// build time so they follow the light/dark switch.
Color get kBg => D.bg;
Color get kSide => D.surface;
Color get kCard => D.surface;
Color get kMuted => D.surfaceHi;
Color get kBorder => D.border;
Color get kFg => D.fg;
Color get kMfg => D.muted;
Color get kPrimary => D.accent;
Color get kOk => D.ok;
Color get kRec => D.danger;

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
  await loadThemePreference();
  _applySystemBars();
  runApp(const HermesApp());
  unawaited(Notify.i.init());
  // Keep downloaded media from growing without bound.
  unawaited(sweepReceived());
}

/// Status/navigation bar colours follow the active palette (light bars on the
/// dark theme, dark icons on the light one).
void _applySystemBars() {
  final light = themeLight.value;
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: D.bg,
    systemNavigationBarColor: D.bg,
    statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
    systemNavigationBarIconBrightness: light ? Brightness.dark : Brightness.light,
  ));
}

ShadColorScheme _scheme() => ShadColorScheme(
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

Widget ic(IconCtor f, {double size = 18, Color? color}) => f(color: color ?? kMfg, width: size, height: size);

class HermesApp extends StatefulWidget {
  const HermesApp({super.key});

  @override
  State<HermesApp> createState() => _HermesAppState();
}

class _HermesAppState extends State<HermesApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Once a day, quietly: a newer release only puts a badge on
    // Settings -> 版本与更新; nothing downloads without the user tapping it.
    unawaited(AppLog.i.load());
    unawaited(UpdateCheck.maybeCheck());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Follow-the-system theme repaints when the phone flips light/dark.
  @override
  void didChangePlatformBrightness() => applyThemePref();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: fontScale,
      builder: (context, _, _) => ValueListenableBuilder<bool>(
      valueListenable: themeLight,
      builder: (context, light, _) {
        final shad = ShadThemeData(
          brightness: light ? Brightness.light : Brightness.dark,
          colorScheme: _scheme(),
          radius: BorderRadius.circular(12),
        );
        return ShadApp.custom(
      themeMode: light ? ThemeMode.light : ThemeMode.dark,
      theme: shad,
      darkTheme: shad,
      appBuilder: (context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Hermes',
        theme: ThemeData(
          brightness: light ? Brightness.light : Brightness.dark,
          scaffoldBackgroundColor: kBg,
          colorScheme: (light ? ColorScheme.light : ColorScheme.dark)(primary: kPrimary, surface: kBg, error: D.danger),
          splashFactory: NoSplash.splashFactory,
          textSelectionTheme: TextSelectionThemeData(
            cursorColor: D.accent,
            selectionColor: D.accent.withValues(alpha: 0.32),
            selectionHandleColor: D.accent,
          ),
          tooltipTheme: TooltipThemeData(
            decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(8),
                border: Border.all(color: D.borderSoft)),
            textStyle: TextStyle(color: D.fg, fontSize: 12),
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
      },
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

  @override
  void initState() {
    super.initState();
    themeLight.addListener(_onTheme);
    _init();
  }

  @override
  void dispose() {
    themeLight.removeListener(_onTheme);
    super.dispose();
  }

  /// Light/dark switch: repaint the bars; the home page listens to the same
  /// notifier and rebuilds its subtree in place, keeping the open session.
  void _onTheme() {
    if (!mounted) return;
    _applySystemBars();
    setState(() {});
  }

  Future<void> _init() async {
    final a = await HermesApi.load();
    final bio = a != null && await HermesApi.biometricEnabled();
    setState(() {
      api = a;
      locked = bio;
      ready = true;
    });
    if (a != null) unawaited(refreshGatewayName());
    if (bio) unawaited(_unlock());
  }

  Future<void> _unlock() async {
    if (await biometricCheck()) setState(() => locked = false);
  }

  Future<void> _afterFirstLogin(HermesApi a) async {
    setState(() => api = a);
    unawaited(refreshGatewayName());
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
          setState(() => api = n);
          unawaited(refreshGatewayName());
        },
        onLoggedOut: () {
          Navigator.of(context).pop();
          setState(() => api = null);
          gatewayName.value = '';
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) return Scaffold(body: Center(child: CircularProgressIndicator(color: kPrimary)));
    if (api == null) return LoginPage(onDone: _afterFirstLogin);
    if (locked) {
      return Scaffold(
        body: DAmbient(child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ic(tb.Fingerprint.new, size: 56, color: kFg),
            const SizedBox(height: 16),
            Text('Hermes 已锁定', textDirection: TextDirection.ltr, style: TextStyle(color: kFg, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 20),
            DBtn(label: '使用生物识别解锁', icon: tb.Fingerprint.new, onPressed: _unlock),
          ]),
        )),
      );
    }
    return HomePage(
      // One state for the whole session: theme flips rebuild in place and a
      // gateway switch rebinds the store inside didUpdateWidget, so the page
      // (and its background service) is never torn down.
      key: const ValueKey('home'),
      api: api!,
      onConnections: _openConnections,
      onLogout: () async {
        await api!.logout();
        gatewayName.value = '';
        setState(() => api = null);
      },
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
  late Gateway gw;
  late HermesStore store;
  final scaffoldKey = GlobalKey<ScaffoldState>();

  /// Builds the socket + store pair for the current gateway. Kept separate so
  /// a gateway switch can rebind in place (see [didUpdateWidget]) instead of
  /// tearing down the page — the background service must stay up.
  void _bindGateway() {
    currentApi = widget.api;
    gw = Gateway(widget.api);
    store = HermesStore(gw);
    store.addListener(_toast);
    store.addListener(_pullOffer);
    store.addListener(_onSessionChange);
    gw.addListener(_backgroundStatus);
  }

  /// Switching to another conversation must not leave the keyboard up over it.
  String? _lastOpenSid;

  void _onSessionChange() {
    final id = store.sid;
    if (id != _lastOpenSid) {
      _lastOpenSid = id;
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  void _unbindGateway() {
    store.removeListener(_toast);
    store.removeListener(_pullOffer);
    store.removeListener(_onSessionChange);
    gw.removeListener(_backgroundStatus);
    store.dispose();
    gw.dispose();
  }

  @override
  void initState() {
    super.initState();
    _bindGateway();
    WidgetsBinding.instance.addObserver(this);
    backgroundConnection.onNetworkAvailable = () => unawaited(gw.ensureHealthy());
    backgroundConnection.listen();
    unawaited(_startBackground());
    gw.connect();
    Notify.i.tapped.addListener(_openTapped);
    if (Notify.i.tapped.value != null) {
      _openTapped();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => scaffoldKey.currentState?.openDrawer());
    }
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) {
      // Same page, new gateway: swap the socket + store underneath it. The
      // old page used to be destroyed and rebuilt here, which raced the
      // foreground service (start vs stop in one frame) and killed the app.
      _unbindGateway();
      _bindGateway();
      gw.connect();
      _backgroundStatus();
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
    unawaited(backgroundConnection.stop());
    backgroundConnection.dispose();
    _topH.dispose();
    _botH.dispose();
    _unbindGateway();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild the whole page in place when the palette flips: D.* tokens are
    // read at build time, so one rebuild repaints everything without touching
    // the store, the socket or the conversation the reader is looking at.
    return ValueListenableBuilder<bool>(
      valueListenable: themeLight,
      builder: (context, _, _) => ListenableBuilder(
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
                    TopBar(
                      store: store,
                      onMenu: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        scaffoldKey.currentState?.openDrawer();
                      },
                    ),
                    const TopNoticeHost(),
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
                    DReveal(
                      show: store.failure != null,
                      child: store.failure == null ? const SizedBox.shrink() : SendFailureCard(store: store),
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
    ));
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
            style: TextStyle(color: kMfg, fontSize: 12),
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

/// Bumped when the reader asks for in-session search (top bar button or the
/// session menu); [ChatView] listens and opens its find bar.
final ValueNotifier<int> findInSessionTick = ValueNotifier<int>(0);

class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.store, required this.onMenu});
  final HermesStore store;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final title = store.sid == null ? 'Hermes' : (store.title.isEmpty ? '新建会话' : store.title);
    final link = store.gw.state;
    final host = hostOf(store.gw.api.baseUrl);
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
            // A bot chat shows whether its bot is running a turn right now;
            // any other session shows where it runs and whether it is online.
            if (store.sid != null && store.currentBot != null)
              BotStatus(key: const ValueKey('bot-header-status'), working: store.botWorking(store.currentBot!))
            else if (store.sid != null)
              // Prefer the gateway's saved name; fall back to its host until
              // the name has been read from storage.
              ValueListenableBuilder<String>(
                valueListenable: gatewayName,
                builder: (context, name, _) {
                  final sub = topBarSubtitle(link, gatewayLabel(name, host));
                  return Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: linkColor(link), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: dDirOf(sub),
                          style: txt(11, color: D.muted, height: 1.25)),
                    ),
                  ]);
                },
              ),
          ]),
        ),
        if (store.sid != null) ...[
          _BarBtn(
            icon: tb.Search.new,
            tooltip: '搜索会话',
            onPressed: () => findInSessionTick.value++,
          ),
          const SizedBox(width: 2),
          _BarBtn(
            icon: tb.Folder.new,
            tooltip: '资源',
            onPressed: () => unawaited(openResources(context, store)),
          ),
          const SizedBox(width: 2),
          _BarBtn(
            icon: tb.Dots.new,
            tooltip: '更多',
            onPressed: () => unawaited(showSessionMenu(context, store)),
          ),
        ],
      ]),
    );
  }
}

/// Host (and non-default port) of a gateway URL, for the header subtitle.
String hostOf(String baseUrl) {
  final u = Uri.tryParse(baseUrl.trim());
  if (u == null || u.host.isEmpty) return baseUrl.trim();
  return u.hasPort ? '${u.host}:${u.port}' : u.host;
}

/// Header label for the active gateway: its saved name, else its host.
String gatewayLabel(String name, String host) => name.trim().isNotEmpty ? name.trim() : host;

/// Header subtitle: "在线 · host", "重连中 · host", "未连接 · host".
String topBarSubtitle(LinkState st, String host) {
  final label = switch (st) {
    LinkState.connected => '在线',
    LinkState.connecting => '重连中',
    LinkState.offline => '未连接',
  };
  return host.isEmpty ? label : '$label · $host';
}

Color linkColor(LinkState st) => switch (st) {
      LinkState.connected => D.ok,
      LinkState.connecting => D.info,
      LinkState.offline => D.danger,
    };

/// Close-session flow shared by the "更多" menu.
Future<void> closeSessionFlow(BuildContext context, HermesStore store) async {
  final ok = await showDDialog<bool>(
      context,
      (c) => DDialog(
          title: '关闭此会话',
          kind: DNoticeKind.warning,
          body: '手机将退出该会话，对话已保存，可随时重新打开；正在运行的后台任务不受影响。',
          actions: [
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
            DBtn(
                label: '关闭',
                icon: tb.CircleX.new,
                kind: DBtnKind.danger,
                haptic: Hx.heavy,
                onPressed: () => Navigator.of(c).pop(true)),
          ]));
  if (ok == true) unawaited(store.closeSession());
}

/// "更多" menu: close only — renaming lives in the drawer's session list.
Future<void> showSessionMenu(BuildContext context, HermesStore store) async {
  final pick = await showDSheet<String>(context, (c) => _SessionMenuPanel());
  if (pick == null || !context.mounted) return;
  if (pick == 'close') await closeSessionFlow(context, store);
}

class _SessionMenuPanel extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    Widget row(IconCtor icon, String label, String value, Color tone) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(D.rMd),
            child: InkWell(
              borderRadius: BorderRadius.circular(D.rMd),
              onTap: () {
                H.fire(Hx.select);
                Navigator.of(context).pop(value);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: Row(children: [
                  ic(icon, size: 18, color: tone),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label, textDirection: dDirOf(label), style: txt(15, color: tone, weight: FontWeight.w500))),
                ]),
              ),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: DGlass(
          radius: 28,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
              ),
            ),
            row(tb.CircleX.new, '关闭此会话', 'close', D.danger),
          ]),
        ),
      ),
    );
  }
}

/// Sheet listing what this session produced: attachments, images in replies,
/// download links. Tapping a link opens it; tapping a file previews it.
Future<void> showArtifactsSheet(BuildContext context, HermesStore store) async {
  final arts = collectArtifacts(store.items);
  final picked = await showDSheet<SessionArtifact>(context, (c) => _ArtifactsPanel(artifacts: arts));
  if (picked == null || !context.mounted) return;
  if (picked.kind == 'link') {
    await openChatLink(context, picked.path);
    return;
  }
  await showDDialog<void>(
      context,
      (c) => Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: DGlass(
                radius: 28,
                panel: true,
                tint: G.panelTint,
                pad: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(
                      child: Text(picked.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: dDirOf(picked.name),
                          style: txt(16, weight: FontWeight.w700)),
                    ),
                    DIconBtn(icon: tb.X.new, size: 36, tooltip: '关闭', onPressed: () => Navigator.of(c).pop()),
                  ]),
                  const SizedBox(height: 10),
                  Flexible(child: SingleChildScrollView(child: MediaCard(path: picked.path))),
                ]),
              ),
            ),
          ));
}

class _ArtifactsPanel extends StatelessWidget {
  const _ArtifactsPanel({required this.artifacts});
  final List<SessionArtifact> artifacts;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: DGlass(
          height: h * 0.62,
          radius: 30,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(children: [
                ic(tb.Folder.new, size: 18, color: D.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('本会话产物',
                      textDirection: TextDirection.ltr, style: txt(17, weight: FontWeight.w700)),
                ),
                if (artifacts.isNotEmpty)
                  Text('${artifacts.length}', textDirection: TextDirection.ltr, style: txt(12.5, color: D.muted)),
              ]),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: artifacts.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text('还没有产物。回复里的图片、附件和下载链接会出现在这里。',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.center,
                            style: txt(13, color: D.muted, height: 1.6)),
                      ),
                    )
                  : ListView.separated(
                      itemCount: artifacts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (c, i) {
                        final a = artifacts[i];
                        final icon = switch (a.kind) {
                          'image' => tb.Photo.new,
                          'link' => tb.Link.new,
                          _ => tb.File.new,
                        };
                        return Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(D.rMd),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(D.rMd),
                            onTap: () {
                              H.fire(Hx.light);
                              Navigator.of(c).pop(a);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                              child: Row(children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: D.surfaceTop.withValues(alpha: 0.5),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Center(child: ic(icon, size: 17, color: D.accent)),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(a.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textDirection: dDirOf(a.name),
                                        style: txt(14, weight: FontWeight.w600)),
                                    Text(a.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textDirection: TextDirection.ltr,
                                        style: txt(11, color: D.muted)),
                                  ]),
                                ),
                                ic(tb.ChevronRight.new, size: 16, color: D.faint),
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

/// 38px rounded-square header button: a soft plate keeps the two actions
/// visible against busy transcript content without a heavy disc.
class _BarBtn extends StatelessWidget {
  const _BarBtn({required this.icon, required this.tooltip, required this.onPressed});
  final IconCtor icon;
  final String tooltip;
  final VoidCallback onPressed;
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
                  color: D.surfaceTop.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                    child: ic(icon, size: 18, color: D.muted)),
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
  bool _showJump = false; // floated "back to bottom" button, shown when scrolled up
  String? _sid;

  // In-session search.
  bool _findOpen = false;
  String _findQuery = '';
  final _findCtrl = TextEditingController();
  final _findFocus = FocusNode();
  List<ChatItem> _hits = const [];
  int _hitPos = -1;
  bool _findDeep = false; // also search tool output and thinking blocks
  List<String> _findRecents = const [];
  ChatItem? _lit; // the hit currently located, drawn with an accent frame
  final Map<ChatItem, GlobalKey> _itemKeys = {};
  List<ChatRow> _rows = const [];
  int _rowsSig = -1;

  @override
  void initState() {
    super.initState();
    _sc.addListener(_onScroll);
    findInSessionTick.addListener(_onFindRequest);
  }

  @override
  void dispose() {
    findInSessionTick.removeListener(_onFindRequest);
    _sc.removeListener(_onScroll);
    _sc.dispose();
    _findCtrl.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  void _onFindRequest() {
    if (!mounted || widget.store.sid == null) return;
    setState(() {
      _findOpen = true;
      _findQuery = '';
      _hits = const [];
      _hitPos = -1;
      _lit = null;
    });
    _findCtrl.clear();
    unawaited(loadFindRecents().then((r) {
      if (mounted && _findOpen) setState(() => _findRecents = r);
    }));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _closeFind() {
    FocusManager.instance.primaryFocus?.unfocus();
    final q = _findQuery.trim();
    if (q.isNotEmpty) {
      unawaited(pushFindRecent(q).then((r) {
        if (mounted) setState(() => _findRecents = r);
      }));
    }
    setState(() {
      _findOpen = false;
      _findQuery = '';
      _hits = const [];
      _hitPos = -1;
      _lit = null;
    });
    _findCtrl.clear();
  }

  void _toggleDeep() {
    setState(() => _findDeep = !_findDeep);
    _onFindChanged(_findQuery);
  }

  void _onFindChanged(String q) {
    final hits = chatSearchHits(widget.store.items, q, deep: _findDeep);
    setState(() {
      _findQuery = q;
      _hits = hits;
      _hitPos = hits.isEmpty ? -1 : 0;
      _lit = hits.isEmpty ? null : hits.first;
    });
    if (hits.isNotEmpty) unawaited(_jumpToItem(hits.first));
  }

  void _stepHit(int delta) {
    if (_hits.isEmpty) return;
    final n = _hits.length;
    final next = ((_hitPos < 0 ? 0 : _hitPos) + delta + n) % n;
    setState(() {
      _hitPos = next;
      _lit = _hits[next];
    });
    unawaited(_jumpToItem(_hits[next]));
  }

  GlobalKey _itemKey(ChatItem it) => _itemKeys.putIfAbsent(it, () => GlobalKey());

  /// Scrolls [target] into view. The list is lazy, so the target may not be
  /// built yet: estimate its offset by index, then calibrate against the rows
  /// that are actually laid out and retry until it is on screen.
  Future<void> _jumpToItem(ChatItem target) async {
    if (!_sc.hasClients) return;
    final rows = layoutChatRows(widget.store.items);
    final idx = rows.indexWhere((r) => r is ItemRow && identical(r.item, target));
    if (idx < 0) return;
    _stick = false;
    var est = _sc.position.maxScrollExtent * (idx / rows.length);
    for (var pass = 0; pass < 10; pass++) {
      if (!mounted || !_sc.hasClients) return;
      _sc.jumpTo(est.clamp(0.0, _sc.position.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_sc.hasClients) return;
      final ctx = _itemKeys[target]?.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(ctx, alignment: 0.22,
            duration: const Duration(milliseconds: 180), curve: D.ease);
        return;
      }
      int? loI, hiI;
      double? loY, hiY;
      for (var i = 0; i < rows.length; i++) {
        final r = rows[i];
        if (r is! ItemRow) continue;
        final c = _itemKeys[r.item]?.currentContext;
        if (c == null) continue;
        final box = c.findRenderObject();
        if (box is! RenderBox || !box.attached) continue;
        final y = box.localToGlobal(Offset.zero).dy;
        if (loI == null) {
          loI = i;
          loY = y;
        }
        hiI = i;
        hiY = y;
      }
      final max = _sc.position.maxScrollExtent;
      if (loI == null || hiI == null || hiI == loI || (hiY! - loY!).abs() < 1) {
        // Nothing useful to calibrate against: nudge a viewport in the right
        // direction and try again.
        est = (est + (idx >= (loI ?? 0) ? 700 : -700)).clamp(0.0, max);
        continue;
      }
      final perRow = (hiY - loY) / (hiI - loI);
      if (perRow < 4) {
        est = (est + 700).clamp(0.0, max);
        continue;
      }
      final delta = loY + (idx - loI) * perRow - 140.0;
      est = (_sc.position.pixels + delta).clamp(0.0, max);
    }
  }

  Widget _litWrap(ChatItem it, Widget child) {
    if (!identical(it, _lit)) return child;
    return Stack(children: [
      child,
      Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: D.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(D.rMd),
              border: Border.all(color: D.accent.withValues(alpha: 0.55)),
            ),
          ),
        ),
      ),
    ]);
  }

  void _onScroll() {
    if (!_sc.hasClients) return;
    final p = _sc.position;
    _stick = p.pixels >= p.maxScrollExtent - 80;
    final away = p.maxScrollExtent - p.pixels > 320;
    if (away != _showJump) setState(() => _showJump = away);
    // Reaching the top pulls in the page before the loaded transcript.
    if (p.pixels <= 24 && widget.store.hasMoreOlder && !widget.store.loadingOlder) {
      unawaited(widget.store.loadOlder());
    }
  }

  void _jumpToBottom() {
    if (!_sc.hasClients) return;
    _stick = true;
    _sc.animateTo(_sc.position.maxScrollExtent,
        duration: const Duration(milliseconds: 260), curve: D.ease);
  }

  /// The reply that can be regenerated: the first finished assistant message
  /// after the last user prompt, plus that prompt's text. Nothing while a
  /// turn is running or when the last prompt is still unanswered.
  (ChatItem?, String?) _regenContext(List<ChatRow> rows) {
    var ui = -1;
    for (var i = rows.length - 1; i >= 0; i--) {
      final r = rows[i];
      if (r is ItemRow && r.item.kind == 'user') {
        ui = i;
        break;
      }
    }
    if (ui < 0) return (null, null);
    final user = (rows[ui] as ItemRow).item;
    for (var i = ui + 1; i < rows.length; i++) {
      final r = rows[i];
      if (r is ItemRow && r.item.kind == 'assistant' && r.item.done) {
        return (r.item, user.text.trim());
      }
    }
    return (null, null);
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sc.hasClients) return;
      if (_sid != widget.store.sid) {
        _sid = widget.store.sid;
        _stick = true;
        _itemKeys.clear();
        if (_findOpen || _hits.isNotEmpty) {
          _findOpen = false;
          _findQuery = '';
          _hits = const [];
          _hitPos = -1;
          _lit = null;
          _findCtrl.clear();
          setState(() {});
        }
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
    if (store.opening) return Center(child: CircularProgressIndicator(color: kPrimary));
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
    // Layout depends only on kinds and timestamps, so streaming text edits
    // reuse the previous rows instead of rebuilding the whole list every delta.
    final sig = chatRowsSignature(store.items);
    if (sig != _rowsSig) {
      _rowsSig = sig;
      _rows = layoutChatRows(store.items);
    }
    final rows = _rows;
    final olderBar = (store.hasMoreOlder || store.loadingOlder || store.olderNotice != null) ? 1 : 0;
    final extra = store.running ? 1 : 0;
    final (regenItem, regenPrompt) = _regenContext(rows);
    final canRegen = !store.running && regenItem != null && regenPrompt != null && regenPrompt.isNotEmpty;
    return Stack(children: [
      ListView.builder(
        controller: _sc,
        padding: EdgeInsets.fromLTRB(16, 12 + insets.top, 16, 12 + insets.bottom),
        itemCount: olderBar + rows.length + extra,
        itemBuilder: (context, i) {
          if (olderBar == 1 && i == 0) return _OlderBar(store: store);
          if (extra == 1 && i == olderBar + rows.length) return RunningLine(store: store);
          final r = rows[i - olderBar];
          if (r is TimeRow) return TimeSep(ts: r.ts);
          if (r is StepGroupRow) {
            return EnterAnim(
              key: ObjectKey(r.steps.first),
              child: RepaintBoundary(
                  child: Padding(padding: const EdgeInsets.only(top: 4), child: StepGroup(group: r))),
            );
          }
          final it = (r as ItemRow).item;
          // Steps sit tight together; conversation turns get room to breathe.
          final older = (i - olderBar) > 0 ? rows[i - olderBar - 1] : null;
          final step = it.kind == 'tool' || it.kind == 'thinking';
          final prevStep = older is StepGroupRow ||
              (older is ItemRow && (older.item.kind == 'tool' || older.item.kind == 'thinking'));
          final gap = older == null || older is TimeRow
              ? 0.0
              : (step && prevStep ? 0.0 : (it.kind == 'user' ? 18.0 : 10.0));
          return EnterAnim(
            key: ObjectKey(it),
            child: RepaintBoundary(
              child: Padding(
                padding: EdgeInsets.only(top: gap),
                child: KeyedSubtree(
                  key: _itemKey(it),
                  child: _litWrap(
                    it,
                    MessageTile(
                      item: it,
                      onRegenerate: canRegen && identical(it, regenItem)
                          ? () => unawaited(store.send(regenPrompt))
                          : null,
                      onQuote: it.text.trim().isEmpty ? null : () => store.quoteIntoDraft(it.text),
                      onResend: it.kind == 'user' && it.text.trim().isNotEmpty && !store.running
                          ? () => unawaited(store.send(it.text))
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      // Floated "back to bottom" pill: only while the reader is scrolled away
      // from the tail; tapping resumes following the running turn.
      Positioned(
        right: 14,
        bottom: 14,
        child: IgnorePointer(
          ignoring: !_showJump,
          child: AnimatedOpacity(
            opacity: _showJump ? 1 : 0,
            duration: D.tOut,
            child: Tooltip(
              message: '回到底部',
              child: dGlassTap(
                onTap: _jumpToBottom,
                label: '回到底部',
                width: 42,
                height: 42,
                clip: const CircleBorder(),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: D.surfaceHi,
                    shape: BoxShape.circle,
                    border: Border.all(color: D.borderSoft),
                    boxShadow: D.soft,
                  ),
                  child: Center(child: ic(tb.ArrowDown.new, size: 18, color: D.fg)),
                ),
              ),
            ),
          ),
        ),
      ),
      if (_findOpen)
        ChatFindBar(
          controller: _findCtrl,
          focusNode: _findFocus,
          query: _findQuery,
          count: _hits.length,
          pos: _hitPos + 1,
          snippet: _hits.isEmpty ? '' : chatSnippet(_hits[_hitPos < 0 ? 0 : _hitPos].text, _findQuery),
          onChanged: _onFindChanged,
          onPrev: () => _stepHit(-1),
          onNext: () => _stepHit(1),
          onClose: _closeFind,
          top: insets.top,
          deep: _findDeep,
          onDeep: _toggleDeep,
          recents: _findRecents,
        ),
    ]);
  }
}

/// Centered time divider between turns.
class TimeSep extends StatelessWidget {
  const TimeSep({super.key, required this.ts});
  final DateTime ts;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Text(chatTimeLabel(ts, DateTime.now()),
              textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint, height: 1.2)),
        ),
      );
}

/// "14:05" today, "昨天 14:05" yesterday, "12月3日 14:05" otherwise.
String chatTimeLabel(DateTime t, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return hm;
  if (diff == 1) return '昨天 $hm';
  return '${t.month}月${t.day}日 $hm';
}

/// A folded run of consecutive tool / thinking steps: one line that says how
/// many steps the turn took (and how long), expanding into the rows themselves.
class StepGroup extends StatefulWidget {
  const StepGroup({super.key, required this.group});
  final StepGroupRow group;
  @override
  State<StepGroup> createState() => _StepGroupState();
}

class _StepGroupState extends State<StepGroup> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final n = g.steps.length;
    final live = !g.allDone;
    final secs = g.seconds;
    return DStepRow(
      icon: tb.ListCheck.new,
      tone: live ? D.accent : D.muted,
      label: live ? '正在处理 $n 个操作' : '已处理 $n 个操作',
      labelDirection: TextDirection.ltr,
      open: open,
      onTap: () => setState(() => open = !open),
      trailing: live
          ? DElapsed(from: g.steps.first.started)
          : (secs > 0
              ? Text(dSeconds(secs), textDirection: TextDirection.ltr, style: txt(11, color: D.muted))
              : null),
      body: Padding(
        padding: const EdgeInsets.only(left: 2, top: 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final s in g.steps) Padding(padding: const EdgeInsets.only(top: 2), child: MessageTile(item: s)),
        ]),
      ),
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
  const MessageTile({super.key, required this.item, this.onRegenerate, this.onQuote, this.onResend});
  final ChatItem item;

  /// Re-asks the prompt this reply answered; only wired for the latest reply.
  final VoidCallback? onRegenerate;

  /// Quotes this message into the composer draft.
  final VoidCallback? onQuote;

  /// Sends this user message again.
  final VoidCallback? onResend;
  @override
  State<MessageTile> createState() => _MessageTileState();
}

class _MessageTileState extends State<MessageTile> {
  bool open = false;
  int _vote = 0; // 1 = up, -1 = down, 0 = none (this device only)

  void _voteOn(int v) {
    HapticFeedback.selectionClick();
    setState(() => _vote = _vote == v ? 0 : v);
    _snack(_vote == 1 ? '已赞' : (_vote == -1 ? '已踩' : '已取消'));
  }

  void _snack(String t) => DFeedback.show(context, t);

  void _copy(String t) {
    unawaited(HapticFeedback.mediumImpact());
    Clipboard.setData(ClipboardData(text: t));
    _snack('已复制');
  }

  /// Compact icon action under a user bubble (copy / quote / resend).
  Widget _mini(IconCtor icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: InkResponse(
          onTap: () {
            H.fire(Hx.light);
            onTap();
          },
          radius: 18,
          child: Padding(padding: const EdgeInsets.all(6), child: ic(icon, size: 14, color: D.faint)),
        ),
      );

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
              if (it.text.isNotEmpty || widget.onQuote != null || widget.onResend != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2, top: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (it.text.isNotEmpty) _mini(tb.Copy.new, '复制整条', () => _copy(it.text)),
                    if (widget.onQuote != null) _mini(tb.Quote.new, '引用回复', widget.onQuote!),
                    if (widget.onResend != null) _mini(tb.Send.new, '重新发送', widget.onResend!),
                  ]),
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
                gptThemeData: mdThemeData(),
                child: GptMarkdown(
                  linkifyBareUrls(body),
                  textDirection: _dirOf(body),
                  style: txt(15, height: 1.7),
                  useDollarSignsForLatex: true,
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
                DAction(tb.Download.new,
                    u.pathSegments.isNotEmpty ? u.pathSegments.last : '下载安装包',
                    () => openChatLink(context, u.toString())),
              if (widget.onQuote != null) DAction(tb.Quote.new, '引用', widget.onQuote!),
              DAction(tb.Copy.new, '复制', () => _copy(body)),
              if (widget.onRegenerate != null) DAction(tb.Refresh.new, '重新生成', widget.onRegenerate!),
              DAction(_vote == 1 ? tb.ThumbUpFilled.new : tb.ThumbUp.new, _vote == 1 ? '已赞' : '赞',
                  () => _voteOn(1), active: _vote == 1),
              DAction(_vote == -1 ? tb.ThumbDownFilled.new : tb.ThumbDown.new, _vote == -1 ? '已踩' : '踩',
                  () => _voteOn(-1), active: _vote == -1),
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
                    RepaintBoundary(child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: D.accent))),
                  ]),
          ),
          body: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectableText(it.detail,
                style: txt(11.5, color: D.muted, height: 1.5).copyWith(fontFamily: 'monospace')),
          ),
        );
      case 'notice':
        // Neutral system notice (e.g. "Background Process Finished: ...").
        // Only a notice whose text reports a failure gets the alert treatment.
        final failed = RegExp(r'fail|error|失败|异常|exit code [1-9]|退出码 [1-9]', caseSensitive: false).hasMatch(it.text);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: failed ? D.danger.withValues(alpha: 0.08) : D.surfaceHi.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(D.rMd),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: ic(failed ? tb.AlertCircle.new : tb.InfoCircle.new, size: 15, color: failed ? D.danger : D.muted),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: SelectableText(it.text,
                  textDirection: _dirOf(it.text), style: txt(12.5, color: failed ? D.fg : D.muted, height: 1.5)),
            ),
          ]),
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
/// Built per call: colours resolve from [D], so it must be rebuilt whenever
/// the light/dark switch flips.
GptMarkdownThemeData mdThemeData() => GptMarkdownThemeData(
  brightness: themeLight.value ? Brightness.light : Brightness.dark,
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
  // `$...$` inline and `$$...$$` display formulas are rendered by the LaTeX
  // engine instead of being shown as source; wide display formulas scroll
  // sideways rather than overflowing the bubble.
  styleSheet: GptMarkdownStyleSheet(
    latex: LatexStyle(
      textStyle: txt(15.5, height: 1.5),
      padding: const EdgeInsets.symmetric(vertical: 4),
      scrollBlockHorizontally: true,
    ),
    // Table header: the default surfaceContainerHighest is a pale grey that
    // washes out against the light text, so use the theme's raised surface
    // with an explicit bold foreground.
    table: TableStyle(
      headerBackground: D.surfaceHi,
      headerTextStyle: txt(13.5, weight: FontWeight.w700),
      borderColor: D.borderSoft,
      borderWidth: 1,
      borderRadius: const Radius.circular(8),
      cellPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    ),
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
      body: themeLight.value ? D.accentWash : const Color(0xFF2A1E1A), // warm accent-tinted panel: needs attention
      child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            ic(isApproval ? tb.ShieldCheck.new : tb.HelpCircle.new, size: 16, color: kFg),
            const SizedBox(width: 8),
            Text(isApproval ? '需要权限才能运行' : '来自 Hermes 的问题', textDirection: dDirOf(isApproval ? '需要权限才能运行' : '来自 Hermes 的问题'),
                style: TextStyle(fontWeight: FontWeight.w600, color: kFg)),
          ]),
          const SizedBox(height: 8),
          if (isApproval) ...[
            if ('${p.params['description'] ?? ''}'.isNotEmpty)
              Text('${p.params['description']}', textDirection: dDirOf('${p.params['description']}'), style: TextStyle(color: kMfg, fontSize: 12)),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 120),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: kBg.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                child: Text('${p.params['command'] ?? ''}',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: kFg, fontSize: 12, fontFamily: 'monospace')),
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
            Text('${p.params['question'] ?? _firstQuestion(p.params)}', textDirection: dDirOf('${p.params['question'] ?? _firstQuestion(p.params)}'), style: TextStyle(color: kFg, height: 1.5)),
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
                    decoration: InputDecoration(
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




/// Dialog for adding a hand-entered model (provider + model name) to the
/// picker. Stored on this device only; the gateway never sees it, so it also
/// covers models the server's picker cache has not picked up yet.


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
      return Container(width: 9, height: 9, decoration: BoxDecoration(color: kMfg, shape: BoxShape.circle));
    }
    // Own layer: the breathing dot repaints alone, never the glass around it.
    return RepaintBoundary(
      child: FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(c),
        child: Container(width: 9, height: 9, decoration: BoxDecoration(color: kOk, shape: BoxShape.circle)),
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

/// Inline player for a markdown image that points at a video file
/// (`![alt](https://.../x.mp4)`). The markdown widget renders any image as a
/// bitmap, so a video URL shows as a broken placeholder; this plays it
/// instead. Tap the frame to start, tap again to pause; the bar below scrubs
/// and shows the time, and the link button opens the same URL in the system
/// browser.


String _fmtTime(Duration d) {
  final s = d.inSeconds;
  return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

/// An inline markdown image: resolves any source (server path, network URL,
/// base64 data image) to bytes and shows it, with a download entry — tap
/// the picture to view it full-screen, tap the download button to save it
/// to the gallery.


/// Full-screen image viewer: pinch to zoom, save to the gallery, close.


/// A video whose file lives on the server's disk: download it to the phone
/// first, then play the local copy.


/// A file the agent sent (`MEDIA:<path>`): tap to download and open it,
/// images preview inline once fetched.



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


/// Add or edit one gateway. Saving verifies login + WS ticket first, then hands
/// the ready [HermesApi] back; deleting returns the string `deleted`.


/// Header row above the loaded transcript: the REST page is the latest slice
/// only, so a session with older history offers 加载更早消息 (and reports a
/// failed page). Tapping loads the page before; reaching the top does too.
class _OlderBar extends StatelessWidget {
  const _OlderBar({required this.store});
  final HermesStore store;

  @override
  Widget build(BuildContext context) {
    final notice = store.olderNotice;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(children: [
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(notice, textAlign: TextAlign.center, textDirection: dDirOf(notice), style: txt(12, color: D.danger)),
          ),
        if (store.loadingOlder)
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        else if (store.hasMoreOlder)
          TextButton(
            key: const ValueKey('load-older'),
            onPressed: () => unawaited(store.loadOlder()),
            style: TextButton.styleFrom(minimumSize: const Size(120, 32), padding: const EdgeInsets.symmetric(horizontal: 12)),
            child: Text('加载更早消息', style: txt(12.5, color: D.muted)),
          ),
      ]),
    );
  }
}
