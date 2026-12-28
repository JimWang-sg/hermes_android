import 'dart:async';
import 'log.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'connections.dart';

class AuthError implements Exception {
  AuthError(this.message);
  final String message;
  @override
  String toString() => message;
}

class RpcError implements Exception {
  RpcError(this.code, this.message, [this.data]);
  final int code;
  final String message;

  /// Machine-readable error payload (``error.data``), e.g. ``{'reason': 'SESSION_NOT_OWNED'}``.
  final Object? data;

  /// ``error.data.reason`` when the server sent a structured refusal.
  String? get reason {
    final d = data;
    return d is Map && d['reason'] is String ? d['reason'] as String : null;
  }

  @override
  String toString() => message;
}

/// HTTP side of `hermes serve`: password login, WS tickets, transcription.
class HermesApi {
  HermesApi(this.baseUrl, this.user, this.pass, [this.cookie = '']);

  String baseUrl;
  String user;
  String pass;
  String cookie;

  /// Id of the saved gateway this session belongs to (see [Connections]).
  String? connId;

  /// Display name to store for this gateway when [save] runs (null keeps the
  /// existing name, or falls back to the host for a brand-new gateway).
  String? connName;

  static const _store = FlutterSecureStorage();
  static const _timeout = Duration(seconds: 20);

  static Future<HermesApi?> load() async {
    final url = await _store.read(key: 'url');
    final user = await _store.read(key: 'user');
    final pass = await _store.read(key: 'pass');
    if (url == null || user == null || pass == null) return null;
    final a = HermesApi(url, user, pass, await _store.read(key: 'cookie') ?? '');
    try {
      final adopted = await Connections.instance.adoptLegacy();
      a.connId = adopted?.id ?? (await Connections.instance.active())?.id;
    } catch (e) { AppLog.i.write('api.restore', e); }
    return a;
  }

  Future<void> save() async {
    await _store.write(key: 'url', value: baseUrl);
    await _store.write(key: 'user', value: user);
    await _store.write(key: 'pass', value: pass);
    await _store.write(key: 'cookie', value: cookie);
    try {
      final s = Connections.instance;
      final prior = connId == null
          ? null
          : (await s.list()).where((c) => c.id == connId).firstOrNull;
      final c = Conn(
        id: connId ?? Connections.newId(),
        name: Connections.nameFor(wanted: connName, prior: prior?.name, url: baseUrl),
        url: baseUrl,
        user: user,
        pass: pass,
      );
      await s.upsert(c);
      await s.setActive(c.id);
      connId = c.id;
    } catch (e) { AppLog.i.write('api.persist', e); }
  }

  /// End this gateway's session: forget the login cookie, keep the saved
  /// gateways themselves.
  Future<void> logout() async {
    cookie = '';
    try {
      await _store.delete(key: 'cookie');
    } catch (e) { AppLog.i.write('api.logout', e); }
  }

  static Future<void> clear() => _store.deleteAll();

  static Future<bool> biometricEnabled() async => (await _store.read(key: 'bio')) == '1';
  static Future<void> setBiometric(bool on) => _store.write(key: 'bio', value: on ? '1' : '0');

  Map<String, String> get _headers => {'Cookie': cookie, 'Content-Type': 'application/json'};

