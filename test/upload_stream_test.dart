import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

/// Minimal gateway HTTP stub: records each multipart upload body (latin1 keeps
/// the binary payload searchable), answers the two upload routes and the login.
class _StubServer {
  _StubServer._(this._server) {
    _server.listen(_handle);
  }
  final HttpServer _server;
  final uploads = <({String path, String body, String contentType})>[];
  int failUploads = 0; // 500 the next N upload attempts
  int rejectOnce = 0; // 401 the next N upload attempts (forces a re-login)
  int logins = 0;
  String? lastCookie;

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start() async =>
      _StubServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  Future<void> _handle(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
    }
    final text = latin1.decode(builder.takeBytes());
    if (req.uri.path == '/auth/password-login') {
      logins++;
      req.response
        ..statusCode = 200
        ..headers.add('set-cookie', 'hermes_session_test=abc; Path=/; HttpOnly')
        ..write('{"ok":true}');
      await req.response.close();
      return;
    }
    if (req.uri.path == '/api/chat/file-upload' || req.uri.path == '/api/files/upload-stream') {
      if (rejectOnce > 0) {
        rejectOnce--;
        req.response
          ..statusCode = 401
          ..write('{"detail":"unauthorized"}');
        await req.response.close();
        return;
      }
      if (failUploads > 0) {
        failUploads--;
        req.response
          ..statusCode = 500
          ..write('{"detail":"boom"}');
        await req.response.close();
        return;
      }
      uploads.add(
          (path: req.uri.path, body: text, contentType: req.headers.contentType?.toString() ?? ''));
      lastCookie = req.headers.value('cookie');
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json;
      if (req.uri.path == '/api/chat/file-upload') {
        req.response.write(jsonEncode({
          'ok': true,
          'path': '/home/ubuntu/.hermes/uploads/web-abc-attachment.pdf',
          'size': 1,
          'staged_upload': {
            'profile_home': '/home/ubuntu/.hermes',
            'path': '/home/ubuntu/.hermes/uploads/web-abc-attachment.pdf',
          },
        }));
      } else {
        req.response.write(jsonEncode({'ok': true, 'path': '/tmp/x'}));
      }
      await req.response.close();
      return;
    }
    req.response
      ..statusCode = 404
      ..write('{}');
    await req.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _StubServer srv;
  late Directory dir;
  late File file;
  late List<int> payload;

  setUp(() async {
    // flutter_test installs a mock HttpClient that answers every request with
    // 400; these tests talk to a real loopback HttpServer, so drop the mock.
    HttpOverrides.global = null;
    srv = await _StubServer.start();
    dir = await Directory.systemTemp.createTemp('upload_stream_test');
    file = File('${dir.path}/big.bin');
    payload = List<int>.generate(400 * 1024, (i) => 65 + (i % 26));
    await file.writeAsBytes(payload);
  });

  tearDown(() async {
    await srv.close();
    await dir.delete(recursive: true);
  });

  test('chatFileUpload streams the file as multipart with progress', () async {
    final api = HermesApi(srv.url, 'u', 'p', 'hermes_session_test=1');
    final progress = <int>[];
    final r = await api.chatFileUpload(
      open: file.openRead,
      length: payload.length,
      filename: '报告.pdf',
      onProgress: (sent, total) => progress.add(sent),
    );
    expect(r['staged_upload'], isA<Map>());
    final up = srv.uploads.single;
    expect(up.path, '/api/chat/file-upload');
    expect(up.contentType, startsWith('multipart/form-data; boundary='));
    expect(up.body, contains('name="file"'));
    // Part headers must stay ASCII (strict HTTP parsers 400 on raw UTF-8);
    // the real name rides the file.attach `name` param instead.
    expect(up.body, contains('filename="_.pdf"'));
    expect(up.body.length, greaterThan(payload.length));
    expect(srv.lastCookie, 'hermes_session_test=1');
    expect(progress, isNotEmpty);
    expect(progress.last, payload.length);
  });

