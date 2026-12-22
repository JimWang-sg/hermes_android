import 'dart:convert';
import 'log.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// One saved gateway (server) the app can talk to.
class Conn {
  Conn({required this.id, required this.name, required this.url, required this.user, required this.pass, List<String> urls = const []})
      : urls = [...urls];

  final String id;
  String name;
  String url;
  String user;
  String pass;

  /// Extra addresses tried in order when [url] is unreachable (LAN / Tailscale
  /// / public tunnel), so leaving the house does not need a manual switch.
  final List<String> urls;

  Map<String, dynamic> indexEntry() => {
        'id': id,
        'name': name,
        'url': url,
        'user': user,
        if (urls.isNotEmpty) 'urls': urls,
      };
}

/// A gateway draft decoded from a pasted pairing invite.
class InviteDraft {
  InviteDraft({required this.name, required this.urls, required this.user});
  final String name;
  final List<String> urls;
  final String user;
}

/// Splits a multi-route address field (newlines, commas, spaces, semicolons)
/// into normalized base URLs.
List<String> parseRoutes(String raw) => raw
    .split(RegExp(r'[\s,，;；]+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .map(Connections.normalizeUrl)
    .toList();

/// Parses a pasted invite: `hermes://pair?payload=<base64url json>` or the bare
/// JSON object `{"hermes":3,"name":"…","urls":[…],"user":"…"}`. `endpoints`
/// entries may be strings or objects carrying `url` / `api.url`.
InviteDraft? parseInvite(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('hermes://')) {
    final u = Uri.tryParse(s);
    final p = u?.queryParameters['payload'];
    if (p == null || p.isEmpty) return null;
    try {
      s = utf8.decode(base64Url.decode(base64Url.normalize(p)));
    } catch (_) {
      return null;
    }
  }
  if (!s.startsWith('{')) return null;
  try {
    final j = jsonDecode(s);
    if (j is! Map) return null;
    final urls = <String>[];
    void add(dynamic v) {
      if (v is String && v.trim().isNotEmpty) urls.add(v.trim());
    }

    add(j['url']);
    final list = j['urls'];
    if (list is List) list.forEach(add);
    final eps = j['endpoints'];
    if (eps is List) {
      for (final e in eps) {
        if (e is String) {
          add(e);
        } else if (e is Map) {
          add(e['url']);
          final api = e['api'];
          if (api is String) add(api);
          if (api is Map) add(api['url'] ?? api['base_url']);
        }
      }
    }
    if (urls.isEmpty) return null;
    final seen = <String>{};
    final out = [for (final u in urls) if (seen.add(u)) u];
    return InviteDraft(
      name: '${j['name'] ?? j['host'] ?? ''}',
      urls: out,
      user: '${j['user'] ?? j['username'] ?? ''}',
    );
  } catch (_) {
    return null;
  }
}

/// Key-value seam: the app uses the platform keychain; widget tests inject a
/// plain in-memory implementation so no platform channel is needed.
abstract class ConnKv {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SecureConnKv implements ConnKv {
  const SecureConnKv();
  static const _s = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String? value) => _s.write(key: key, value: value);
}

class MemoryConnKv implements ConnKv {
  final Map<String, String?> m = {};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      m.remove(key);
    } else {
      m[key] = value;
    }
  }
}

/// Display name of the active gateway ('' when none is saved). A notifier so
/// the chat header can show the name without awaiting storage on every build.
final ValueNotifier<String> gatewayName = ValueNotifier<String>('');

/// Re-reads the active gateway's name into [gatewayName]. Call after login,
/// a gateway switch, or an edit that saved a new name.
Future<void> refreshGatewayName() async {
  try {
    final c = await Connections.instance.active();
    if (c == null) {
      gatewayName.value = '';
      return;
    }
    final n = c.name.trim();
    gatewayName.value = n.isEmpty ? Connections.defaultName(c.url) : n;
  } catch (e) {
    AppLog.i.write('connections.name', e);
  }
}

/// Saved gateways: one index list plus a password per entry, in the same
/// keychain the login already used. Storage failures never throw upward; the
/// worst case is an empty list.
class Connections {
  Connections(this.kv);

  /// Swap in tests via [Connections.instance] before pumping widgets.
  static Connections instance = Connections(const SecureConnKv());

  final ConnKv kv;

  static const _index = 'conn.index';
  static const _active = 'conn.active';
  static String _pk(String id, String f) => 'conn.$id.$f';