  Future<void> login() async {
    final http.Response r;
    try {
      r = await http
          .post(
            Uri.parse('$baseUrl/auth/password-login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'provider': 'basic', 'username': user, 'password': pass}),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw AuthError('连接服务器超时，请确认手机上的 Tailscale 正在运行。');
    } on SocketException {
      throw AuthError('无法连接服务器。请检查地址和 Tailscale 是否运行。');
    }
    if (r.statusCode == 401) throw AuthError('用户名或密码错误。');
    if (r.statusCode == 429) throw AuthError('尝试次数过多，请稍等一分钟再试。');
    if (r.statusCode != 200) throw AuthError('登录失败（代码 ${r.statusCode}）。');
    final raw = r.headers['set-cookie'] ?? '';
    final re = RegExp(r'(hermes_session_\w+)=("[^"]*"|[^;,\s]*)');
    cookie = re.allMatches(raw).map((m) => '${m[1]}=${m[2]}').join('; ');
    if (cookie.isEmpty) throw AuthError('服务器没有返回登录会话。');
    try {
      await _store.write(key: 'cookie', value: cookie);
    } catch (_) {
      // Secure storage unavailable (widget tests): the in-memory cookie works.
    }
  }

  Future<http.Response> _postAuthed(String path, Object body) async {
    var r = await http.post(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body)).timeout(_timeout);
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await http.post(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body)).timeout(_timeout);
    }
    return r;
  }

  /// Fetch a file from the gateway host by absolute path (what `MEDIA:` points at).
  Future<List<int>> download(String path) async {
    Future<http.Response> get() => http
        .get(Uri.parse('$baseUrl/api/fs/download').replace(queryParameters: {'path': path}), headers: _headers)
        .timeout(const Duration(seconds: 120));
    var r = await get();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await get();
    }
    if (r.statusCode == 404) throw '服务器上找不到文件';
    if (r.statusCode == 413) throw '文件超过大小限制';
    if (r.statusCode != 200) throw '下载失败（代码 ${r.statusCode}）';
    return r.bodyBytes;
  }

  /// List a directory on the gateway host (`/api/fs/list`): entries carry
  /// absolute `path`, `name` and `isDirectory`.
  Future<List<Map<String, dynamic>>> fsList(String path) async {
    final j = await getJsonAuthed('/api/fs/list?path=${Uri.encodeQueryComponent(path)}');
    return [for (final e in (j['entries'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
  }

  /// Size and mtime of one host file (`/api/fs/stat`).
  Future<Map<String, dynamic>> fsStat(String path) =>
      getJsonAuthed('/api/fs/stat?path=${Uri.encodeQueryComponent(path)}');

  /// Text preview of a host file (`/api/fs/read-text`); the server truncates.
  Future<Map<String, dynamic>> fsReadText(String path) =>
      getJsonAuthed('/api/fs/read-text?path=${Uri.encodeQueryComponent(path)}');

  String _fsErr(http.Response r, String what) {
    var detail = '';
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map) detail = (j['detail'] ?? j['error'] ?? '').toString();
    } catch (_) {}
    if (r.statusCode == 413) return '文件超过大小限制';
    return detail.isEmpty ? '$what（代码 ${r.statusCode}）' : '$what：$detail';
  }

  /// Rename a host file or directory in place; returns the new path.
  Future<String> fsRename(String path, String name) async {
    final r = await _postAuthed('/api/fs/rename', {'path': path, 'name': name});
    if (r.statusCode != 200) throw _fsErr(r, '重命名失败');
    return ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['path'] ?? '').toString();
  }

  /// Create a directory on the host.
  Future<void> fsMkdir(String path) async {
    final r = await _postAuthed('/api/files/mkdir', {'path': path});
    if (r.statusCode != 200) throw _fsErr(r, '新建文件夹失败');
  }

  /// Delete a host file, or a directory when [recursive].
  Future<void> fsDelete(String path, {bool recursive = false}) async {
    Future<http.Response> del() => http
        .delete(Uri.parse('$baseUrl/api/files'), headers: _headers, body: jsonEncode({'path': path, 'recursive': recursive}))
        .timeout(_timeout);
    var r = await del();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await del();
    }
    if (r.statusCode != 200) throw _fsErr(r, '删除失败');
  }

  /// Multipart part headers are latin1 and strict HTTP parsers reject non-ASCII
  /// bytes there, so the part carries an ASCII-only name; the original name
  /// travels as a UTF-8 form field or the `file.attach` `name` param.
  static String _asciiName(String name) {
    final base = name.split('/').last.split('\\').last.replaceAll(RegExp(r'[^\x20-\x7e]+'), '_').trim();
    return base.isEmpty || base == '_' ? 'attachment' : base;
  }

  /// One multipart/form-data upload whose body streams from [open], so a large
  /// file never sits in memory as one base64 string. [open] is called once per
  /// attempt (a 401 re-login resends a fresh stream); [onProgress] receives
  /// cumulative bytes handed to the socket, throttled to ~10 Hz.
  Future<http.Response> _uploadAuthed(
    String path, {
    required String filename,
    required int length,
    required Stream<List<int>> Function() open,
    Map<String, String> fields = const {},
    void Function(int sent, int total)? onProgress,
    Duration timeout = const Duration(hours: 2),
  }) async {
    Future<http.Response> attempt() async {
      var sent = 0;
      var lastTick = 0;
      final counted = open().transform(StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (data, sink) {
          sent += data.length;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (onProgress != null && (now - lastTick >= 100 || sent >= length)) {
            lastTick = now;
            onProgress(sent, length);
          }
          sink.add(data);
        },
      ));
      final req = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
        ..headers['Cookie'] = cookie
        ..fields.addAll(fields)
        ..files.add(http.MultipartFile('file', http.ByteStream(counted), length, filename: _asciiName(filename)));
      final client = http.Client();
      try {
        final resp = await client.send(req).timeout(timeout);
        return await http.Response.fromStream(resp).timeout(timeout);
      } finally {
        client.close();
      }
    }

    var r = await attempt();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await attempt();
    }
    return r;
  }

  /// Stage a chat attachment over HTTP (`POST /api/chat/file-upload`): the body
  /// streams from [open], and the returned `staged_upload` receipt is what the
  /// `file.attach` RPC redeems — no base64 frame over the WebSocket.
  Future<Map<String, dynamic>> chatFileUpload({
    required Stream<List<int>> Function() open,
    required int length,
    required String filename,
    String? profile,
    void Function(int sent, int total)? onProgress,
  }) async {
    final r = await _uploadAuthed('/api/chat/file-upload',
        filename: filename,
        length: length,
        open: open,
        fields: {if (profile != null && profile.isNotEmpty) 'profile': profile},
        onProgress: onProgress);
    if (r.statusCode != 200) throw _fsErr(r, '上传失败');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || j['path'] == null) throw _fsErr(r, '上传失败');
    return Map<String, dynamic>.from(j);
  }

  /// Write bytes to a host path (multipart stream route, no base64 copy).
  Future<void> fsUpload(String path, List<int> bytes, {String mime = 'application/octet-stream', bool overwrite = false}) =>
      fsUploadStream(path,
          open: () => Stream<List<int>>.value(bytes),
          length: bytes.length,
          filename: path.split('/').last,
          overwrite: overwrite);

  /// Write a stream to a host path over the multipart route
  /// (`POST /api/files/upload-stream`): constant memory on both ends, with
  /// progress. [open] is called once per attempt.
  Future<void> fsUploadStream(
    String path, {
    required Stream<List<int>> Function() open,
    required int length,
    required String filename,
    bool overwrite = false,
    void Function(int sent, int total)? onProgress,
  }) async {
    final r = await _uploadAuthed('/api/files/upload-stream',
        filename: filename,
        length: length,
        open: open,
        fields: {'path': path, 'overwrite': overwrite ? 'true' : 'false'},
        onProgress: onProgress);
    if (r.statusCode != 200) throw _fsErr(r, '上传失败');
  }

  /// The gateway's default working directory (`/api/fs/default-cwd`).
  Future<String> fsDefaultCwd() async =>
      ((await getJsonAuthed('/api/fs/default-cwd'))['cwd'] ?? '').toString();

  /// The latest page of a stored session's transcript (chronological). This is
  /// the transcript source the desktop uses too: `session.resume` with the
  /// full history serialises every message of the whole compression lineage
  /// (megabytes on a long session) and blocks the switch for seconds.
  Future<List<Map<String, dynamic>>> sessionMessages(String storedId, {int limit = 300, String? profile}) async =>
      (await sessionMessagesPage(storedId, limit: limit, profile: profile)).rows;

  /// One page of the transcript: [rows] chronological, and when [hasMore] the
  /// [nextCursor] pages further back (`before:` on the next call).
  Future<({List<Map<String, dynamic>> rows, bool hasMore, String? nextCursor})> sessionMessagesPage(
      String storedId,
      {int limit = 300,
      String? profile,
      String? before}) async {
    Future<http.Response> get() => http
        .get(
            Uri.parse('$baseUrl/api/sessions/${Uri.encodeComponent(storedId)}/messages').replace(queryParameters: {
              'limit': '$limit',
              'order': 'latest',
              // Include compacted-away history: without it the server only
              // returns the rows still active after the last compaction, so a
              // long session appears to start mid-way with no older pages.
              'include_compacted': 'true',
              if (profile != null && profile.isNotEmpty) 'profile': profile,
              if (before != null && before.isNotEmpty) 'before_cursor': before,
            }),
            headers: _headers)
        .timeout(const Duration(seconds: 30));
    var r = await get();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await get();
    }
    if (r.statusCode != 200) throw '无法加载对话（代码 ${r.statusCode}）';
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    final page = body['pagination'];
    final more = page is Map && page['has_more'] == true;
    return (
      rows: [for (final m in (body['messages'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)],
      hasMore: more,
      nextCursor: more ? page['next_cursor'] as String? : null,
    );
  }

  /// Session search over message content (`/api/sessions/search`, FTS5) plus
  /// title and id hits. Each hit carries `session_id`, `title`, `source`,
  /// `snippet`, `role`, `last_active`/`session_started` and `message_count`.
  Future<List<Map<String, dynamic>>> searchSessions(String q, {int limit = 30, String? profile}) async {
    Future<http.Response> get() => http
        .get(
            Uri.parse('$baseUrl/api/sessions/search').replace(queryParameters: {
              'q': q,
              'limit': '$limit',
              if (profile != null && profile.isNotEmpty) 'profile': profile,
            }),
            headers: _headers)
        .timeout(const Duration(seconds: 30));
    var r = await get();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await get();
    }
    if (r.statusCode != 200) throw '搜索失败（代码 ${r.statusCode}）';
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    return [for (final m in (body['results'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
  }

  Future<String> ticket() async {
    final r = await _postAuthed('/api/auth/ws-ticket', {});
    if (r.statusCode != 200) throw AuthError('无法获取连接凭证（${r.statusCode}）。');
    return jsonDecode(r.body)['ticket'] as String;
  }

  Future<http.Response> _patchAuthed(String path, Object body) async {
    var r = await http.patch(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body)).timeout(_timeout);
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await http.patch(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body)).timeout(_timeout);
    }
    return r;
  }

  /// The stored fence a session mutation must present (`mutation-snapshot`,
  /// what the desktop sidebar reads before PATCH/DELETE).
  Future<Map<String, dynamic>> mutationSnapshot(String id) async {
    Future<http.Response> get() => http
        .get(Uri.parse('$baseUrl/api/sessions/${Uri.encodeComponent(id)}/mutation-snapshot'), headers: _headers)
        .timeout(_timeout);
    var r = await get();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await get();
    }
    if (r.statusCode != 200) throw '无法读取会话状态（代码 ${r.statusCode}）';
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }

  /// Authenticated GET returning a decoded JSON object, with one re-login
  /// retry. Used for server-authoritative catalogs (e.g. /api/model/options).
  Future<Map<String, dynamic>> getJsonAuthed(String path) async {
    Future<http.Response> get() => http
        .get(Uri.parse('$baseUrl$path'), headers: _headers)
        .timeout(_timeout);
    var r = await get();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await get();
    }
    if (r.statusCode != 200) throw '请求失败（代码 ${r.statusCode}）';
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }

  /// Rename / archive / pin a stored session: the desktop sidebar's PATCH,
  /// one authoritative revision + receipt for all the sidebar flags.
  Future<void> mutateSessionRest(String id,
      {required String requestId, required int expectedRevision, int? expectedGeneration,
      String? title, bool? archived, bool? pinned, bool? hidden, bool? unread}) async {
    final body = <String, dynamic>{
      'request_id': requestId,
      'expected_revision': expectedRevision,
      'expected_generation': ?expectedGeneration,
      'title': ?title,
      'archived': ?archived,
      'pinned': ?pinned,
      'hidden': ?hidden,
      'unread': ?unread,
    };
    final r = await _patchAuthed('/api/sessions/${Uri.encodeComponent(id)}', body);
    if (r.statusCode != 200) {
      throw '会话操作被拒绝（${r.statusCode} ${_mutationDetail(r)}）';
    }
  }

  /// Delete a stored session: the desktop's DELETE with the mutation fence as
  /// query parameters. Already-absent rows answer 200 idempotently.
  Future<void> deleteSessionRest(String id,
      {required String requestId, required int expectedRevision, int? expectedGeneration}) async {
    Future<http.Response> del() => http
        .delete(
            Uri.parse('$baseUrl/api/sessions/${Uri.encodeComponent(id)}').replace(queryParameters: {
              'request_id': requestId,
              'expected_revision': '$expectedRevision',
              if (expectedGeneration != null) 'expected_generation': '$expectedGeneration',
            }),
            headers: _headers)
        .timeout(_timeout);
    var r = await del();
    if (r.statusCode == 401 || r.statusCode == 403) {
      await login();
      r = await del();
    }
    if (r.statusCode != 200) {
      throw '删除被拒绝（${r.statusCode} ${_mutationDetail(r)}）';
    }
  }

  String _mutationDetail(http.Response r) {
    try {
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      return body is Map ? '${body['detail']}' : '';
    } catch (_) {
      return '';
    }
  }

  Future<String> transcribe(List<int> bytes, String mime) async {
    final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
    final r = await _postAuthed('/api/audio/transcribe', {
      'data_url': dataUrl,
      'mime_type': mime,
    }).timeout(const Duration(seconds: 90));
    if (r.statusCode != 200) throw Exception('语音转写失败（${r.statusCode}）');
    return (jsonDecode(utf8.decode(r.bodyBytes))['transcript'] as String? ?? '').trim();
  }
}