  test('fsUploadStream sends path and overwrite as multipart fields', () async {
    final api = HermesApi(srv.url, 'u', 'p', 'hermes_session_test=1');
    await api.fsUploadStream('/home/ubuntu/outbox/big.bin',
        open: file.openRead, length: payload.length, filename: 'big.bin', overwrite: true);
    final up = srv.uploads.single;
    expect(up.path, '/api/files/upload-stream');
    expect(up.body, contains('name="path"'));
    expect(up.body, contains('/home/ubuntu/outbox/big.bin'));
    expect(up.body, contains('name="overwrite"'));
    expect(up.body, contains('true'));
    expect(up.body, contains('filename="big.bin"'));
  });

  test('fsUpload keeps the bytes API but posts multipart, not base64 JSON', () async {
    final api = HermesApi(srv.url, 'u', 'p', 'hermes_session_test=1');
    await api.fsUpload('/home/ubuntu/outbox/note.txt', [1, 2, 3, 4]);
    final up = srv.uploads.single;
    expect(up.path, '/api/files/upload-stream');
    expect(up.body, contains('name="overwrite"'));
    expect(up.body, contains('false'));
    expect(up.body, isNot(contains('data_url')));
  });

  test('a 401 re-logins and resends the whole stream', () async {
    final api = HermesApi(srv.url, 'u', 'p', 'hermes_session_test=old');
    srv.rejectOnce = 1;
    await api.fsUploadStream('/home/ubuntu/outbox/big.bin',
        open: file.openRead, length: payload.length, filename: 'big.bin', overwrite: true);
    expect(srv.logins, 1);
    expect(api.cookie, contains('hermes_session_test=abc'));
    final up = srv.uploads.single;
    expect(up.body, contains('filename="big.bin"'));
    expect(up.body.length, greaterThan(payload.length));
    expect(srv.lastCookie, contains('hermes_session_test=abc'));
  });

  test('attachPath streams to the staging route then redeems the receipt', () async {
    final gw = RecordingGateway();
    gw.api
      ..baseUrl = srv.url
      ..cookie = 'hermes_session_test=1';
    final store = HermesStore(gw)
      ..sid = 'session-a'
      ..execGen = 1;
    addTearDown(store.dispose);
    addTearDown(gw.close);

    var sawProgress = false;
    store.addListener(() {
      final a = store.attachments.firstOrNull;
      if (a != null && a.uploading && a.sent > 0) sawProgress = true;
    });

    await store.attachPath('报告.pdf', file.path, size: payload.length);

    final a = store.attachments.single;
    expect(a.uploading, isFalse);
    expect(a.error, isNull);
    expect(a.sent, payload.length);
    expect(a.total, payload.length);
    expect(a.progress, 1.0);
    expect(a.localPath, file.path);
    expect(a.ref, startsWith('@file:'));
    expect(a.ref, contains('attachments/报告.pdf'));
    expect(sawProgress, isTrue);

    final call = gw.calls.single;
    expect(call.method, 'file.attach');
    expect(call.params.containsKey('data_url'), isFalse);
    expect(call.params['name'], '报告.pdf');
    expect(call.params['staged_upload'], isA<Map>());
    expect(srv.uploads.single.path, '/api/chat/file-upload');
  });

  test('a failed streaming upload keeps localPath so retryUpload can resend', () async {
    final gw = RecordingGateway();
    gw.api
      ..baseUrl = srv.url
      ..cookie = 'hermes_session_test=1';
    final store = HermesStore(gw)
      ..sid = 'session-a'
      ..execGen = 1;
    addTearDown(store.dispose);
    addTearDown(gw.close);

    srv.failUploads = 1;
    await store.attachPath('big.bin', file.path, size: payload.length);
    final a = store.attachments.single;
    expect(a.error, isNotNull);
    expect(a.uploading, isFalse);
    expect(a.localPath, file.path);
    expect(gw.calls, isEmpty);

    await store.retryUpload(a);
    expect(a.error, isNull);
    expect(a.path, '/workspace/attachments/big.bin');
    expect(gw.calls.single.method, 'file.attach');
    expect(srv.uploads.single.path, '/api/chat/file-upload');
  });

  testWidgets('AttachChip shows determinate upload progress', (tester) async {
    final a = Attachment('report.pdf', false, localPath: '/tmp/report.pdf', total: 200)..sent = 50;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: AttachChip(a: a, onRemove: (_) {}))),
    ));
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
