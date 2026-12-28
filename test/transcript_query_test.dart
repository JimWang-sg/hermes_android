import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';

/// The transcript route defaults to the "active" view, which after a
/// compaction only holds the rows written since it — long sessions then look
/// like they start mid-way and 加载更早消息 has nothing to fetch. The app must
/// always ask for include_compacted=true.
void main() {
  late HttpServer srv;
  late List<Map<String, String>> queries;

  setUp(() async {
    HttpOverrides.global = null;
    queries = [];
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((req) async {
      queries.add(req.uri.queryParameters);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'messages': [
          {'id': 1, 'role': 'user', 'content': 'hi'},
        ],
        'pagination': {'has_more': true, 'next_cursor': 'c1'},
      }));
      await req.response.close();
    });
  });

  tearDown(() => srv.close(force: true));

  test('sessionMessagesPage asks for compacted history and forwards the cursor', () async {
    final api = HermesApi('http://127.0.0.1:${srv.port}', 'u', 'p', 'hermes_session_test=1');
    final first = await api.sessionMessagesPage('local-abc');
    expect(first.hasMore, isTrue);
    expect(first.nextCursor, 'c1');
    await api.sessionMessagesPage('local-abc', before: first.nextCursor);
    expect(queries.length, 2);
    expect(queries[0]['include_compacted'], 'true');
    expect(queries[1]['include_compacted'], 'true');
    expect(queries[1]['before_cursor'], 'c1');
  });
}
