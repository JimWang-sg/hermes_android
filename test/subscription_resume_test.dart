import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('subscription refusal re-resumes the session and retries the submit once', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });

    var refused = false;
    gw.handler = (method, params) async {
      if (method == 'prompt.submit' && !refused) {
        refused = true;
        throw RpcError(403, 'permission_denied', {
          'reason': 'permission_denied',
          'field': 'subscription',
          'detail': 'resume required',
        });
      }
      return gw.response(method, params);
    };

    expect(await store.send('hello'), isTrue);
    final resumes = gw.calls.where((c) => c.method == 'session.resume').toList();
    final submits = gw.calls.where((c) => c.method == 'prompt.submit').toList();
    expect(resumes.length, 1, reason: 'a subscription refusal must resume the session again');
    expect(resumes.single.params['session_id'], 'session-a');
    expect(submits.length, 2, reason: 'the submit is retried once after resuming');
    expect(submits.last.params['text'], 'hello');
    expect(store.failure, isNull);
    expect(store.running, isTrue);
  });

  test('a bare permission_denied (no subscription tag) is not retried', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });

    gw.handler = (method, params) async {
      if (method == 'prompt.submit') {
        throw RpcError(403, 'permission_denied', {'reason': 'permission_denied'});
      }
      return gw.response(method, params);
    };

    expect(await store.send('hello'), isFalse);
    expect(gw.calls.where((c) => c.method == 'session.resume'), isEmpty);
    expect(gw.calls.where((c) => c.method == 'prompt.submit').length, 1);
    expect(store.failure, isNotNull);
  });
}