enum LinkState { connecting, connected, offline }

/// JSON-RPC over `/api/ws` — the same wire Hermes Desktop speaks.
class Gateway extends ChangeNotifier {
  Gateway(this.api);

  final HermesApi api;
  WebSocket? _ws;
  int _n = 0;
  final _pending = <String, Completer<dynamic>>{};
  final _pendingTimers = <String, Timer>{};
  final events = StreamController<Map<String, dynamic>>.broadcast();
  final requests = StreamController<Map<String, dynamic>>.broadcast();
  LinkState state = LinkState.offline;
  String? lastError;
  bool _closed = false;
  bool _disposed = false;
  int _retry = 0;
  final _random = Random();
  Timer? _retryTimer;
  bool _everConnected = false;
  Completer<void>? _connecting;
  Timer? _connectTimer;

  int _generation = 0;
  Future<void>? _healthCheck;
  bool _heartbeat = false;

  bool _current(int generation) => !_closed && generation == _generation;

  Future<void> connect() {
    if (_closed || state == LinkState.connected) return Future.value();
    if (_connecting != null) return _connecting!.future;
    _retryTimer?.cancel();
    _retryTimer = null;
    // Install the flight before notifying listeners (which may call connect).
    final done = Completer<void>();
    _connecting = done;
    final generation = ++_generation;
    state = LinkState.connecting;
    _connectTimer = Timer(const Duration(seconds: 15), () => _onDone(generation));
    notifyListeners();
    if (_current(generation)) unawaited(_open(generation));
    return done.future;
  }

