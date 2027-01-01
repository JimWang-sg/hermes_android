import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'bots.dart';
import 'background.dart';
import 'chat_links.dart';
import 'design.dart';
import 'log.dart';
import 'notify.dart';
import 'storage.dart';

export 'background.dart';

class ChatItem {
  ChatItem.user(this.text) : kind = 'user', detail = '', done = true;
  ChatItem.assistant(this.text) : kind = 'assistant', detail = '', done = true;
  ChatItem.tool(this.text, {this.toolId, this.detail = '', this.done = true}) : kind = 'tool';
  ChatItem.notice(this.text) : kind = 'notice', detail = '', done = true;
  ChatItem.thinking(this.text) : kind = 'thinking', detail = '', done = false;

  final String kind;
  String text;
  List<String> files = const []; // attachment paths shown as cards under the text
  String? toolId;
  String detail;
  bool done;
  double? duration;

  /// When the item appeared locally: drives the live timer on a running tool
  /// and the "thought for Ns" label once a thinking block closes.
  final DateTime started = DateTime.now();

  /// Seconds a live thinking block ran; null for history, where the server
  /// does not report it.
  int? seconds;

  /// Wall-clock time (epoch seconds) when known: live items get it at creation
  /// and history rows carry it when the server sends one. Drives the time
  /// separators in the transcript; null means "unknown", never "now".
  double? ts;
}

/// A send refused because another device holds the session (``SESSION_NOT_OWNED``):
/// the UI offers to pull it here, then resends exactly this draft.
class PullOffer {
  PullOffer(this.text, this.sessionId);
  final String text;
  final String sessionId;
}

/// Lease ``surface`` 值的中文标签（desktop | mobile | tui | gateway ...），用于拉取提示等界面文案。
String _surfaceLabel(String? surface) {
  switch ((surface ?? '').trim().toLowerCase()) {
    case 'desktop':
      return '桌面';
    case 'mobile':
      return '手机';
    case 'tui':
    case 'cli':
      return '终端';
    case 'gateway':
    case 'bot':
      return '机器人';
    default:
      return '另一台设备';
  }
}

class ActiveSession {
  ActiveSession(this.id, this.key, this.title, this.status, this.model, this.lastActive);
  final String id; // live runtime id
  final String key; // durable id (matches SessionRow.id)
  final String title;
  final String status; // idle|starting|waiting|working|streaming|resuming
  final String model;
  final double lastActive;
  bool get busy => status != 'idle';
}

class SessionRow {
  SessionRow(this.id, this.title, this.source, this.startedAt, this.count,
      {this.profile, this.pinned = false});
  /// Hermes profile that owns the session (set for bot chats); null = the serve's own profile.
  final String? profile;
  final String id;
  final String title;
  final String source;
  final double startedAt;
  final int count;
  final bool pinned;

  SessionRow copyWith({String? title, bool? pinned}) => SessionRow(
      id, title ?? this.title, source, startedAt, count,
      profile: profile, pinned: pinned ?? this.pinned);
}

/// A session-search hit: the session row plus the matched snippet.
class SessionSearchHit {
  SessionSearchHit(this.row, this.snippet, this.role);
  final SessionRow row;
  final String snippet;
  final String role;

  factory SessionSearchHit.fromJson(Map<String, dynamic> m) {
    final id = '${m['session_id'] ?? m['id'] ?? ''}';
    final started = (m['session_started'] ?? m['last_active'] ?? 0) as num?;
    return SessionSearchHit(
      SessionRow(id, '${m['title'] ?? ''}', '${m['source'] ?? ''}', (started ?? 0).toDouble(),
          (m['message_count'] as num?)?.toInt() ?? 0,
          profile: m['profile'] as String?),
      cleanSnippet('${m['snippet'] ?? ''}'),
      '${m['role'] ?? ''}',
    );
  }
}

/// FTS snippets wrap the matched words in `>>>`/`<<<` (or `[`/`]`) markers and
/// collapse newlines — flatten them for display.
String cleanSnippet(String s) => s
    .replaceAll('>>>', '')
    .replaceAll('<<<', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The server's list back-fills pinned rows into every page, so paging can
/// return the same session twice. Keep the first occurrence, drop repeats.
List<Map<String, dynamic>> dedupeSessionRows(List<dynamic> rows) {
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final raw in rows) {
    final m = Map<String, dynamic>.from(raw as Map);
    if (seen.add('${m['id']}')) out.add(m);
  }
  return out;
}

/// Pinned rows first, original order preserved inside each group.
List<SessionRow> orderSessions(Iterable<SessionRow> rows) {
  final list = rows.toList();
  final pinned = list.where((s) => s.pinned).toList();
  final rest = list.where((s) => !s.pinned).toList();
  return [...pinned, ...rest];
}

class CommandEntry {
  CommandEntry(this.name, this.description, this.group);
  final String name;
  final String description;
  final String group;
}

class ModelOption {
  ModelOption(this.provider, this.providerName, this.model, {this.isCustom = false});
  final String provider;
  final String providerName;
  final String model;

  /// Hand-added on this phone (see [HermesStore.customModels]); server-listed
  /// entries are false, so the picker can tag and delete custom rows.
  final bool isCustom;
}

class Attachment {
  Attachment(this.name, this.isImage,
      {this.ref = '', this.path = '', this.sessionId, this.bytes = const [], this.localPath, this.total = 0});
  final String? sessionId;
  List<int> bytes;
  String? error;
  final String name;
  final bool isImage;
  String ref; // explicit @image: or @file: reference
  String path; // absolute server path, also used by visible cards
  bool uploading = true;

  /// Phone-local file streamed to the gateway (null for byte/reference attachments).
  String? localPath;

  /// Upload progress in bytes; [total] is 0 while the size is unknown.
  int total;
  int sent = 0;

  double? get progress => total > 0 ? (sent / total).clamp(0.0, 1.0) : null;
}

/// A send or steer the gateway refused. Kept (instead of flashing a toast) so
/// the transcript can show a persistent bar with 重试 / 关闭.
class SendFailure {
  SendFailure(this.text, this.message, {this.steer = false});
  final String text;
  final String message;
  final bool steer;
}

class QueuedTurn {
  QueuedTurn(this.sessionId, this.text, List<Attachment> files) : files = List.unmodifiable(files);
  final String sessionId;
  final String text;
  final List<Attachment> files;
}

class PendingRequest {
  PendingRequest(this.id, this.method, this.params);
  final Object id;
  final String method;
  final Map<String, dynamic> params;
}

/// App state: session list, the one open chat, catalog, model options.
/// Parse the shared model-options payload (REST or WS; identical shape).
List<ModelOption> modelOptionsFromPayload(Map<String, dynamic> r) {
  final out = <ModelOption>[];
  for (final p in (r['providers'] as List? ?? [])) {
    if (p is! Map) continue;
    if (p['authenticated'] == false) continue;
    final slug = '${p['slug'] ?? ''}';
    if (slug.isEmpty) continue;
    for (final m in (p['models'] as List? ?? [])) {
      if ('$m'.isNotEmpty) out.add(ModelOption(slug, '${p['name'] ?? slug}', '$m'));
    }
  }
  return out;
}

class HermesStore extends ChangeNotifier {
  HermesStore(this.gw) {
    _evSub = gw.events.stream.listen(_onEvent);
    _rqSub = gw.requests.stream.listen(_onRequest);
    gw.addListener(_onLink);
    loadCustomModels();
  }

  final Gateway gw;
  late final StreamSubscription _evSub;
  late final StreamSubscription _rqSub;

  List<SessionRow> sessions = [];
  List<ActiveSession> active = [];
  Timer? _tickTimer;

  ActiveSession? activeFor(String storedKey) {
    for (final a in active) {
      if (a.key == storedKey || a.id == storedKey) return a;
    }
    return null;
  }

  String _activeFingerprint = '';

  Future<void> refreshActive() async {
    if (!connected) return;
    try {
      final r = await gw.call('session.active_list', {if (sid != null) 'current_session_id': sid});
      active = [
        for (final a in (r['sessions'] as List? ?? const []))
          ActiveSession('${a['id']}', '${a['session_key'] ?? ''}', '${a['title'] ?? ''}', '${a['status'] ?? 'idle'}',
              '${a['model'] ?? ''}', (a['last_active'] as num?)?.toDouble() ?? 0)
      ]..sort((x, y) {
          if (x.busy != y.busy) return x.busy ? -1 : 1;
          return y.lastActive.compareTo(x.lastActive);
        });
      final mine = sid == null ? null : active.where((a) => a.id == sid).firstOrNull;
      if (sid != null && !_loading && !opening) _reconcileRunning(mine);
      // The 4 s poll must not rebuild the whole transcript when nothing
      // observable changed (recreating every message's link spans/images).
      // lastActive alone is not observable (it only re-sorts): leaving it out
      // stops a live session's heartbeat from rebuilding the whole screen every
      // 4 s, which read as the transcript flashing while typing.
      final fp = active.map((a) => '${a.id}:${a.status}:${a.busy}').join('|');
      if (fp == _activeFingerprint) return;
      _activeFingerprint = fp;
      notifyListeners();
    } catch (e) { AppLog.i.write('store.activeList', e); }
  }
  bool loadingSessions = false;
  List<CommandEntry> commands = [];
  List<ModelOption> models = [];
  String currentModel = '';
  String currentProvider = '';

  String? _sid; // live runtime id
  String? get sid => _sid;
  set sid(String? value) {
    if (_sid == value) return;
    _sid = value;
    // Background rows belong to the session that owned them: a switch or a
    // close must never leave last session's processes hanging in the composer.
    clearBackground();
  }
  String? storedId; // durable id from session.list
  String title = '';
  final items = <ChatItem>[];
  bool running = false;
  bool opening = false;
  String statusText = '';
  Map<String, dynamic> info = {};

  /// Running execution's generation. `session.resume` returns it at the top level (not inside
  /// `info`), and every execution-stamped event frame carries it; session.steer and
  /// session.interrupt reject a call without it (invalid_params).
  int? execGen;

  /// The session's CAS revision: `session.mutate` must present it as
  /// `expected_revision`. Read from `session.resume` (top level) and from
  /// execution-stamped event frames that carry it.
  int? revision;
  PendingRequest? pending;
  String? toast;

  /// A refused draft waiting behind the "pull from the other device" offer.
  PullOffer? pendingPull;
  bool pulling = false;
  String? pullError;

  bool submitting = false;
  final queued = <QueuedTurn>[];

  /// Last refused send/steer for the open session, shown above the composer.
  SendFailure? failure;

  /// Sessions whose queued turns are stored on the device, so a turn queued
  /// before the app was killed is restored when the session is reopened.
  final Set<String> _persistedQueueSids = {};
  static const _queuePrefix = 'queue.';
  String _queueKey(String sessionId) => '$_queuePrefix$sessionId';

  /// Queued turns that belong to the open session only: a queue entry belongs to
  /// the session it was queued in and must never show up in another chat.
  List<QueuedTurn> get currentQueue =>
      sid == null ? const <QueuedTurn>[] : queued.where((q) => q.sessionId == sid).toList(growable: false);

  /// Per-session composer drafts, keyed by the durable session id (falls back to
  /// the live id while a session is still being created).
  final drafts = <String, String>{};
  String get draftKey => storedId ?? sid ?? '';
  String get currentDraft => drafts[draftKey] ?? '';
  void saveDraft(String text) {
    final k = draftKey;
    if (k.isEmpty) return;
    if (text.isEmpty) {
      drafts.remove(k);
    } else {
      drafts[k] = text;
    }
  }
  final attachments = <Attachment>[]; // current composer draft

  bool get connected => gw.state == LinkState.connected;

  /// Foreground flag driven by the app lifecycle. Polls keep their 4-6s
  /// cadence only while the app is on screen; in the background each timer
  /// fires once every [_backgroundEvery] ticks (20-30s), since the persistent
  /// connection service would otherwise poll non-stop with the screen off.
  bool foreground = true;
  static const _backgroundEvery = 5;

  void setForeground(bool on) {
    if (foreground == on) return;
    foreground = on;
    if (on) {
      refreshActive();
      refreshBots();
      if (sid != null && !opening) unawaited(refreshBackground());
    }
  }

