import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RecordingGateway gw;
  late HermesStore store;
  setUp(() {
    gw = RecordingGateway();
    store = HermesStore(gw)..sid = 'session-a';
  });
  tearDown(() {
    store.dispose();
    gw.close();
  });

  test('queued turns are listed only for the session that owns them', () async {
    store.running = true;
    await store.enqueue('for a');
    expect(store.currentQueue.map((q) => q.text), ['for a']);
    store.sid = 'session-b';
    expect(store.currentQueue, isEmpty);
    await store.enqueue('for b');
    expect(store.currentQueue.map((q) => q.text), ['for b']);
    store.unqueue(store.currentQueue.single);
    expect(store.currentQueue, isEmpty);
    expect(store.queued.map((q) => q.text), ['for a']);
  });

  test('queued turn of another session does not block this session drain', () async {
    store.running = true;
    await store.enqueue('for a');
    store.sid = 'session-b';
    store.running = false;
    store.submitting = false;
    await store.enqueue('for b');
    await store.retryQueue();
    final submitted = gw.calls.where((c) => c.method == 'prompt.submit').map((c) => c.params['text']).toList();
    expect(submitted, ['for b']);
    expect(store.queued.map((q) => q.text), ['for a']);
  });

  test('drafts are kept per session', () {
    store.storedId = 'A';
    store.saveDraft('hello A');
    store.storedId = 'B';
    expect(store.currentDraft, '');
    store.saveDraft('hello B');
    store.storedId = 'A';
    expect(store.currentDraft, 'hello A');
    store.saveDraft('');
    store.storedId = 'B';
    expect(store.currentDraft, 'hello B');
  });
}