  Future<void> _open(int generation) async {
    try {
      final ticket = await api.ticket();
      if (!_current(generation)) return;
      final url = Uri.parse('${api.baseUrl.replaceFirst(RegExp('^http'), 'ws')}/api/ws')
          .replace(queryParameters: {'ticket': ticket});
      final ws = await WebSocket.connect(url.toString());
      // A timed-out/closed attempt still owns its late socket, never the new one.
      if (!_current(generation)) {
        _retireSocket(ws);
        return;
      }
      ws.pingInterval = const Duration(seconds: 20);
      _ws = ws;
      _connectTimer?.cancel();
      _connectTimer = Timer(const Duration(seconds: 15), () => _onDone(generation));
      ws.listen(
        (raw) {
          if (_current(generation) && identical(ws, _ws)) _onMessage(raw);
        },
        onDone: () => _onDone(generation),
        onError: (_) => _onDone(generation),
      );
    } catch (_) {
      // Network exceptions may include the ticket URL; never publish them.
      _onDone(generation);
    }
  }

  void _retireSocket(WebSocket ws) {
    ws.pingInterval = null;
    // Keep the guarded reader draining until onDone: cancelling it first stops
    // dart:io processing the close acknowledgement and leaks its close timer.
    unawaited(ws.close().then<void>((_) {}, onError: (Object error, StackTrace stack) {}));
  }

