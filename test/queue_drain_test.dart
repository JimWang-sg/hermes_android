import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('queued turn runs by itself once the running turn completes', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });

    // A turn is in flight; the user queues a follow-up.
    store.running = true;
    expect(await store.enqueue('second question'), isTrue);
    expect(store.currentQueue.length, 1);
    expect(gw.calls.where((c) => c.method == 'prompt.submit'), isEmpty);

    // The turn completes.
    gw.events.add({
      'type': 'message.complete',
      'session_id': 'session-a',
      'payload': {'text': 'first answer'},
    });
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final submits = gw.calls.where((c) => c.method == 'prompt.submit').toList();
    expect(submits.length, 1, reason: 'queued turn should be submitted automatically');
    expect(submits.single.params['text'], 'second question');
    expect(store.currentQueue, isEmpty);
    expect(store.running, isTrue);
  });

  test('a transient refusal does not leave the queue stuck forever', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });

    var fail = true;
    gw.handler = (method, params) async {
      if (method == 'prompt.submit' && fail) {
        fail = false;
        throw RpcError(4090, 'The gateway is running a turn in this chat and did not confirm your message in time', 'SESSION_OWNER_UNCONFIRMED');
      }
      return gw.response(method, params);
    };

    store.running = true;
    await store.enqueue('after refusal');
    gw.events.add({
      'type': 'message.complete',
      'session_id': 'session-a',
      'payload': {'text': 'done'},
    });
    await Future<void>.delayed(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(seconds: 4));

    final submits = gw.calls.where((c) => c.method == 'prompt.submit').toList();
    expect(submits.length, 2, reason: 'the refused queued turn should be retried');
    expect(store.currentQueue, isEmpty);
  });

  test('steer works without an execution generation on this gateway', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });
    store.running = true;
    store.execGen = null;
    expect(await store.steer('change course'), isTrue);
    final call = gw.calls.singleWhere((c) => c.method == 'session.steer');
    expect(call.params['text'], 'change course');
    expect(call.params.containsKey('execution_generation'), isFalse);
  });
}
