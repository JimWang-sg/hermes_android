import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Local "agent finished" notifications, only while the app is backgrounded.
class Notify with WidgetsBindingObserver {
  Notify._();
  static final Notify i = Notify._();

  final _p = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool background = false;

  /// Row id of the session whose notification was tapped; the home screen opens it.
  final ValueNotifier<String?> tapped = ValueNotifier(null);

  static const _done = AndroidNotificationDetails(
    'agent_done',
    '任务完成',
    channelDescription: '当应用在后台时,任务完成会提醒你',
    importance: Importance.high,
    priority: Priority.high,
    color: Color(0xFFD97757),
    enableVibration: true,
    styleInformation: BigTextStyleInformation(''),
  );
  static const _ask = AndroidNotificationDetails(
    'agent_ask',
    '审批请求',
    channelDescription: '当助手需要你批准或回答时提醒你',
    importance: Importance.max,
    priority: Priority.max,
    color: Color(0xFFD97757),
    enableVibration: true,
  );

  static const _upd = AndroidNotificationDetails(
    'app_update',
    '应用更新',
    channelDescription: '新版本安装包下载完成后提醒你安装',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    color: Color(0xFFD97757),
  );

  /// 自动推送：安装包已下好，点通知直接拉起系统安装器。
  Future<void> updateReady({required String version, required String path}) async {
    if (!_ready) return;
    await _p.show(
      0x5555,
      'Hermes 新版本 $version 已下载',
      '点按此处安装',
      const NotificationDetails(android: _upd),
      payload: 'update:$path',
    );
  }

  Future<void> init() async {
    if (_ready) return;
    WidgetsBinding.instance.addObserver(this);
    await _p.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('ic_notification')),
      onDidReceiveNotificationResponse: (r) => tapped.value = r.payload,
    );
    final launch = await _p.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) tapped.value = launch!.notificationResponse?.payload;
    await _p
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    _ready = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    background = state != AppLifecycleState.resumed;
    // Do not cancelAll: it also removes the native foreground-service entry.
    // Completion notifications auto-cancel when tapped.
  }

  Future<void> done({required String title, required String body, String? session, bool failed = false}) async {
    if (!_ready || !background) return;
    final text = body.replaceAll(RegExp(r'MEDIA:\S+'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final short = text.length > 180 ? '${text.substring(0, 180)}...' : text;
    await _p.show(
      (session ?? 'x').hashCode & 0x7fffffff,
      failed ? 'Hermes 已停止: $title' : 'Hermes 已完成: $title',
      short.isEmpty ? '任务已完成' : short,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _done.channelId,
          _done.channelName,
          channelDescription: _done.channelDescription,
          importance: _done.importance,
          priority: _done.priority,
          color: _done.color,
          styleInformation: BigTextStyleInformation(short.isEmpty ? '任务已完成' : short),
        ),
      ),
      payload: session,
    );
  }

  Future<void> ask({required String title, required String body, String? session}) async {
    if (!_ready || !background) return;
    await _p.show(
      ((session ?? 'x').hashCode + 1) & 0x7fffffff,
      'Hermes 等待您的确认: $title',
      body,
      const NotificationDetails(android: _ask),
      payload: session,
    );
  }
}