  void _finishConnect() {
    _connectTimer?.cancel();
    _connectTimer = null;
    final done = _connecting;
    _connecting = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  void _markReady() {
    if (state != LinkState.connecting) return;
    _finishConnect();
    _retry = 0;
    lastError = null;
    state = LinkState.connected;
    call('client.capabilities', {'server_requests': true}).catchError((_) => null);
    final reconnected = _everConnected;
    _everConnected = true;
    notifyListeners();
    if (!_closed && reconnected) events.add({'type': 'client.reconnected', 'session_id': '', 'payload': {}});
  }

  void _scheduleRetry() {
    if (_closed || state != LinkState.offline) return;
    _retryTimer?.cancel();
    final cap = [1000, 2000, 4000, 8000, 10000][_retry.clamp(0, 4)];
    _retry = (_retry + 1).clamp(0, 4);
    // Equal jitter: never spin, never leave a resumed device offline for 30s.
    final delay = Duration(milliseconds: cap ~/ 2 + _random.nextInt(cap ~/ 2 + 1));
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(connect());
    });
  }

  void retryNow() {
    _retry = 0;
    unawaited(connect());
  }

  /// Call on AppLifecycleState.resumed. Coalesces checks, bypasses retry backoff,
  /// and replaces a half-open socket without replaying any application RPC.
  /// Completion means the attempt settled; inspect [state] for its outcome.
  Future<void> ensureHealthy({Duration timeout = const Duration(seconds: 4)}) {
    if (_closed) return Future.value();
    if (_healthCheck != null) return _healthCheck!;
    return _healthCheck = _checkHealth(timeout).whenComplete(() => _healthCheck = null);
  }

  Future<void> _checkHealth(Duration timeout) async {
    if (state != LinkState.connected) {
      _retry = 0;
      await connect();
      return;
    }
    final generation = _generation;
    try {
      await call(_heartbeat ? 'gateway.ping' : 'ping', {}, timeout);
    } catch (_) {
      if (_closed) return;
      // A delayed probe failure belongs only to the socket it probed.
      if (_current(generation)) _onDone(generation);
      _retry = 0;
      await connect();
    }
  }

  void _onDone(int generation) {
    if (!_current(generation)) return;
    ++_generation;
    final ws = _ws;
    _ws = null;
    if (ws != null) _retireSocket(ws);
    _finishConnect();
    _rejectPending();
    lastError = '无法连接服务器，请检查网络和 Tailscale 是否运行。';
    if (state != LinkState.offline) {
      state = LinkState.offline;
      notifyListeners();
    }
    _scheduleRetry();
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final msg = decoded;
    final id = msg['id'];
    final method = msg['method'];
    if (method == null && id != null) {
      final error = msg['error'];
      if (error != null && (error is! Map || (error['code'] != null && error['code'] is! num))) return;
      final c = _pending.remove(id.toString());
      if (c == null) return;
      _pendingTimers.remove(id.toString())?.cancel();
      if (error is Map) {
        c.completeError(RpcError(
            (error['code'] as num?)?.toInt() ?? 0, '${error['message'] ?? 'Error'}', error['data']));
      } else {
        c.complete(msg['result']);
      }
      return;
    }
    if (method == 'event') {
      final p = msg['params'];
      if (p is! Map<String, dynamic>) return;
      if (p['type'] == 'gateway.ready') {
        final payload = p['payload'];
        _heartbeat = payload is Map && payload['heartbeat'] == true;
        _markReady();
      }
      if (!_closed) events.add(p);
      return;
    }
    if (method != null && id != null) requests.add(msg);
  }

  Future<dynamic> call(String method, [Map<String, dynamic> params = const {}, Duration? timeout]) {
    final ws = _ws;
    if (_closed || state != LinkState.connected || ws == null) {
      return Future.error(RpcError(-1, '未连接到服务器'));
    }
    final id = 'm${++_n}';
    final String frame;
    try {
      frame = jsonEncode({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});
    } catch (_) {
      return Future.error(RpcError(-3, '无法编码请求'));
    }
    try {
      ws.add(frame);
    } catch (_) {
      if (identical(ws, _ws)) _onDone(_generation);
      return Future.error(RpcError(-1, '连接已断开'));
    }
    final c = Completer<dynamic>();
    _pending[id] = c;
    _pendingTimers[id] = Timer(timeout ?? const Duration(seconds: 90), () {
      _pendingTimers.remove(id);
      _pending.remove(id);
      c.completeError(RpcError(-2, '请求超时：$method'));
    });
    return c.future;
  }

  void _rejectPending() {
    for (final timer in _pendingTimers.values) {
      timer.cancel();
    }
    _pendingTimers.clear();
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(RpcError(-1, '连接已断开'));
    }
    _pending.clear();
  }

  void respond(Object id, Object? result) {
    _ws?.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
  }

  void respondError(Object id, String message) {
    _ws?.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': 4001, 'message': message},
      }),
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    ++_generation;
    _retryTimer?.cancel();
    _retryTimer = null;
    _finishConnect();
    final ws = _ws;
    _ws = null;
    if (ws != null) _retireSocket(ws);
    state = LinkState.offline;
    _rejectPending();
    unawaited(events.close());
    unawaited(requests.close());
  }

  @override
  void dispose() {
    if (_disposed) return;
    close();
    _disposed = true;
    super.dispose();
  }
}