  void _onLink() {
    if (gw.state == LinkState.connected) {
      // Reconnected: drop any notice left over from the outage.
      toast = null;
      DFeedback.dismissTop();
      refreshSessions();
      refreshActive();
      refreshBots();
      _reloadIfBlank();
      // One 4 s tick drives every poll (the three separate timers woke the
      // radio three times as often): active sessions each tick, bots and the
      // background list every other tick, and while backgrounded only every
      // `_backgroundEvery` tick (20 s).
      var tick = 0;
      _tickTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
        tick++;
        final bg = !foreground;
        if (bg && tick % _backgroundEvery != 0) return;
        unawaited(refreshActive());
        if (bg || tick.isOdd) {
          unawaited(refreshBots());
          if (sid != null && !opening) unawaited(refreshBackground());
        }
      });
      if (commands.isEmpty) loadCatalog();
    }
    notifyListeners();
  }

  /// A chat opened while the link was down or the login had expired keeps an
  /// empty transcript: live frames still arrive (steps, status) but the history
  /// never does. Once the link is back, re-open such a session so it loads.
  void _reloadIfBlank() {
    final id = storedId;
    if (id == null || opening || _loading || (items.isNotEmpty && !offlineView)) return;
    openSession(SessionRow(id, title, '', 0, 0, profile: _sessionProfiles[id]));
  }

  /// Prepend the page of transcript before the loaded one (the REST route
  /// pages backwards with `before_cursor`).
  Future<void> loadOlder() async {
    final id = storedId;
    final cursor = _olderCursor;
    if (id == null || cursor == null || loadingOlder || opening) return;
    final gen = _openGen;
    loadingOlder = true;
    notifyListeners();
    try {
      final page = await gw.api.sessionMessagesPage(id, profile: _sessionProfiles[id], before: cursor);
      if (gen != _openGen) return;
      final older = chatItemsFromRest(page.rows);
      if (older.isNotEmpty) items.insertAll(0, older);
      hasMoreOlder = page.hasMore && page.nextCursor != null;
      _olderCursor = hasMoreOlder ? page.nextCursor : null;
      olderNotice = null;
    } catch (e) {
      AppLog.i.write('load_older', e);
      if (gen == _openGen) olderNotice = '加载更早消息失败：$e';
    } finally {
      if (gen == _openGen) {
        loadingOlder = false;
        notifyListeners();
      }
    }
  }

  /// Session search over message content (FTS) — the drawer's local filter
  /// only sees titles; this finds the chats that mention the term.
  void searchContent(String q) {
    _contentDebounce?.cancel();
    final term = q.trim();
    _contentQuery = term;
    if (term.isEmpty) {
      contentHits.clear();
      searchingContent = false;
      notifyListeners();
      return;
    }
    searchingContent = true;
    notifyListeners();
    _contentDebounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final rows = await gw.api.searchSessions(term, limit: 30);
        if (_disposed || _contentQuery != term) return;
        contentHits
          ..clear()
          ..addAll([for (final r in rows) SessionSearchHit.fromJson(r)]);
      } catch (e) {
        AppLog.i.write('search_content', e);
        if (_contentQuery != term) return;
        contentHits.clear();
      }
      if (_disposed || _contentQuery != term) return;
      searchingContent = false;
      notifyListeners();
    });
  }

  void _flash(String msg) {
    // A call that was in flight while the socket dropped fails only after the
    // link is back: never let that stale "未连接到服务器" land on a live chat.
    if (gw.state == LinkState.connected && msg.contains('未连接到服务器')) return;
    toast = msg;
    notifyListeners();
  }

  Future<void> refreshSessions() async {
    loadingSessions = true;
    notifyListeners();
    try {
      // REST list carries the sidebar flags (pinned/archived) the WS summary
      // omits; fall back to the RPC only when the endpoint is unavailable.
      final knownPinned = {for (final s in sessions) s.id: s.pinned};
      Map<String, dynamic> r;
      try {
        // Server caps `limit` at 100 (422 above that). Page through the WHOLE
        // list (was 2 pages = 200 rows): the drawer search is client-side, so a
        // truncated window made matches silently vanish and made "select all +
        // delete" look like it left rows behind.
        final page1 = await gw.api.getJsonAuthed(
            '/api/sessions?limit=100&offset=0&order=recent&archived=exclude');
        final rows = List<dynamic>.from(page1['sessions'] as List? ?? []);
        final total = page1['total'] is int ? page1['total'] as int : rows.length;
        final cap = total > 2000 ? 2000 : total;
        for (var offset = 100; offset < cap && rows.isNotEmpty; offset += 100) {
          final page = await gw.api.getJsonAuthed(
              '/api/sessions?limit=100&offset=$offset&order=recent&archived=exclude');
          final got = List<dynamic>.from(page['sessions'] as List? ?? []);
          if (got.isEmpty) break;
          rows.addAll(got);
          if (got.length < 100) break;
        }
        r = {...page1, 'sessions': rows};
      } catch (e) {
        // The WS summary has no `pinned` field. Falling back must not wipe
        // known pins — otherwise tapping refresh visually unpins everything.
        AppLog.i.write('sessions_rest', e);
        r = Map<String, dynamic>.from(await gw.call('session.list', {'limit': 200}) as Map);
      }
      // include_pinned back-fills pinned rows into every page, so paging
      // returns them twice — dedupe by id before building the list.
      final unique = dedupeSessionRows(r['sessions'] as List);
      sessions = orderSessions([
        for (final s in unique)
          SessionRow(
            '${s['id']}',
            ((s['title'] as String?)?.trim().isNotEmpty ?? false)
                ? s['title'] as String
                : ((s['preview'] as String?)?.trim().isNotEmpty ?? false)
                    ? (s['preview'] as String).trim()
                    : '未命名会话',
            '${s['source'] ?? ''}',
            (s['started_at'] as num?)?.toDouble() ?? 0,
            (s['message_count'] as num?)?.toInt() ?? 0,
            pinned: s.containsKey('pinned') ? s['pinned'] == true : (knownPinned[s['id']] ?? false),
          )
      ]);
    } catch (e) {
      AppLog.i.write('refresh_sessions', e);
      // Offline is already shown by the link banner at the top; flashing it here
      // fires late (when the call finally times out) and lands over the composer.
      if (gw.state == LinkState.connected) _flash('无法加载会话：$e');
    }
    loadingSessions = false;
    notifyListeners();
  }

  Future<void> loadCatalog() async {
    try {
      final r = await gw.call('commands.catalog', _sp(sid, {if (sid != null) 'session_id': sid}));
      final out = <CommandEntry>[];
      for (final cat in (r['categories'] as List)) {
        for (final p in (cat['pairs'] as List)) {
          out.add(CommandEntry('${p[0]}', '${p[1]}', '${cat['name']}'));
        }
      }
      final skills = (r['skills'] as Map?) ?? {};
      final seen = out.map((e) => e.name).toSet();
      final skillNames = skills.keys.map((k) => '$k').toList()..sort();
      for (final k in skillNames) {
        if (!seen.contains(k)) out.add(CommandEntry(k, 'Skill', 'Skills'));
      }
      commands = out;
      notifyListeners();
    } catch (e) { AppLog.i.write('store.catalog', e); }
  }

  Future<void> loadModels() async {
    try {
      if (!_customModelsLoaded) await loadCustomModels();
      // Use the SAME REST endpoint as the desktop/web UI. The phone's WS
      // sidecar has shipped a stale model catalog before (like session.mutate),
      // which forced people to add models by hand. REST falls back to the WS
      // call only when the server genuinely lacks the endpoint.
      Map<String, dynamic> r;
      try {
        r = await gw.api.getJsonAuthed('/api/model/options');
      } catch (_) {
        r = Map<String, dynamic>.from(
            await gw.call('model.options', _sp(sid, {if (sid != null) 'session_id': sid})) as Map);
      }
      currentModel = '${r['model'] ?? ''}';
      currentProvider = '${r['provider'] ?? ''}';
      _serverModels = modelOptionsFromPayload(r);
      _applyModels();
    } catch (e) {
      AppLog.i.write('load_models', e);
      _flash('无法加载模型：$e');
    }
  }

  // --- Custom models (added from the phone) ---------------------------------
  //
  // A model the gateway does not list (a new provider, an alias, or a name the
  // picker cache has not picked up yet) can be added by hand in the model
  // sheet. Entries live in secure storage on this device only and are merged
  // into the picker list under the server-provided ones.
  static const _customModelsStore = FlutterSecureStorage();
  static const _queueStore = FlutterSecureStorage();
  static const _customModelsKey = 'custom_models';
  List<ModelOption> customModels = [];
  List<ModelOption> _serverModels = [];
  bool _customModelsLoaded = false;
  bool _disposed = false;

  Future<void> loadCustomModels() async {
    if (_customModelsLoaded) return;
    _customModelsLoaded = true;
    try {
      final raw = await _customModelsStore.read(key: _customModelsKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! List) return;
      customModels = [
        for (final e in parsed)
          if (e is Map)
            ModelOption('${e['provider'] ?? ''}', '${e['providerName'] ?? e['provider'] ?? ''}',
                '${e['model'] ?? ''}',
                isCustom: true),
      ]..removeWhere((m) => m.provider.isEmpty || m.model.isEmpty);
      _applyModels();
    } catch (e) { AppLog.i.write('store.customModels', e); }
  }

  Future<void> _persistCustomModels() async {
    try {
      await _customModelsStore.write(
          key: _customModelsKey,
          value: jsonEncode([
            for (final m in customModels)
              {'provider': m.provider, 'providerName': m.providerName, 'model': m.model}
          ]));
    } catch (e) { AppLog.i.write('store.saveCustomModels', e); }
  }

  void _applyModels() {
    if (_disposed) return;
    models = [
      ..._serverModels,
      for (final c in customModels)
        if (!_serverModels.any((s) => s.provider == c.provider && s.model == c.model)) c,
    ];
    notifyListeners();
  }

  /// Add a hand-entered model. Returns false (with a flash) when the entry is
  /// empty or already listed.
  Future<bool> addCustomModel(String provider, String model) async {
    final p = provider.trim();
    final m = model.trim();
    if (p.isEmpty || m.isEmpty) {
      _flash('请填写服务商和模型名。');
      return false;
    }
    if (_serverModels.any((s) => s.provider == p && s.model == m) ||
        customModels.any((c) => c.provider == p && c.model == m)) {
      _flash('该模型已在列表中。');
      return false;
    }
    await loadCustomModels();
    final providerName =
        _serverModels.where((s) => s.provider == p).firstOrNull?.providerName ?? p;
    customModels.add(ModelOption(p, providerName, m, isCustom: true));
    await _persistCustomModels();
    _applyModels();
    _flash('已添加自定义模型：$m');
    return true;
  }

  Future<void> removeCustomModel(String provider, String model) async {
    customModels.removeWhere((c) => c.provider == provider && c.model == model);
    await _persistCustomModels();
    _applyModels();
    _flash('已删除自定义模型：$model');
  }

  void _applyInfo(Map<String, dynamic>? i) {
    if (i == null) return;
    info = {...info, ...i};
    if (i['model'] != null) currentModel = '${i['model']}';
    if (i['provider'] != null) currentProvider = '${i['provider']}';
    if (i['running'] is bool) running = i['running'] as bool;
    if ((i['title'] as String?)?.isNotEmpty ?? false) title = currentBot?.title ?? i['title'] as String;
  }

  // --- Session switching -----------------------------------------------------
  //
  // Each opened session keeps its rendered view, so switching back paints
  // instantly and then reconciles quietly. The transcript comes from the REST
  // page (like the desktop) and `session.resume` is called with
  // `omit_messages`, which on a long session is ~20 ms instead of seconds of
  // serialising the whole compression lineage over the socket.

  final _views = <String, _SessionView>{};
  int _openGen = 0;
  /// Consecutive blank-transcript retries for the current open (bounded).
  int _openRetries = 0;
  /// Older-transcript paging: the cursor for the page before the loaded one.
  String? _olderCursor;
  bool hasMoreOlder = false;
  bool loadingOlder = false;
  String? olderNotice;
  /// The open chat is showing the on-disk cache because the gateway could not
  /// be reached; a successful re-open clears it.
  bool offlineView = false;
  /// Message-content search hits (FTS), shown under the drawer's title filter.
  final contentHits = <SessionSearchHit>[];
  bool searchingContent = false;
  String _contentQuery = '';
  Timer? _contentDebounce;
  Timer? _deltaFlush;
  bool _loading = false;
  final _held = <Map<String, dynamic>>[];
  Future<void>? _openFuture;

  /// Whether the chat shown is being reconciled with the server in the background.
  bool get refreshing => _loading && !opening;

  void _stash() {
    final key = storedId, id = sid;
    if (key == null || id == null || opening) return;
    _views.remove(key);
    _views[key] = _SessionView(id, title, List.of(items), running, statusText, execGen);
    while (_views.length > 12) {
      _views.remove(_views.keys.first);
    }
  }

  // Stored session id -> owning profile, so every way into a bot chat (bot row,
  // active list, notification tap) resumes it in the right profile.
  final _sessionProfiles = <String, String>{};

  /// Session-scoped RPC params. A bot chat lives in another profile, and the
  /// gateway routes by `profile` (without it a submit is refused with a bare
  /// permission_denied). Known profiles are passed along, unknown ones are not.
  Map<String, dynamic> _sp(String? id, Map<String, dynamic> params) {
    final p = id == null ? null : _sessionProfiles[id];
    return p == null ? params : {...params, 'profile': p};
  }

  // --- Bots --------------------------------------------------------------------

  List<BotInfo> bots = [];
  bool loadingBots = false;
  String? botsError;
  String? openingBot;
  /// Slug of the bot being created (the New Bot dialog disables its button).
  String? creatingBot;

  /// The bot whose Bot Chat is on screen, if any.
  BotInfo? get currentBot {
    final id = storedId;
    if (id == null) return null;
    for (final b in bots) {
      if (b.canonicalId == id || b.resolvedId == id) return b;
    }
    return null;
  }

  /// Running vs idle: a live non-idle session of the bot's chat (the open chat
  /// uses its event-driven `running`), or a worker heartbeat in the window.
  bool botWorking(BotInfo b) {
    var live = false;
    for (final id in {b.canonicalId, b.resolvedId}) {
      if (id == null) continue;
      if (activeFor(id)?.busy == true || (storedId == id && sid != null && running)) live = true;
    }
    return botIsWorking(b, liveBusy: live);
  }

  String _botsSig(List<BotInfo> list) => list
      .map((b) => '${b.name}|${b.title}|${b.color.toARGB32()}|${b.pinned}|${b.hidden}|'
          '${b.canonicalId}|${b.resolvedId}|${b.preview}|${b.lastActive}|${b.workerActiveAt}|${b.sessionActiveAt}')
      .join('\n');

  String _botsFingerprint = '';

  Future<void> refreshBots() async {
    if (!connected) return;
    // This runs every 6 s for the Bot View's live dots. It must stay silent
    // when nothing changed: an unconditional notifyListeners() rebuilt the
    // whole app (transcript included) every cycle, which reads as a flash
    // while the user is typing.
    var changed = false;
    if (loadingBots != bots.isEmpty) {
      loadingBots = bots.isEmpty;
      changed = true;
    }
    if (changed) notifyListeners();
    try {
      final r = await gw.call('profiles.list', {});
      final next = parseBots(r is Map ? r['profiles'] : null);
      for (final b in next) {
        for (final id in [b.canonicalId, b.resolvedId]) {
          if (id != null && id.isNotEmpty && b.name != 'default') _sessionProfiles[id] = b.name;
        }
      }
      final sig = _botsSig(next);
      if (sig != _botsFingerprint) {
        _botsFingerprint = sig;
        bots = next;
        changed = true;
      }
      if (botsError != null) {
        botsError = null;
        changed = true;
      }
    } catch (e) {
      final msg = '无法加载机器人：$e';
      if (botsError != msg) {
        botsError = msg;
        changed = true;
      }
    }
    if (loadingBots) {
      loadingBots = false;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Create a new bot (a profile on the gateway) and optionally set its
  /// display title. [name] is the slug; [cloneFromDefault] copies the main
  /// profile's config/skills the way the desktop dialog does by default.
  /// Returns the error message, or null on success.
  Future<String?> createBot({
    required String name,
    String title = '',
    String description = '',
    bool cloneFromDefault = true,
  }) async {
    if (creatingBot != null) return null;
    creatingBot = name;
    notifyListeners();
    String? error;
    try {
      await gw.call(
        'profiles.create',
        {
          'name': name,
          'description': description.trim().isEmpty ? null : description.trim(),
          'clone_from': cloneFromDefault ? 'default' : null,
          'share_auth': true,
        },
        const Duration(seconds: 300),
      );
      if (title.trim().isNotEmpty) {
        try {
          await gw.call(
            'profiles.configure',
            {'name': name, 'ui_meta': {'hermes-bots': {'title': title.trim()}}},
            const Duration(seconds: 30),
          );
        } catch (e) {
          // The bot exists either way; only its pretty title was lost.
          AppLog.i.write('createBot.title', e);
        }
      }
      await refreshBots();
    } catch (e) {
      AppLog.i.write('createBot', e);
      error = _botCreateError(e);
    }
    creatingBot = null;
    notifyListeners();
    return error;
  }

  static String _botCreateError(Object e) {
    final text = e.toString();
    if (text.contains('already exists') || text.contains('FileExists')) return '这个标识已经被占用了，换一个名字试试。';
    if (text.contains('reserved') || text.contains('保留')) return '这个标识是系统保留的，换一个名字试试。';
    if (text.contains('invalid') || text.contains('Invalid')) return '标识只能用小写字母、数字和连字符。';
    return text;
  }

  /// Open a bot's canonical Bot Chat (find it by exact title, create it if the
  /// profile has none) and chat with it like any other session.
  Future<void> openBot(BotInfo bot) async {
    if (openingBot != null) return;
    openingBot = bot.name;
    notifyListeners();
    try {
      final chat = await resolveCanonicalChat(
          (m, p) => gw.call(m, p, const Duration(seconds: 30)), bot);
      if (bot.name != 'default') {
        _sessionProfiles[chat.openedId] = bot.name;
        _sessionProfiles[chat.registryId] = bot.name;
      }
      await openSession(SessionRow(chat.openedId, bot.title, 'bot', 0, 0, profile: bot.name == 'default' ? null : bot.name));
    } catch (e) {
      _flash("无法打开 ${bot.title} 的 Bot Chat：${e is StateError ? e.message : e}");
    }
    openingBot = null;
    notifyListeners();
  }

  Future<void> openSession(SessionRow row) {
    unawaited(_loadQueue(row.id));
    final f = _open(row);
    _openFuture = f;
    f.whenComplete(() {
      if (identical(_openFuture, f)) _openFuture = null;
    });
    return f;
  }

  Future<void> _open(SessionRow row) async {
    final gen = ++_openGen;
    _stash();
    final cached = _views.remove(row.id);
    if (cached != null) _views[row.id] = cached;
    storedId = row.id;
    // The previous session's info (model, execution_generation, …) must not
    // leak into this one: a stale generation would fence our own steer.
    info = {};
    pending = null;
    failure = null;
    _loading = true;
    _held.clear();
    if (cached != null) {
      sid = cached.sid;
      final cachedProfile = row.profile ?? _sessionProfiles[row.id];
      if (cachedProfile != null && sid != null) _sessionProfiles[sid!] = cachedProfile;
      title = row.title.isNotEmpty ? row.title : cached.title;
      items
        ..clear()
        ..addAll(cached.items);
      running = cached.running;
      statusText = cached.statusText;
      execGen = cached.execGen;
      opening = false;
    } else {
      title = row.title;
      items.clear();
      running = false;
      statusText = '';
      opening = true;
    }
    notifyListeners();
    try {
      final profile = row.profile ?? _sessionProfiles[row.id];
      final transcript = gw.api.sessionMessagesPage(row.id, profile: profile).then<
          ({List<Map<String, dynamic>> rows, bool hasMore, String? nextCursor})?>((v) => v,
          onError: (Object _) => null);
      final r = await gw.call('session.resume', {'session_id': row.id, 'source': 'gui', 'omit_messages': true, 'profile': ?profile},
          const Duration(seconds: 60));
      if (gen != _openGen) return;
      // Live frames from before this snapshot are already in it.
      _held.clear();
      final page = await transcript;
      if (gen != _openGen) return;
      final rows = page?.rows;
      final List<ChatItem> next;
      if (rows != null) {
        next = chatItemsFromRest(rows);
      } else {
        // A serve without the REST transcript route: the old full resume.
        final full = await gw.call('session.resume', {'session_id': row.id, 'source': 'gui', 'profile': ?profile}, const Duration(seconds: 120));
        if (gen != _openGen) return;
        next = chatItemsFromResume(full['messages'] as List?);
      }
      // The REST page is the latest slice only: remember how to fetch the
      // page before it (the chat list offers 加载更早消息).
      hasMoreOlder = page?.hasMore == true && page?.nextCursor != null;
      _olderCursor = hasMoreOlder ? page?.nextCursor : null;
      loadingOlder = false;
      offlineView = false;
      olderNotice = null;
      if (rows != null && rows.isNotEmpty) {
        unawaited(saveTranscriptCache(row.id, {
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'hasMore': page?.hasMore == true,
          'nextCursor': page?.nextCursor,
          'rows': rows,
        }));
      }
      final isRunning = r['running'] == true;
      if (isRunning) appendInflight(next, r['inflight']);
      execGen = (r['execution_generation'] as num?)?.toInt();
      revision = (r['revision'] as num?)?.toInt() ?? ((r['info'] is Map) ? ((r['info'] as Map)['revision'] as num?)?.toInt() : null) ?? revision;
      sid = '${r['session_id']}';
      // Later calls are addressed by this runtime id, so the profile must be
      // known under it too (a bot chat is resumed under its stored id).
      if (profile != null && sid != null) _sessionProfiles[sid!] = profile;
      items
        ..clear()
        ..addAll(next);
      _applyInfo((r['info'] as Map?)?.cast<String, dynamic>());
      running = isRunning;
      statusText = isRunning ? (statusText.isEmpty ? '工作中...' : statusText) : '';
      _lastEventAt = clock();
      _idleStreak = 0;
      _busyStreak = 0;
      for (final q in (r['open_requests'] as List? ?? const [])) {
        pending = PendingRequest(q['id'] as Object, '${q['method']}', Map<String, dynamic>.from(q['params'] as Map));
      }
      _openRetries = 0;
      opening = false;
      _loading = false;
      final held = List.of(_held);
      _held.clear();
      for (final e in held) {
        _onEvent(e);
      }
      unawaited(loadCatalog());
      unawaited(refreshBackground());
    } catch (e) {
      AppLog.i.write('open_session', e);
      if (gen == _openGen) {
        if (items.isEmpty) {
          final cached = await loadTranscriptCache(row.id);
          if (gen != _openGen) return;
          final raw = cached?['rows'];
          if (raw is List && raw.isNotEmpty) {
            items.addAll(chatItemsFromRest([for (final r in raw) Map<String, dynamic>.from(r as Map)]));
            hasMoreOlder = false;
            _olderCursor = null;
            offlineView = true;
            olderNotice = '离线：显示上次缓存的对话内容';
            notifyListeners();
          }
        }
        if (!offlineView) _flash('无法打开会话：$e');
        // A transient failure (a login that had just expired, a hiccup) leaves
        // the chat blank; retry a few times while the link is up. A dropped
        // link is covered by _onLink -> _reloadIfBlank.
        if ((items.isEmpty || offlineView) && gw.state == LinkState.connected && _openRetries < 3) {
          _openRetries++;
          Future<void>.delayed(const Duration(seconds: 2), () {
            if (gen == _openGen && gw.state == LinkState.connected) _reloadIfBlank();
          });
        }
      }
    } finally {
      if (gen == _openGen) {
        opening = false;
        _loading = false;
        _held.clear();
        notifyListeners();
      }
    }
  }

  Future<void> newSession() async {
    _stash();
    ++_openGen;
    _loading = false;
    _held.clear();
    opening = true;
    items.clear();
    pending = null;
    running = false;
    title = '新建会话';
    hasMoreOlder = false;
    _olderCursor = null;
    olderNotice = null;
    offlineView = false;
    notifyListeners();
    try {
      final r = await gw.call('session.create', {'source': 'gui'});
      sid = '${r['session_id']}';
      execGen = (r['execution_generation'] as num?)?.toInt();
      revision = (r['revision'] as num?)?.toInt() ?? revision;
      storedId = r['stored_session_id'] as String?;
      _applyInfo((r['info'] as Map?)?.cast<String, dynamic>());
      unawaited(refreshBackground());
    } catch (e) {
      _flash('无法创建会话：$e');
    }
    opening = false;
    notifyListeners();
  }

  Future<bool> send(String text) async {
    final t = text.trim();
    final inFlight = _openFuture;
    if (inFlight != null) await inFlight;
    if (sid == null || (t.isEmpty && attachments.isEmpty)) return false;
    if (t.startsWith('/') && attachments.isEmpty) {
      await _slash(t);
      return true;
    }
    return _sendDraft(t, steer: false);
  }

  Future<bool> _sendDraft(String text, {required bool steer, bool queue = false}) async {
    final sessionId = sid;
    if (submitting || sessionId == null || (text.isEmpty && attachments.isEmpty)) return false;
    final selected = List<Attachment>.of(attachments);
    if (selected.any((a) => a.uploading)) {
      _flash('等待附件上传完成');
      return false;
    }
    if (selected.any((a) => a.sessionId != sessionId)) {
      _flash('这些附件属于另一个会话;请移除后在这里重新添加');
      return false;
    }
    submitting = true;
    notifyListeners();
    var accepted = false;
    try {
      for (final a in selected.where((a) => a.error != null || a.ref.isEmpty)) {
        await _upload(a);
        if (a.error != null || a.ref.isEmpty) return false;
      }
      if (sid != sessionId || selected.any((a) => !attachments.contains(a))) return false;
      if (queue) {
        queued.add(QueuedTurn(sessionId, text, selected));
        accepted = true;
        unawaited(_saveQueue());
        _flash('已排队:将在当前轮次结束后发送');
      } else {
        accepted = await _deliver(sessionId, text, selected, steer: steer);
      }
      if (accepted) attachments.removeWhere(selected.contains);
      return accepted;
    } finally {
      submitting = false;
      notifyListeners();
      if (accepted && !running) unawaited(_drainQueue());
    }
  }

  Future<bool> _deliver(String sessionId, String text, List<Attachment> files, {bool steer = false}) async {
    final payload = [
      text,
      for (final a in files) a.ref,
      if (files.any((a) => a.isImage)) _imageHint,
      if (steer && files.any((a) => !a.isImage)) _fileHint,
    ].where((s) => s.isNotEmpty).join('\n\n');
    final item = ChatItem.user(text)
      ..files = files.map((a) => a.path).toList()
      ..ts = _nowTs();
    items.add(item);
    if (!steer) {
      running = true;
      statusText = '思考中...';
      _submittedAt = clock();
    }
    notifyListeners();
    try {
      // session.steer only needs the session and the text; newer gateways also
      // accept `execution_generation` to fence the correction to a turn, but
      // most never send one (execGen stays null), so it is optional — requiring
      // it made the 指引 button fail on every turn.
      final gen = execGen;
      Future<Object?> send() => gw.call(steer ? 'session.steer' : 'prompt.submit', _sp(sessionId, {
            'session_id': sessionId,
            'text': payload,
            if (steer && gen != null) 'execution_generation': gen,
          }));
      Object? result;
      try {
        result = await send();
      } catch (e) {
        // The gateway refuses a submit from a connection that has not resumed
        // the session (`permission_denied`, data.field == 'subscription').
        // Resume again and retry once — this is what the refusal asks for.
        if (e is! RpcError ||
            e.reason != 'permission_denied' ||
            (e.data is! Map) ||
            (e.data as Map)['field'] != 'subscription') {
          rethrow;
        }
        final profile = _sessionProfiles[sessionId];
        await gw.call('session.resume', {
          'session_id': sessionId,
          'source': 'gui',
          'omit_messages': true,
          'profile': ?profile,
        });
        result = await send();
      }
      // prompt.submit's admission receipt carries the new turn's generation.
      if (!steer && result is Map && result['execution_generation'] is int) {
        execGen = result['execution_generation'] as int;
      }
      // 'rejected' means the turn ended (or moved to a generation we no longer
      // hold): the text stays in the composer so the user can send it instead.
      if (steer && (result is! Map || result['status'] != 'queued')) throw '本轮已结束或无法加入，请直接发送';
      if (sid == sessionId) {
        failure = null;
        if (steer) _flash('已指引');
      }
      return true;
    } catch (e) {
      items.remove(item);
      if (sid == sessionId) {
        if (!steer) running = false;
        // Owned elsewhere: offer the pull (reason travels as machine-readable data;
        // the message check keeps older serves without the reason field working).
        final ownedElsewhere = !steer &&
            e is RpcError &&
            (e.reason == 'SESSION_NOT_OWNED' || e.message.contains('another Hermes window'));
        if (ownedElsewhere) {
          pendingPull = PullOffer(text, sessionId);
          notifyListeners();
        } else {
          failure = SendFailure(text, '$e', steer: steer);
          notifyListeners();
        }
      }
      return false;
    }
  }

  /// Pull the session from the device that owns it, then resend the refused draft.
  Future<void> acceptPull() async {
    final offer = pendingPull;
    if (offer == null || pulling) return;
    pulling = true;
    pullError = null;
    notifyListeners();
    try {
      final r = await gw.call('session.takeover', _sp(offer.sessionId, {'session_id': offer.sessionId}), const Duration(seconds: 45));
      final surface = r is Map ? '${r['holder_surface'] ?? ''}' : '';
      pendingPull = null;
      pulling = false;
      notifyListeners();
      _flash(surface.isEmpty ? '会话已拉取到手机' : '会话已从 ${_surfaceLabel(surface)} 拉取到手机');
      if (sid == offer.sessionId && !running) await _sendDraft(offer.text, steer: false);
    } on RpcError catch (e) {
      pulling = false;
      final holder = e.data is Map ? (e.data as Map)['holder_surface'] as String? : null;
      pullError = switch (e.reason) {
        'TAKEOVER_BUSY' =>
          '该会话正在${_surfaceLabel(holder)}上运行，本轮尚未结束；请先在那边停止本轮，再尝试拉取。',
        'TAKEOVER_RACED' => '会话已在另一台设备开始新一轮,请稍后再试。',
        'SESSION_CAP' => '当前无法拉取会话:已达到并发会话上限。',
        _ => '无法拉取会话：$e',
      };
      notifyListeners();
    } catch (e) {
      pulling = false;
      pullError = '无法拉取会话：$e';
      notifyListeners();
    }
  }

  void dismissPull() {
    if (pendingPull == null && pullError == null) return;
    pendingPull = null;
    pullError = null;
    notifyListeners();
  }

  Future<void> _slash(String cmd) async {
    items.add(ChatItem.user(cmd));
    notifyListeners();
    final body = cmd.substring(1);
    final name = body.split(RegExp(r'\s+')).first;
    final arg = body.substring(name.length).trim();
    Map? r;
    try {
      r = await gw.call('slash.exec', _sp(sid, {'session_id': sid, 'command': body}), const Duration(seconds: 120)) as Map?;
    } catch (_) {
      try {
        r = await gw.call('command.dispatch', _sp(sid, {'session_id': sid, 'name': name, 'arg': arg})) as Map?;
      } catch (e) {
        items.add(ChatItem.notice('无法运行 /$name：$e'));
        notifyListeners();
        return;
      }
    }
    final type = r?['type'];
    if ((type == 'send' || type == 'skill') && (r?['message'] as String?)?.isNotEmpty == true) {
      running = true;
      notifyListeners();
      await gw.call('prompt.submit', {
        'session_id': sid,
        'text': r!['message'],
        if (r['display'] != null) 'display_kind': null,
      }).catchError((_) => null);
    } else if (type == 'alias' && r?['target'] != null) {
      items.removeLast();
      notifyListeners();
      await _slash('/${r!['target']}');
      return;
    } else {
      final out = '${r?['output'] ?? r?['notice'] ?? ''}'.trim();
      items.add(ChatItem.notice(out.isEmpty ? '/$name: done' : out));
    }
    if (name == 'model' || name == 'reasoning' || name == 'fast' || name == 'yolo') unawaited(refreshInfo());
    notifyListeners();
  }

  Future<void> refreshInfo() async {
    if (sid == null) return;
    try {
      final r = await gw.call('session.status', _sp(sid, {'session_id': sid}));
      if (r is Map && r['info'] is Map) _applyInfo((r['info'] as Map).cast<String, dynamic>());
    } catch (e) { AppLog.i.write('store.refreshInfo', e); }
    notifyListeners();
  }

  Future<bool> setConfig(String key, String value, {
    Future<bool> Function(String message)? confirm,
  }) async {
    final target = sid;
    if (target == null) return false;
    // A model pick is the revision-fenced `session.mutate` operation: the gateway
    // refuses `config.set` for `model` with `use_session_mutation_model`.
    if (key == 'model') return _setModel(value, confirm);
    try {
      final params = <String, dynamic>{'session_id': target, 'key': key, 'value': value};
      var r = await gw.call('config.set', params);
      if (sid != target) return false;
      if (r is Map && r['confirm_required'] == true) {
        final message = '${r['confirm_message'] ?? r['warning'] ?? '更换模型需要确认。'}';
        if (confirm == null) {
          _flash(message);
          return false;
        }
        final accepted = await confirm(message);
        if (!accepted || sid != target) return false;
        r = await gw.call('config.set', {...params, 'confirm_expensive_model': true});
        if (sid != target) return false;
        if (r is Map && r['confirm_required'] == true) {
          _flash('服务器未接受确认,模型未变更。');
          return false;
        }
      }
      if (r is Map && r['info'] is Map) _applyInfo((r['info'] as Map).cast<String, dynamic>());
      if (key == 'model') {
        final parts = value.split(' --provider ');
        currentModel = parts.first;
        if (parts.length > 1) currentProvider = parts[1].trim();
      }
      if (key == 'fast') info['fast'] = value == 'fast';
      if (key == 'yolo') info['yolo'] = value == 'on';
      if (key == 'reasoning') info['reasoning_effort'] = value;
      if (r is Map && r['warning'] != null) _flash('${r['warning']}');
      notifyListeners();
      return true;
    } catch (e) {
      _flash('无法更改：$e');
      return false;
    }
  }

  String _newRequestId() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Change the session's model through `session.mutate` (operation `model`).
  /// The CAS tuple (`expected_revision`, `expected_generation`) comes from a fresh
  /// `session.resume` snapshot, as the desktop client does. A guarded target
  /// (cost / data policy / large context) answers `confirmation_required` with a
  /// one-time `confirm` token that is re-sent in the payload once the owner accepts.
  Future<bool> _setModel(String value, Future<bool> Function(String message)? confirm) async {
    final target = sid;
    if (target == null) return false;
    final parts = value.split(' --provider ');
    final model = parts.first.trim();
    final provider = parts.length > 1 ? parts[1].trim() : '';
    if (model.isEmpty) return false;
    final base = <String, dynamic>{'model': model, if (provider.isNotEmpty) 'provider': provider};

    Future<Map<String, dynamic>?> snapshot() async {
      final r = await gw.call('session.resume', {'session_id': target, 'omit_messages': true});
      if (r is! Map) return null;
      final rev = (r['revision'] as num?) ?? revision;
      if (rev == null) return null;
      final gen = r['execution_generation'];
      revision = rev.toInt();
      return {
        'revision': rev.toInt(),
        'generation': gen is num ? gen.toInt() : execGen,
        if (gen is num) ...{'execution_generation': gen.toInt()},
        if (r['info'] is Map) 'info': r['info'],
      };
    }

    Map<String, dynamic> body(Map<String, dynamic> snap, String token) => {
          'session_id': target,
          'request_id': _newRequestId(),
          'expected_revision': snap['revision'],
          'expected_generation': snap['generation'],
          'operation': 'model',
          'payload': {...base, if (token.isNotEmpty) 'confirm': token},
        };

    try {
      var snap = await snapshot();
      if (snap == null || snap['generation'] == null) {
        _flash('会话状态未同步，请重新打开会话后再试');
        return false;
      }
      if (snap['execution_generation'] is int) execGen = snap['execution_generation'] as int;
      var r = await gw.call('session.mutate', _sp(target, body(snap, '')));
      if (sid != target) return false;
      if (r is Map && r['status'] == 'confirmation_required' && r['confirm'] is String) {
        final message = '${r['confirm_message'] ?? '更换模型需要确认。'}';
        if (confirm == null) {
          _flash(message);
          return false;
        }
        final accepted = await confirm(message);
        if (!accepted || sid != target) return false;
        snap = await snapshot();
        if (snap == null || snap['generation'] == null) {
          _flash('会话状态未同步，请重新打开会话后再试');
          return false;
        }
        if (snap['execution_generation'] is int) execGen = snap['execution_generation'] as int;
        r = await gw.call('session.mutate', _sp(target, body(snap, r['confirm'] as String)));
        if (sid != target) return false;
        if (r is Map && r['status'] == 'confirmation_required') {
          _flash('服务器未接受确认，模型未变更。');
          return false;
        }
      }
      if (r is Map) {
        if (r['status'] == 'noop') {
          if (r['note'] is String) _flash(r['note'] as String);
        } else {
          if (r['model'] is String && (r['model'] as String).isNotEmpty) currentModel = r['model'] as String;
          if (r['provider'] is String) currentProvider = r['provider'] as String;
          info['model'] = currentModel;
          if (currentProvider.isNotEmpty) info['provider'] = currentProvider;
        }
      }
      notifyListeners();
      await refreshInfo();
      return true;
    } catch (e) {
      _flash('无法更改：$e');
      return false;
    }
  }

  Future<bool> enqueue(String text) => _sendDraft(text.trim(), steer: false, queue: true);

  void unqueue(QueuedTurn t) {
    if (!queued.remove(t)) return;
    notifyListeners();
    unawaited(_saveQueue());
  }

  /// Re-sends the turn that failed last; the composer's attachments are still
  /// in place, so only the text is needed.
  Future<bool> retryFailure() async {
    final f = failure;
    if (f == null) return false;
    failure = null;
    notifyListeners();
    final ok = f.steer ? await steer(f.text) : await send(f.text);
    if (ok) requestDraft('');
    return ok;
  }

  void dismissFailure() {
    if (failure == null) return;
    failure = null;
    notifyListeners();
  }

  /// Writes the queue of every session that has one; sessions whose queue
  /// emptied get their entry removed (write with null deletes).
  Future<void> _saveQueue() async {
    final bySid = <String, List<Map<String, dynamic>>>{};
    for (final q in queued) {
      (bySid[q.sessionId] ??= []).add({
        'text': q.text,
        'files': [
          for (final a in q.files) {'name': a.name, 'isImage': a.isImage, 'ref': a.ref, 'path': a.path},
        ],
      });
    }
    try {
      for (final s in _persistedQueueSids.toList()) {
        if (!bySid.containsKey(s)) await _queueStore.delete(key: _queueKey(s));
      }
      for (final e in bySid.entries) {
        await _queueStore.write(key: _queueKey(e.key), value: jsonEncode(e.value));
      }
      _persistedQueueSids
        ..clear()
        ..addAll(bySid.keys);
    } catch (e) {
      AppLog.i.write('queue.save', e);
    }
  }

  /// Restores queued turns saved for [sessionId] (after a restart).
  Future<void> _loadQueue(String sessionId) async {
    if (queued.any((q) => q.sessionId == sessionId)) return;
    try {
      final raw = await _queueStore.read(key: _queueKey(sessionId));
      if (raw == null || raw.isEmpty) return;
      final arr = jsonDecode(raw);
      if (arr is! List) return;
      final restored = <QueuedTurn>[];
      for (final e in arr) {
        if (e is! Map) continue;
        final text = (e['text'] ?? '').toString();
        final files = <Attachment>[];
        final fl = e['files'];
        if (fl is List) {
          for (final f in fl) {
            if (f is! Map) continue;
            final a = Attachment((f['name'] ?? '').toString(), f['isImage'] == true,
                ref: (f['ref'] ?? '').toString(), path: (f['path'] ?? '').toString(), sessionId: sessionId)
              ..uploading = false;
            files.add(a);
          }
        }
        if (text.isEmpty && files.isEmpty) continue;
        restored.add(QueuedTurn(sessionId, text, files));
      }
      if (restored.isEmpty) return;
      queued.addAll(restored);
      _persistedQueueSids.add(sessionId);
      notifyListeners();
    } catch (e) {
      AppLog.i.write('queue.load', e);
    }
  }

  /// Steer is text-only on the gateway. Explicit paths and reading instructions
  /// travel with it; accepted corrections render as user cards, not thinking.
  Future<bool> steer(String text) => _sendDraft(text.trim(), steer: true);

  Future<void> retryQueue() {
    _cancelQueueRetry();
    return _drainQueue();
  }

  QueuedTurn? _draining;
  Timer? _queueRetry;
  int _queueRetryStep = 0;

  /// A queued turn can be refused right after the previous turn's completion
  /// (the gateway may still be settling, or briefly not own the chat). Without
  /// a retry the queue stayed stuck until the user tapped 重发队列.
  void _scheduleQueueRetry() {
    if (_queueRetry != null || queued.isEmpty || sid == null) return;
    if (_queueRetryStep >= 5) return;
    final wait = Duration(milliseconds: 800 * (1 << _queueRetryStep));
    _queueRetryStep++;
    _queueRetry = Timer(wait, () {
      _queueRetry = null;
      if (!running && !submitting) unawaited(_drainQueue());
    });
  }

  void _cancelQueueRetry() {
    _queueRetry?.cancel();
    _queueRetry = null;
    _queueRetryStep = 0;
  }

  Future<void> _drainQueue() async {
    if (queued.isEmpty || sid == null || running || submitting || _draining != null) return;
    // Only the open session's own queued turns drain; another session's queue
    // must not block this one nor be submitted into it.
    QueuedTurn? next;
    for (final q in queued) {
      if (q.sessionId == sid) {
        next = q;
        break;
      }
    }
    if (next == null) return;
    _draining = next;
    var accepted = false;
    try {
      if (next.files.isEmpty && next.text.startsWith('/')) {
        await _slash(next.text);
        accepted = true;
      } else {
        accepted = await _deliver(next.sessionId, next.text, next.files);
      }
      if (accepted) {
        queued.remove(next);
        _cancelQueueRetry();
        unawaited(_saveQueue());
      } else if (queued.contains(next)) {
        _scheduleQueueRetry();
      }
    } finally {
      _draining = null;
      notifyListeners();
    }
    // A completion can arrive before the submit acknowledgement. Only now may
    // the next frozen turn drain; never re-submit the still-pending first one.
    if (accepted && !running) unawaited(_drainQueue());
  }

  /// Stage bytes only; never arm the gateway's shared attached_images queue.
  /// Each outgoing turn carries its own explicit references instead.
  Future<void> attach(String name, List<int> bytes) async {
    final sessionId = sid;
    if (sessionId == null) return;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final isImage = const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp'}.contains(ext);
    final a = Attachment(name, isImage, sessionId: sessionId, bytes: List.of(bytes));
    attachments.add(a);
    await _upload(a);
  }

  /// Puts a file picked on the phone into the draft without loading it into
  /// memory: [_upload] streams it from disk to the gateway's staging route and
  /// redeems the receipt with `file.attach`, reporting progress as it goes.
  Future<void> attachPath(String name, String path, {int size = 0}) async {
    final sessionId = sid;
    if (sessionId == null) return;
    final a = Attachment(name, false, sessionId: sessionId, localPath: path, total: size);
    attachments.add(a);
    await _upload(a);
  }

  /// Put an existing file on the gateway into the draft as a reference, with no
  /// upload: the turn carries `@file:<path>` / `@image:<path>` directly. Returns
  /// false when there is no open session or the file is already attached.
  bool referenceFile(String path, {String? name}) {
    final sessionId = sid;
    if (sessionId == null || path.isEmpty) return false;
    if (attachments.any((a) => a.path == path && a.error == null)) return false;
    final base = (name == null || name.isEmpty) ? path.split('/').last : name;
    final ext = base.contains('.') ? base.split('.').last.toLowerCase() : '';
    final isImage = const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp'}.contains(ext);
    final a = Attachment(base, isImage,
        ref: '@${isImage ? 'image' : 'file'}:${_quoteRef(path)}', path: path, sessionId: sessionId)
      ..uploading = false;
    attachments.add(a);
    notifyListeners();
    return true;
  }

  Future<void> _upload(Attachment a) async {
    a.uploading = true;
    a.error = null;
    a.sent = 0;
    notifyListeners();
    var lastTick = DateTime.now();
    void onProgress(int sent, int total) {
      a.sent = sent;
      a.total = total;
      final now = DateTime.now();
      // The chip only needs a few repaints a second; the API layer already
      // throttles to ~10 Hz, this keeps whole-page rebuilds cheap.
      if (now.difference(lastTick).inMilliseconds >= 150 || sent >= total) {
        lastTick = now;
        notifyListeners();
      }
    }

    try {
      dynamic r;
      final localPath = a.localPath;
      if (localPath != null) {
        // Stream the file from disk: a 1 GB attachment never becomes one
        // in-memory base64 WebSocket frame (the old path froze the UI and OOMed).
        final file = File(localPath);
        final length = a.total > 0 ? a.total : await file.length();
        a.total = length;
        final staged = await gw.api.chatFileUpload(
          open: file.openRead,
          length: length,
          filename: a.name,
          onProgress: onProgress,
        );
        r = await gw.call('file.attach', {
          'session_id': a.sessionId,
          'name': a.name,
          'staged_upload': staged['staged_upload'],
        }, const Duration(seconds: 300));
      } else {
        final ext = a.name.split('.').last.toLowerCase();
        r = await gw.call('file.attach', {
          'session_id': a.sessionId,
          'data_url': 'data:${_mimeOf(ext)};base64,${base64Encode(a.bytes)}',
          'name': a.name,
        }, const Duration(seconds: 120));
      }
      if (r is! Map || r['attached'] == false) throw '文件被拒绝';
      a.path = '${r['path'] ?? ''}';
      if (a.path.isEmpty) throw '服务器没有返回文件路径';
      a.ref = '@${a.isImage ? 'image' : 'file'}:${_quoteRef(a.path)}';
      a.bytes = const [];
    } catch (e) {
      a.error = '$e';
      _flash('无法添加附件 ${a.name}：$e——重新发送可重试');
    } finally {
      a.uploading = false;
      notifyListeners();
    }
  }

  /// Retries a failed upload of an attachment already in the composer.
  Future<void> retryUpload(Attachment a) async {
    if (a.error == null || a.uploading) return;
    await _upload(a);
  }

  Future<void> detach(Attachment a) async {
    attachments.remove(a);
    notifyListeners();
  }

  /// Release this client's hold on the session so another window (the
  /// desktop) can take it over; the stored conversation stays resumable.
  Future<void> closeSession() async {
    final id = sid;
    if (id == null) return;
    // Only a session with work still running server-side needs the gateway's
    // session.close (to release our hold). An idle chat is just a view: exit
    // locally, and never fail on a backend that has no session.close at all.
    final busy = running || runningBackground > 0;
    if (busy) {
      try {
        await gw.call('session.close', _sp(id, {'session_id': id}));
      } catch (e) {
        if (!'$e'.contains('unknown method')) {
          _flash('无法关闭会话：$e');
          return;
        }
        // No session.close on this backend: fall through to the local exit.
      }
    }
    if (storedId != null) _views.remove(storedId);
    sid = null;
    storedId = null;
    items.clear();
    attachments.clear();
    queued.clear();
    pending = null;
    running = false;
    _flash(busy ? '已退出会话，后台任务仍在服务器运行' : '已退出会话');
    unawaited(refreshActive());
    notifyListeners();
  }

  /// Drawer housekeeping (rename / archive / delete) over the serve's REST
  /// session routes — the same authoritative PATCH/DELETE the desktop web
  /// sidebar speaks. The WS `session.mutate` verb never reaches a serve-backed
  /// phone link (its in-process dispatch answers -32601 unknown method), and
  /// the REST path carries the native-transport grant cold rows (phone-created,
  /// no local lineage) need for a metadata write. One retry refreshes the
  /// revision fence when a racing write moved it between snapshot and commit.
  Future<void> mutateSession(String id, String operation, Map<String, dynamic> payload) async {
    String rid() => 'm${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(0x7fffffff)}';
    Future<void> attempt() async {
      final snap = await gw.api.mutationSnapshot(id);
      final rev = snap['runtime_revision'] is int ? snap['runtime_revision'] as int : 0;
      final gen = snap['runtime_generation'] is int ? snap['runtime_generation'] as int : null;
      switch (operation) {
        case 'rename':
          await gw.api.mutateSessionRest(id, requestId: rid(), expectedRevision: rev,
              title: payload['title'] as String?);
        case 'archive':
          await gw.api.mutateSessionRest(id, requestId: rid(), expectedRevision: rev,
              archived: payload['archived'] as bool?);
        case 'pin':
          await gw.api.mutateSessionRest(id, requestId: rid(), expectedRevision: rev,
              pinned: payload['pinned'] as bool?);
        case 'delete':
          await gw.api.deleteSessionRest(id, requestId: rid(), expectedRevision: rev,
              expectedGeneration: gen);
        default:
          throw '未支持的操作 $operation';
      }
    }
    try {
      await attempt();
    } catch (_) {
      await attempt();
    }
  }

  /// Rename a stored conversation from the drawer.
  Future<bool> renameSession(String id, String newTitle) async {
    try {
      await mutateSession(id, 'rename', {'title': newTitle});
    } catch (e) {
      _flash('无法重命名：$e');
      return false;
    }
    sessions = [
      for (final s in sessions)
        if (s.id == id)
          SessionRow(s.id, newTitle, s.source, s.startedAt, s.count,
              profile: s.profile, pinned: s.pinned)
        else
          s
    ];
    if (storedId == id) {
      final v = _views[id];
      if (v != null) _views[id] = _SessionView(v.sid, newTitle, v.items, v.running, v.statusText, v.execGen);
      title = newTitle;
    }
    notifyListeners();
    return true;
  }

  /// Pin / unpin from the drawer. Same PATCH receipt as rename/archive;
  /// the local list re-sorts immediately so the row jumps where it belongs.
  Future<bool> pinSession(String id, bool pinned) async {
    try {
      await mutateSession(id, 'pin', {'pinned': pinned});
    } catch (e) {
      _flash(pinned ? '无法置顶：$e' : '无法取消置顶：$e');
      return false;
    }
    sessions = orderSessions([
      for (final s in sessions) if (s.id == id) s.copyWith(pinned: pinned) else s
    ]);
    notifyListeners();
    return true;
  }

  /// Archive from the drawer: the row drops out of the live picker feed and
  /// stays in the server's stored history.
  Future<bool> archiveSession(String id, bool archived) async {
    try {
      await mutateSession(id, 'archive', {'archived': archived});
    } catch (e) {
      _flash('无法归档：$e');
      return false;
    }
    sessions.removeWhere((s) => s.id == id);
    active.removeWhere((a) => a.id == id || a.key == id);
    notifyListeners();
    return true;
  }

  /// Delete a stored conversation from the drawer (retires it on the gateway).
  Future<bool> deleteSession(String id) async {
    try {
      await _deleteOne(id);
    } catch (e) {
      _flash('无法删除：$e');
      return false;
    }
    sessions.removeWhere((s) => s.id == id);
    active.removeWhere((a) => a.id == id || a.key == id);
    _views.remove(id);
    if (storedId == id) {
      // The conversation is gone server-side: back out of the open chat instead
      // of leaving a dead transcript behind.
      storedId = null;
      sid = null;
      items.clear();
      pending = null;
      running = false;
      title = '新建会话';
    }
    notifyListeners();
    return true;
  }

  /// Bulk pin/unpin: one mutate per id (each has its own revision fence),
  /// then a single re-sort. Returns the ids that failed so the UI can say so.
  Future<List<String>> pinSessions(Iterable<String> ids, bool pinned) async {
    final failed = <String>[];
    for (final id in ids) {
      try {
        await mutateSession(id, 'pin', {'pinned': pinned});
      } catch (_) {
        failed.add(id);
      }
    }
    final done = ids.where((id) => !failed.contains(id)).toSet();
    sessions = orderSessions([
      for (final s in sessions) done.contains(s.id) ? s.copyWith(pinned: pinned) : s
    ]);
    notifyListeners();
    return failed;
  }

  /// Bulk archive: rows leave the drawer list, history stays on the gateway.
  Future<List<String>> archiveSessions(Iterable<String> ids) async {
    final failed = <String>[];
    for (final id in ids) {
      try {
        await mutateSession(id, 'archive', {'archived': true});
      } catch (_) {
        failed.add(id);
      }
    }
    final done = ids.where((id) => !failed.contains(id)).toSet();
    sessions.removeWhere((s) => done.contains(s.id));
    active.removeWhere((a) => done.contains(a.id) || done.contains(a.key));
    notifyListeners();
    if (failed.isNotEmpty) await refreshSessions();
    return failed;
  }

  /// Bulk delete: permanent on the gateway, so the open chat backs out if it
  /// was one of the removed rows.
  Future<List<String>> deleteSessions(Iterable<String> ids) async {
    final failed = <String>[];
    for (final id in ids) {
      try {
        await _deleteOne(id);
      } catch (_) {
        failed.add(id);
      }
    }
    final done = ids.where((id) => !failed.contains(id)).toSet();
    sessions.removeWhere((s) => done.contains(s.id));
    active.removeWhere((a) => done.contains(a.id) || done.contains(a.key));
    for (final id in done) {
      _views.remove(id);
    }
    if (storedId != null && done.contains(storedId)) {
      storedId = null;
      sid = null;
      items.clear();
      pending = null;
      running = false;
      title = '新建会话';
    }
    notifyListeners();
    if (failed.isNotEmpty) await refreshSessions();
    return failed;
  }

  /// REST delete refuses some rows the store still lists (e.g. an API-server
  /// session the gateway's authority has no binding for). The gateway's own
  /// session.delete removes the row directly, so retry through it before
  /// telling the user the delete failed.
  Future<void> _deleteViaGateway(String id) async {
    final r = await gw.call('session.delete', _sp(id, {'session_id': id}));
    if (r is Map && r['deleted'] != null) return;
    throw '服务器未删除该会话';
  }

  Future<void> _deleteOne(String id) async {
    try {
      await mutateSession(id, 'delete', {});
    } catch (_) {
      await _deleteViaGateway(id);
    }
  }

  Future<void> interrupt() async {
    if (sid == null) return;
    await gw.call('session.interrupt', _sp(sid, {'session_id': sid, if (execGen != null) 'execution_generation': execGen}))
        .catchError((_) => null);
  }

  void answer(Object? result) {
    final p = pending;
    if (p == null) return;
    gw.respond(p.id, result);
    pending = null;
    notifyListeners();
  }

  void _onRequest(Map<String, dynamic> msg) {
    final method = '${msg['method']}';
    final params = Map<String, dynamic>.from(msg['params'] as Map? ?? {});
    if (method != 'approval' && method != 'clarify') {
      gw.respondError(msg['id'] as Object, '手机 App 不支持此操作');
      return;
    }
    if (params['session_id'] != null && params['session_id'] != sid) return;
    pending = PendingRequest(msg['id'] as Object, method, params);
    H.attention();
    Notify.i.ask(
      title: title.isEmpty ? '会话' : title,
      body: method.contains('approval') ? '需要你批准运行命令' : '有一个问题在等你的回答',
      session: storedId,
    );
    notifyListeners();
  }

  ChatItem? _streamTarget() {
    if (items.isNotEmpty && items.last.kind == 'assistant') return items.last;
    return null;
  }

  /// Whether the current turn (items after the last user message) already
  /// shows a thinking block.
  bool _turnHasThinking() {
    for (final it in items.reversed) {
      if (it.kind == 'user') return false;
      if (it.kind == 'thinking') return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- background
  // Live background work for the open session (desktop parity): the gateway's
  // process registry plus delegated subagents, merged into one strip above the
  // composer so a long-running job is visible while the turn itself is idle.

  final background = <BackgroundActivity>[];
  Duration backgroundLingerSuccess = const Duration(seconds: 6);
  Duration backgroundLingerFailure = const Duration(seconds: 20);

  final _dismissed = <String>{};
  final _linger = <String, Timer>{};
  bool _bgBusy = false;

  int get runningBackground => background.where((b) => b.running).length;

  BackgroundActivity? _bgRow(String id) {
    for (final row in background) {
      if (row.id == id) return row;
    }
    return null;
  }

  BackgroundActivity _bgUpsert(String id, String kind, String title) {
    final existing = _bgRow(id);
    if (existing != null) return existing;
    final created = BackgroundActivity(id: id, kind: kind, title: title);
    background.add(created);
    return created;
  }

  void clearBackground() {
    for (final t in _linger.values) {
      t.cancel();
    }
    _linger.clear();
    _dismissed.clear();
    background.clear();
    notifyListeners();
  }

  /// Finished rows clear themselves so the strip only ever holds live work.
  /// Failures linger longer so the exit code stays readable; a row that goes
  /// back to running cancels its pending clear.
  void _armLinger(BackgroundActivity row) {
    if (row.running) {
      _linger.remove(row.id)?.cancel();
      return;
    }
    if (_linger.containsKey(row.id)) return;
    final delay = row.state == BackgroundState.failed ? backgroundLingerFailure : backgroundLingerSuccess;
    _linger[row.id] = Timer(delay, () {
      _linger.remove(row.id);
      background.removeWhere((b) => b.id == row.id);
      notifyListeners();
    });
  }

  void _appendOutput(String processId, String chunk) {
    if (processId.isEmpty || chunk.isEmpty || _dismissed.contains(processId)) return;
    final row = _bgUpsert(processId, 'process', '后台进程');
    row.state = BackgroundState.running;
    _linger.remove(processId)?.cancel();
    row.detail = '${row.detail}$chunk';
    if (row.detail.length > backgroundDetailLimit) {
      row.detail = row.detail.substring(row.detail.length - backgroundDetailLimit);
    }
  }

  /// Poll the session's process registry and subagent list. Single-flight: a
  /// slow poll must never stack behind the next timer tick.
  String _bgSig() => background
      .map((b) => '${b.id}|${b.kind}|${b.title}|${b.subtitle}|${b.state.name}|'
          '${b.detail.length}|${b.toolCount}|${b.model}|${b.exitCode}')
      .join('\n');

  Future<void> refreshBackground() async {
    final id = _sid;
    if (id == null || _bgBusy) return;
    _bgBusy = true;
    var changed = false;
    try {
      final results = await Future.wait([
        gw.call('process.list', _sp(id, {'session_id': id})),
        gw.call('subagent.list', _sp(id, {'session_id': id})),
      ]);
      if (_sid != id) return;
      final before = _bgSig();
      _reconcileProcesses((results[0] as Map?)?['processes'] as List? ?? const []);
      _reconcileSubagents((results[1] as Map?)?['subagents'] as List? ?? const []);
      changed = _bgSig() != before;
    } catch (_) {
      // Transient socket loss, or a backend without these RPCs: keep the
      // event-fed rows and let the next poll retry.
    } finally {
      _bgBusy = false;
    }
    // Same story as refreshBots: a 6 s poll that changed nothing must not
    // rebuild the transcript.
    if (changed) notifyListeners();
  }

  void _reconcileProcesses(List rows) {
    final reported = <String>{};
    for (final raw in rows) {
      if (raw is! Map) continue;
      final p = raw.cast<String, dynamic>();
      final id = '${p['session_id'] ?? ''}';
      if (id.isEmpty) continue;
      reported.add(id);
      if (_dismissed.contains(id)) continue;
      final status = '${p['status'] ?? 'running'}';
      final exit = (p['exit_code'] as num?)?.toInt();
      final row = _bgUpsert(id, 'process', BackgroundActivity.firstLine('${p['command'] ?? ''}'));
      final title = BackgroundActivity.firstLine('${p['command'] ?? ''}');
      if (title.isNotEmpty) row.title = title;
      row.exitCode = exit;
      row.state = BackgroundActivity.stateForProcess(status, exit);
      final tail = '${p['output_tail'] ?? ''}';
      if (row.detail.isEmpty && tail.isNotEmpty) row.detail = tail;
      _armLinger(row);
    }
    // Dismissals only need remembering while the registry still reports the id.
    _dismissed.removeWhere((id) => !reported.contains(id));
  }

  void _reconcileSubagents(List rows) {
    for (final raw in rows) {
      if (raw is! Map) continue;
      final s = raw.cast<String, dynamic>();
      final id = '${s['subagent_id'] ?? ''}';
      if (id.isEmpty || _dismissed.contains(id)) continue;
      final goal = '${s['goal'] ?? ''}'.trim();
      final row = _bgUpsert(id, 'subagent', goal.isEmpty ? '子任务' : goal);
      if (goal.isNotEmpty) row.title = goal;
      final model = '${s['model'] ?? ''}';
      if (model.isNotEmpty) row.model = model;
      final tools = (s['tool_count'] as num?)?.toInt();
      if (tools != null) row.toolCount = tools;
      final last = '${s['last_tool'] ?? ''}'.trim();
      if (last.isNotEmpty) row.subtitle = last;
      row.state = BackgroundActivity.stateForSubagent('${s['status'] ?? ''}', fallback: row.state);
      _armLinger(row);
    }
  }

  void _onSubagentEvent(String type, Map<String, dynamic> p) {
    final id = '${p['subagent_id'] ?? p['delegation_id'] ?? 'sub-${p['task_index'] ?? 0}'}';
    final goal = '${p['goal'] ?? ''}'.trim();
    final row = _bgUpsert(id, 'subagent', goal.isEmpty ? '子任务' : goal);
    if (goal.isNotEmpty) row.title = goal;
    final model = '${p['model'] ?? ''}';
    if (model.isNotEmpty) row.model = model;
    final tools = (p['tool_count'] as num?)?.toInt();
    if (tools != null) row.toolCount = tools;
    final tool = '${p['tool_name'] ?? ''}'.trim();
    if (tool.isNotEmpty) row.subtitle = tool;
    final preview = '${p['tool_preview'] ?? p['text'] ?? ''}'.trim();
    if (type == 'subagent.thinking' && preview.isNotEmpty) row.subtitle = preview;
    row.state = type == 'subagent.complete'
        ? BackgroundActivity.stateForSubagent('${p['status'] ?? 'completed'}', fallback: BackgroundState.done)
        : BackgroundState.running;
    final summary = '${p['summary'] ?? ''}'.trim();
    if (row.detail.isEmpty && summary.isNotEmpty) row.detail = summary;
    _armLinger(row);
  }

  /// Stop live background work: kill the process, or interrupt the child agent.
  /// The row is dropped only after the server confirms.
  Future<void> stopBackground(String id) async {
    final session = _sid;
    final row = _bgRow(id);
    if (row == null || session == null) return;
    final subagent = row.kind == 'subagent';
    try {
      await gw.call(subagent ? 'subagent.interrupt' : 'process.kill', {
        'session_id': session,
        if (subagent) 'subagent_id': id else 'process_id': id,
      });
    } catch (e) {
      _flash(subagent ? '无法停止子任务：$e' : '无法停止进程：$e');
      return;
    }
    dismissBackground(id);
  }

  /// Hide a finished row. The dismissal is remembered until the registry stops
  /// reporting the id, so a poll in flight cannot resurrect it.
  void dismissBackground(String id) {
    _linger.remove(id)?.cancel();
    _dismissed.add(id);
    background.removeWhere((b) => b.id == id);
    notifyListeners();
  }

  // --- Running state ---------------------------------------------------------
  //
  // Events drive `running`; the 4 s active-list poll only corrects it, and only
  // when it is clearly wrong. The server keeps `running` true for a moment after
  // `message.complete` (and reports `starting` while it builds an agent on a
  // plain resume), so trusting a single poll pinned the chat as running forever.

  /// Clock for the running-state guards (tests move it).
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  DateTime _lastEventAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _turnEndedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _submittedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _idleStreak = 0;
  int _busyStreak = 0;

  void _reconcileRunning(ActiveSession? mine) {
    final now = clock();
    final status = mine?.status ?? '';
    final busy = status == 'working' || status == 'waiting' || status == 'streaming';
    final idle = mine != null && status == 'idle';
    if (busy && !running) {
      _idleStreak = 0;
      if (now.difference(_turnEndedAt) > const Duration(seconds: 8) && ++_busyStreak >= 2) {
        _busyStreak = 0;
        running = true;
        if (statusText.isEmpty) statusText = '工作中...';
      }
    } else if (idle && running) {
      _busyStreak = 0;
      if (now.difference(_lastEventAt) > const Duration(seconds: 6) &&
          now.difference(_submittedAt) > const Duration(seconds: 10) &&
          ++_idleStreak >= 2) {
        _idleStreak = 0;
        _closeThinking();
        running = false;
        statusText = '';
        _turnEndedAt = now;
        final last = items.isNotEmpty ? items.last : null;
        if (last != null && last.kind == 'assistant' && last.text.trim().isEmpty) items.removeLast();
        unawaited(_drainQueue());
      }
    } else {
      _idleStreak = 0;
      _busyStreak = 0;
    }
    // Recovery path: an idle session with a waiting queue drains on its own
    // (covers a missed completion event or a retry that gave up too early).
    if (!running && !submitting && _queueRetry == null && queued.any((q) => q.sessionId == sid)) {
      unawaited(_drainQueue());
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = '${e['type']}';
    // Off by default; a diagnostic build passes --dart-define=HERMES_TRACE_EVENTS=true.
    // Logs the event type only, never the payload.
    if (const bool.fromEnvironment('HERMES_TRACE_EVENTS')) debugPrint('EVT $type');
    final payload = (e['payload'] is Map) ? Map<String, dynamic>.from(e['payload'] as Map) : <String, dynamic>{};
    if (type == 'sessions.changed') {
      _debounceSessions();
      return;
    }
    if (type == 'client.reconnected') {
      final row = storedId;
      if (row != null) {
        openSession(SessionRow(row, title, '', 0, 0, profile: _sessionProfiles[row]));
      }
      return;
    }
    if (type == 'request.cancel') {
      if (pending != null && '${payload['id']}' == '${pending!.id}') {
        pending = null;
        notifyListeners();
      }
      return;
    }
    if (_loading) {
      if (_held.length < 4000) _held.add(e);
      return;
    }
    if (sid == null || e['session_id'] != sid) {
      // A session left running in the background finished: its cached view
      // must not come back as running.
      if (type == 'message.complete' || type == 'error') {
        for (final v in _views.values) {
          if (v.sid == e['session_id']) {
            v.running = false;
            v.statusText = '';
          }
        }
      }
      return;
    }
    _lastEventAt = clock();
    if (e['execution_generation'] is int) execGen = e['execution_generation'] as int;
    if (e['revision'] is int) revision = e['revision'] as int;
    switch (type) {
      case 'agent.terminal.output':
        _appendOutput('${payload['process_id'] ?? ''}', '${payload['chunk'] ?? ''}');
      case 'terminal.close':
        final row = _bgRow('${payload['process_id'] ?? ''}');
        if (row != null && row.running) {
          row.state = BackgroundState.done;
          _armLinger(row);
        }
      case 'subagent.start' || 'subagent.progress' || 'subagent.tool' || 'subagent.thinking' || 'subagent.complete':
        _onSubagentEvent(type, payload);
      case 'background.complete':
        final id = '${payload['task_id'] ?? ''}';
        if (id.isNotEmpty) {
          final row = _bgUpsert(id, 'agent', '后台任务');
          row.state = BackgroundState.done;
          final text = '${payload['text'] ?? ''}'.trim();
          if (text.isNotEmpty) row.detail = text;
          _armLinger(row);
        }
      case 'message.start':
        running = true;
        statusText = '思考中...';
        items.add(ChatItem.assistant('')..ts = _nowTs());
      case 'thinking.delta':
        // Spinner rewrites ("(◔_◔) ruminating...") and provider-wait notices,
        // not reasoning: status line only (desktop does the same). Treating
        // them as transcript thinking split a streaming reply in two.
        running = true;
        final t = '${payload['text'] ?? ''}'.trim();
        if (t.isNotEmpty) statusText = t;
      case 'reasoning.delta':
        running = true;
        statusText = '思考中...';
        final t = '${payload['text'] ?? ''}';
        final last = items.isNotEmpty ? items.last : null;
        if (last != null && last.kind == 'thinking' && !last.done) {
          last.text += t;
        } else {
          // keep an empty assistant placeholder after the thinking block
          if (last != null && last.kind == 'assistant' && last.text.trim().isEmpty) items.removeLast();
          items.add(ChatItem.thinking(t));
        }
      case 'reasoning.available':
        // The full reasoning can arrive after the reply started streaming. It
        // belongs to this turn: skip it when the turn already streamed its
        // thinking, and never append it after the reply (that orphaned the
        // reply, so message.complete then added a second copy).
        final t = '${payload['text'] ?? ''}';
        if (t.isEmpty || _turnHasThinking()) break;
        final block = ChatItem.thinking(t)..done = true;
        final target = _streamTarget();
        if (target != null) {
          items.insert(items.length - 1, block);
        } else {
          items.add(block);
        }
      case 'message.delta':
        _closeThinking();
        statusText = '正在写回复...';
        final t = '${payload['text'] ?? ''}';
        final target = _streamTarget();
        if (target == null) {
          items.add(ChatItem.assistant(t)..ts = _nowTs());
        } else {
          target.text += t;
        }
      case 'message.complete':
        _closeThinking();
        running = false;
        _turnEndedAt = clock();
        statusText = '';
        final text = '${payload['text'] ?? ''}';
        final target = _streamTarget();
        if (target != null) {
          if (text.isNotEmpty) target.text = text;
          if (target.text.trim().isEmpty) items.removeLast();
        } else if (text.isNotEmpty) {
          items.add(ChatItem.assistant(text)..ts = _nowTs());
        }
        _debounceSessions();
        if (queued.isEmpty) {
          H.success();
          final last = items.lastWhere((i) => i.kind == 'assistant', orElse: () => ChatItem.assistant(''));
          Notify.i.done(title: title.isEmpty ? '会话' : title, body: last.text, session: storedId);
        }
        _drainQueue();
      case 'tool.start':
        _closeThinking();
        statusText = '正在运行 ${payload['name'] ?? '工具'}…';
        final ctx = '${payload['context'] ?? payload['preview'] ?? ''}';
        final target = _streamTarget();
        if (target != null && target.text.trim().isEmpty) items.removeLast();
        items.add(ChatItem.tool('${payload['name']}', toolId: '${payload['tool_id']}', detail: ctx, done: false));
      case 'tool.complete':
        // A background spawn usually appears right after its tool returns.
        unawaited(refreshBackground());
        final id = '${payload['tool_id']}';
        for (final it in items.reversed) {
          if (it.kind == 'tool' && it.toolId == id) {
            it.done = true;
            it.duration = (payload['duration_s'] as num?)?.toDouble();
            final s = '${payload['summary'] ?? ''}';
            if (s.isNotEmpty && it.detail.isEmpty) it.detail = s;
            break;
          }
        }
      case 'status.update':
        statusText = '${payload['text'] ?? ''}';
      case 'session.info':
        _applyInfo(payload);
      case 'session.title':
        final t = '${payload['title'] ?? ''}';
        if (t.isNotEmpty) title = t;
      case 'session.taken_over':
        // Another surface pulled this session: any turn here was interrupted and the
        // slot is no longer ours — a new send will offer to pull it back.
        if (storedId != null && '${payload['session_id'] ?? ''}' == storedId) {
          _closeThinking();
          running = false;
          statusText = '';
          items.add(ChatItem.notice(
              '该会话已被拉取到${_surfaceLabel('${payload['by'] ?? ''}')}；要从手机继续，请在发送时再次拉取。'));
        } else {
          return;
        }
      case 'user.steer':
        // A steer/redirect accepted from another surface (desktop/web): echo it
        // into the transcript now instead of only showing it after a reload.
        final t = '${payload['text'] ?? ''}'.trim();
        if (t.isEmpty || _lastUserSays(t)) return;
        _closeThinking();
        items.add(ChatItem.user(t));
      case 'error':
        _closeThinking();
        running = false;
        _turnEndedAt = clock();
        _drainQueue();
        final msg = '${payload['message'] ?? 'Error'}';
        items.add(ChatItem.notice(msg));
        H.error();
        Notify.i.done(title: title.isEmpty ? '会话' : title, body: msg, session: storedId, failed: true);
      default:
        return;
    }
    // Streaming text arrives as a burst of tiny deltas: repainting on every
    // one re-parses the growing markdown many times a second. Coalesce
    // delta-only repaints into ~80 ms batches; any other event repaints now.
    if (type == 'message.delta') {
      _deltaFlush ??= Timer(const Duration(milliseconds: 80), () {
        _deltaFlush = null;
        if (!_disposed) notifyListeners();
      });
      return;
    }
    _deltaFlush?.cancel();
    _deltaFlush = null;
    notifyListeners();
  }

  /// True when the newest user bubble already says [t] — keeps a steer echoed
  /// back by the gateway from duplicating the bubble this device just added.
  bool _lastUserSays(String t) {
    for (final it in items.reversed) {
      if (it.kind == 'user') return it.text.trim() == t;
      if (it.kind == 'assistant') return false;
    }
    return false;
  }

  void _closeThinking() {
    for (final it in items.reversed) {
      if (it.kind == 'thinking' && !it.done) {
        it.done = true;
        it.seconds = DateTime.now().difference(it.started).inSeconds;
      }
    }
  }

  /// A prompt the UI asked to place in the composer (suggestion chips). The
  /// composer consumes it once; nothing is sent until the user presses send.
  String? draftRequest;

  void requestDraft(String text) {
    draftRequest = text;
    notifyListeners();
  }

  /// Quotes [text] into the composer draft (keeps whatever was typed below it).
  void quoteIntoDraft(String text) {
    final body = text.trim();
    if (body.isEmpty) return;
    final quoted = body.split('\n').map((l) => '> $l').join('\n');
    final cur = currentDraft.trimRight();
    requestDraft(cur.isEmpty ? '$quoted\n\n' : '$quoted\n\n$cur\n');
  }

  String? takeDraft() {
    final d = draftRequest;
    draftRequest = null;
    return d;
  }

  Timer? _sessTimer;
  void _debounceSessions() {
    _sessTimer?.cancel();
    _sessTimer = Timer(const Duration(seconds: 2), refreshSessions);
  }

  @override
  void dispose() {
    _disposed = true;
    _tickTimer?.cancel();
    _queueRetry?.cancel();
    _sessTimer?.cancel();
    _contentDebounce?.cancel();
    _deltaFlush?.cancel();
    for (final t in _linger.values) {
      t.cancel();
    }
    _linger.clear();
    _evSub.cancel();
    _rqSub.cancel();
    gw.removeListener(_onLink);
    super.dispose();
  }
}


const _imageHint = '[Examine the attached @image paths with vision_analyze using each path as image_url.]';
const _fileHint = '[Read the attached @file paths with read_file or the appropriate document tool.]';

String _quoteRef(String path) {
  if (!RegExp(r'''[\s\[\]`"']''').hasMatch(path)) return path;
  for (final quote in ['`', '"', "'"]) {
    if (!path.contains(quote)) return '$quote$path$quote';
  }
  throw '文件名包含不支持的引号';
}

String _mimeOf(String ext) => switch (ext) {
      'pdf' => 'application/pdf',
      'txt' || 'md' || 'log' => 'text/plain',
      'csv' => 'text/csv',
      'json' => 'application/json',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'zip' => 'application/zip',
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      'mp4' => 'video/mp4',
      _ => 'application/octet-stream',
    };


final _attachToken = RegExp(r'''@(?:image|file):(?:`([^`\n]+)`|"([^"\n]+)"|'([^'\n]+)'|(\S+))''');

/// `"look\n@image:/p/a.jpg"` -> `("look", ["/p/a.jpg"])`.
(String, List<String>) splitAttachments(String text) {
  // The same file can be named twice — once as the @file: marker the user
  // attached and again inside the server's "--- Attached Context ---" block.
  // Keep one card per path, in first-seen order.
  final files = <String>[];
  for (final m in _attachToken.allMatches(text)) {
    final p = m[1] ?? m[2] ?? m[3] ?? m[4]!;
    if (!files.contains(p)) files.add(p);
  }
  final body = text.replaceAll(_attachToken, '').replaceAll(_imageHint, '').replaceAll(_fileHint, '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return (body, files);
}


/// A session's rendered chat kept across switches.
class _SessionView {
  _SessionView(this.sid, this.title, this.items, this.running, this.statusText, this.execGen);
  final String sid;
  final String title;
  final List<ChatItem> items;
  bool running;
  String statusText;
  int? execGen;
}

/// Epoch seconds "now" for a freshly created transcript item.
double _nowTs() => DateTime.now().millisecondsSinceEpoch / 1000.0;

/// Timestamp of a server message row, in epoch seconds. Accepts epoch
/// seconds, epoch milliseconds and ISO-8601 strings; null when absent.
double? _rowTs(Map m) {
  for (final k in const ['ts', 'timestamp', 'created_at', 'time']) {
    final v = m[k];
    if (v is num) {
      final d = v.toDouble();
      return d > 1e11 ? d / 1000.0 : d;
    }
    if (v is String && v.trim().isNotEmpty) {
      final n = double.tryParse(v);
      if (n != null) return n > 1e11 ? n / 1000.0 : n;
      final dt = DateTime.tryParse(v);
      if (dt != null) return dt.millisecondsSinceEpoch / 1000.0;
    }
  }
  return null;
}

/// Chat items from `session.resume`'s server-projected `messages`.
List<ChatItem> chatItemsFromResume(List? msgs) {
  final out = <ChatItem>[];
  for (final m in msgs ?? const []) {
    final role = m['role'];
    if (role == 'user') {
      final (body, files) = splitAttachments('${m['text'] ?? ''}');
      out.add(ChatItem.user(body)
        ..files = files
        ..ts = _rowTs(m));
    } else if (role == 'assistant') {
      final t = '${m['text'] ?? ''}';
      if (t.trim().isNotEmpty) out.add(ChatItem.assistant(t)..ts = _rowTs(m));
    } else if (role == 'tool') {
      out.add(ChatItem.tool('${m['name']}', detail: '${m['context'] ?? ''}'));
    }
  }
  return out;
}

String _contentText(Object? content) {
  if (content is String) return content;
  if (content is List) {
    return [
      for (final p in content)
        if (p is Map && p['type'] == 'text') '${p['text'] ?? ''}'
    ].join('\n');
  }
  return content == null ? '' : '$content';
}

const _skillPrefix = '[IMPORTANT: The user has invoked the ';

/// `/skill instruction` for a slash-skill-expanded user turn, as the user typed it.
String? _skillInvocation(String text) {
  if (!text.startsWith(_skillPrefix)) return null;
  final name = RegExp(r'"([^"]*)"').firstMatch(text.substring(_skillPrefix.length - 1))?.group(1)?.trim() ?? '';
  final label = name.startsWith('/') ? name : '/$name';
  String? instruction;
  if (text.contains(' skill bundle,')) {
    final i = text.indexOf('\nUser instruction: ');
    if (i >= 0) {
      final rest = text.substring(i + '\nUser instruction: '.length);
      final j = rest.indexOf('\n\n[Loaded as part of the ');
      instruction = (j >= 0 ? rest.substring(0, j) : rest).trim();
    }
  } else {
    const marker = 'The user has provided the following instruction alongside the skill invocation: ';
    final i = text.lastIndexOf(marker);
    if (i >= 0) {
      final rest = text.substring(i + marker.length);
      final j = rest.indexOf('\n\n[Runtime note:');
      instruction = (j >= 0 ? rest.substring(0, j) : rest).trim();
    }
  }
  if (name.isEmpty) return instruction;
  return (instruction == null || instruction.isEmpty) ? label : '$label $instruction';
}

String _steerText(String text) {
  final lines = text.split('\n').where((l) {
    final t = l.trim();
    return !(t.startsWith('[OUT-OF-BAND') || t.startsWith('[/OUT-OF-BAND'));
  });
  return lines.join('\n').trim();
}

String _toolPreview(Map args) {
  for (final k in const ['command', 'path', 'file_path', 'query', 'url', 'pattern', 'goal', 'name', 'action', 'image_url', 'urls']) {
    final v = args[k];
    if (v == null) continue;
    final t = (v is List ? v.join(', ') : '$v').split('\n').first.trim();
    if (t.isNotEmpty) return t.length > 80 ? '${t.substring(0, 79)}…' : t;
  }
  final code = args['code'];
  if (code is String && code.trim().isNotEmpty) {
    final t = code.trim().split('\n').first;
    return t.length > 80 ? '${t.substring(0, 79)}…' : t;
  }
  return '';
}

/// Chat items from the REST transcript page (`/api/sessions/{id}/messages`):
/// raw stored rows, filtered the way the server's resume projection does.
List<ChatItem> chatItemsFromRest(List<Map<String, dynamic>> rows) {
  final out = <ChatItem>[];
  final calls = <String, (String, Map)>{};
  for (final m in rows) {
    final role = '${m['role'] ?? ''}';
    final kind = m['display_kind'] as String?;
    if (kind == 'hidden' || kind == 'model_switch' || kind == 'auto_continue') continue;
    final display = m['display_content'];
    // A steer row carries the user's own words in display_content (the stored
    // content is the model-facing OUT-OF-BAND marker). Compaction summaries
    // also carry display_content and are skipped — their kind is cleared.
    if (display != null && kind != 'steer') continue; // compaction summary
    final text = _contentText(kind == 'steer' ? (display ?? m['content']) : m['content']);
    if (role == 'user') {
      if (kind == 'process_complete' || kind == 'async_delegation_complete') {
        final meta = m['display_metadata'];
        final shown = meta is Map ? '${meta['display_text'] ?? ''}'.split('\n').first.trim() : '';
        if (shown.isNotEmpty) out.add(ChatItem.notice(shown)..ts = _rowTs(m));
        continue;
      }
      if (text.trimLeft().startsWith('[System:') || text.trimLeft().startsWith('[System note:')) continue;
      final shown = kind == 'steer' ? _steerText(text) : (_skillInvocation(text) ?? text);
      final (body, files) = splitAttachments(shown);
      out.add(ChatItem.user(body)
        ..files = files
        ..ts = _rowTs(m));
    } else if (role == 'assistant') {
      for (final tc in (m['tool_calls'] as List? ?? const [])) {
        if (tc is! Map) continue;
        final fn = tc['function'];
        final id = '${tc['id'] ?? ''}';
        if (fn is! Map || id.isEmpty) continue;
        Map args = const {};
        try {
          final a = fn['arguments'];
          args = a is Map ? a : (jsonDecode('${a ?? '{}'}') as Map? ?? const {});
        } catch (e) { AppLog.i.write('store.toolArgs', e); }
        calls[id] = ('${fn['name'] ?? 'tool'}', args);
      }
      if (kind == 'failed_turn') {
        if (text.trim().isNotEmpty) out.add(ChatItem.notice(text.trim())..ts = _rowTs(m));
        continue;
      }
      if (text.trim().isNotEmpty) out.add(ChatItem.assistant(text)..ts = _rowTs(m));
    } else if (role == 'tool') {
      final call = calls['${m['tool_call_id'] ?? ''}'];
      final name = call?.$1 ?? '${m['tool_name'] ?? 'tool'}';
      out.add(ChatItem.tool(name, detail: call == null ? '' : _toolPreview(call.$2)));
    }
  }
  return out;
}

/// The in-flight turn from `session.resume` (`inflight`): the prompt that
/// started it and the reply streamed so far, so live deltas continue it.
void appendInflight(List<ChatItem> items, Object? inflight) {
  if (inflight is! Map) return;
  final user = '${inflight['user'] ?? ''}'.trim();
  if (user.isNotEmpty) {
    final lastUser = items.lastWhere((i) => i.kind == 'user', orElse: () => ChatItem.notice(''));
    final (body, _) = splitAttachments(_skillInvocation(user) ?? user);
    if (lastUser.text.trim() != body.trim()) {
      final (b, files) = splitAttachments(_skillInvocation(user) ?? user);
      items.add(ChatItem.user(b)..files = files);
    }
  }
  final assistant = '${inflight['assistant'] ?? ''}';
  if (assistant.trim().isNotEmpty) items.add(ChatItem.assistant(assistant));
}


/// One rendered row of the transcript.
sealed class ChatRow {
  const ChatRow();
}

/// A single message / step.
class ItemRow extends ChatRow {
  const ItemRow(this.item);
  final ChatItem item;
}

/// A collapsed run of consecutive tool/thinking steps ("已处理 N 个操作").
class StepGroupRow extends ChatRow {
  const StepGroupRow(this.steps);
  final List<ChatItem> steps;
  bool get allDone => steps.every((s) => s.done);
  /// Total reported seconds across the steps (0 when the server sent none).
  double get seconds => steps.fold(0.0, (a, s) => a + (s.duration ?? (s.seconds?.toDouble() ?? 0)));
}

/// A centered time separator between turns.
class TimeRow extends ChatRow {
  const TimeRow(this.ts);
  final DateTime ts;
}

/// Minutes of silence before a new time separator is inserted.
const chatTimeGap = 10 * 60.0;

bool _isStep(ChatItem it) => it.kind == 'tool' || it.kind == 'thinking';

/// Turns the flat item list into display rows: runs of two or more
/// consecutive steps fold into a [StepGroupRow], and user/assistant/notice
/// turns get a [TimeRow] in front when their timestamp is known and at least
/// [chatTimeGap] seconds have passed since the previous known timestamp.
List<ChatRow> layoutChatRows(List<ChatItem> items) {
  final out = <ChatRow>[];
  double? last;
  var i = 0;
  while (i < items.length) {
    final it = items[i];
    if (_isStep(it)) {
      var j = i;
      while (j < items.length && _isStep(items[j])) {
        j++;
      }
      final run = items.sublist(i, j);
      out.add(run.length >= 2 ? StepGroupRow(run) : ItemRow(run.first));
      i = j;
      continue;
    }
    final ts = it.ts;
    if (ts != null && (last == null || ts - last >= chatTimeGap)) {
      out.add(TimeRow(DateTime.fromMillisecondsSinceEpoch((ts * 1000).round())));
    }
    if (ts != null) last = ts;
    out.add(ItemRow(it));
    i++;
  }
  return out;
}

/// Cheap fingerprint of the row layout inputs (kinds + timestamps). Streaming
/// text edits do not change it, so a memoised layout can be reused while a
/// reply grows.
int chatRowsSignature(List<ChatItem> items) {
  var h = items.length;
  for (final it in items) {
    h = 0x1fffffff & (h * 31 + it.kind.hashCode);
    final ts = it.ts;
    if (ts != null) h = 0x1fffffff & (h * 31 + ts.round());
  }
  return h;
}

/// A file, image or link produced or attached in this session.
class SessionArtifact {
  const SessionArtifact(this.path, this.kind);
  final String path;
  final String kind; // image | file | link
  String get name {
    final clean = path.split('?').first;
    final base = clean.split('/').where((s) => s.isNotEmpty).lastOrNull ?? clean;
    try {
      return Uri.decodeComponent(base);
    } catch (e) {
      AppLog.i.write('artifact.name', e);
      return base;
    }
  }
}

const _imgExt = ['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.heic'];
String _artKind(String p) {
  final low = p.split('?').first.toLowerCase();
  if (low.startsWith('http://') || low.startsWith('https://')) return 'link';
  if (_imgExt.any(low.endsWith)) return 'image';
  return 'file';
}

/// Everything worth re-opening from this session, in first-seen order:
/// user attachments, images the reply embeds, and APK/download links the
/// agent posted. Deduplicated.
List<SessionArtifact> collectArtifacts(List<ChatItem> items) {
  final seen = <String>{};
  final out = <SessionArtifact>[];
  void add(String p) {
    final v = p.trim();
    if (v.isEmpty || !seen.add(v)) return;
    out.add(SessionArtifact(v, _artKind(v)));
  }

  for (final it in items) {
    if (it.kind == 'user') {
      for (final f in it.files) {
        add(f);
      }
    } else if (it.kind == 'assistant') {
      final (body, media) = splitMedia(it.text);
      for (final m in media) {
        add(m);
      }
      for (final u in apkAttachmentUrls(body)) {
        add(u.toString());
      }
    }
  }
  return out;
}