  static String newId() => 'c${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  Future<String?> activeId() async {
    try {
      return await kv.read(_active);
    } catch (_) {
      return null;
    }
  }

  Future<List<Conn>> list() async {
    try {
      final raw = await kv.read(_index);
      if (raw == null || raw.isEmpty) return [];
      final arr = jsonDecode(raw);
      if (arr is! List) return [];
      final out = <Conn>[];
      for (final e in arr) {
        if (e is! Map) continue;
        final id = '${e['id'] ?? ''}';
        if (id.isEmpty) continue;
        final extra = e['urls'] is List ? (e['urls'] as List).map((x) => '$x').where((x) => x.isNotEmpty).toList() : <String>[];
        out.add(Conn(
          id: id,
          name: '${e['name'] ?? ''}',
          url: '${e['url'] ?? ''}',
          user: '${e['user'] ?? ''}',
          pass: await kv.read(_pk(id, 'pass')) ?? '',
          urls: extra,
        ));
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeIndex(List<Conn> all) =>
      kv.write(_index, jsonEncode(all.map((c) => c.indexEntry()).toList()));

  Future<void> setActive(String id) async {
    try {
      await kv.write(_active, id);
    } catch (e) { AppLog.i.write('connections.setActive', e); }
  }

  Future<void> upsert(Conn c) async {
    try {
      final all = await list();
      final i = all.indexWhere((e) => e.id == c.id);
      if (i >= 0) {
        all[i] = c;
      } else {
        all.add(c);
      }
      await kv.write(_pk(c.id, 'pass'), c.pass);
      await _writeIndex(all);
    } catch (e) { AppLog.i.write('connections.upsert', e); }
  }

  Future<void> remove(String id) async {
    try {
      final all = await list();
      all.removeWhere((e) => e.id == id);
      await kv.write(_pk(id, 'pass'), null);
      await _writeIndex(all);
      if (await activeId() == id) {
        await kv.write(_active, all.isEmpty ? null : all.first.id);
      }
    } catch (e) { AppLog.i.write('connections.remove', e); }
  }

  Future<Conn?> active() async {
    final id = await activeId();
    if (id == null) return null;
    for (final c in await list()) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Older app versions stored a single url/user/pass; adopt it as the first
  /// saved gateway so an upgrade keeps its login.
  Future<Conn?> adoptLegacy() async {
    try {
      if ((await list()).isNotEmpty) return null;
      final url = await kv.read('url');
      final user = await kv.read('user');
      final pass = await kv.read('pass');
      if (url == null || url.isEmpty || user == null || pass == null) return null;
      final c = Conn(id: newId(), name: defaultName(url), url: url, user: user, pass: pass);
      await upsert(c);
      await setActive(c.id);
      return c;
    } catch (_) {
      return null;
    }
  }

  /// `100.64.0.1:9131` (bare host) and `http://host` get the plain-HTTP
  /// default port; `https://…` without a port stays as-is (standard 443).
  static String normalizeUrl(String raw) {
    var base = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return base;
    if (!RegExp(r'^https?://').hasMatch(base)) base = 'http://$base';
    final uri = Uri.tryParse(base);
    if (uri == null) return base;
    if (!uri.hasPort && uri.scheme == 'http') base = '$base:9131';
    return base;
  }

  /// Name to store for a gateway: an explicit edit wins, else the existing
  /// name, else the host. Blank input never wipes a saved name.
  static String nameFor({String? wanted, String? prior, required String url}) {
    final w = (wanted ?? '').trim();
    if (w.isNotEmpty) return w;
    final p = (prior ?? '').trim();
    if (p.isNotEmpty) return p;
    return defaultName(url);
  }

  static String defaultName(String url) {
    final h = Uri.tryParse(url)?.host ?? '';
    return h.isEmpty ? '网关' : h;
  }

  /// True when [host] is loopback, RFC1918, CGNAT (Tailscale), link-local,
  /// IPv6 ULA or a `.local` / `.ts.net` name: the places plain http is fine.
  static bool isPrivateHost(String host) {
    final h = host.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (h.isEmpty) return false;
    if (h == 'localhost' || h == '::1' || h.endsWith('.local') || h.endsWith('.ts.net')) return true;
    final ip = RegExp(r'^([0-9]{1,3})[.]([0-9]{1,3})[.]([0-9]{1,3})[.]([0-9]{1,3})$').firstMatch(h);
    if (ip == null) return RegExp(r'^(f[cd][0-9a-f]{2}:|fe[89ab][0-9a-f]:)').hasMatch(h);
    final a = int.parse(ip.group(1)!), b = int.parse(ip.group(2)!);
    if (a == 0 || a == 10 || a == 127) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 100 && b >= 64 && b <= 127) return true;
    if (a == 169 && b == 254) return true;
    return false;
  }

  /// Returns an error message when [baseUrl] would send credentials over plain
  /// http to a non-private host; null otherwise.
  static String? cleartextProblem(String baseUrl) {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.scheme != 'http') return null;
    if (isPrivateHost(uri.host)) return null;
    return '不能用明文 http 连接公网地址 ${uri.host}，请改用 https 或内网/Tailscale 地址。';
  }
}
