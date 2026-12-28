import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('streaming deltas coalesce into one repaint, text still lands at once', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(store.dispose);
    void ev(String type, [Map<String, dynamic> p = const {}]) =>
        gw.events.add({'type': type, 'session_id': 'session-a', 'payload': p});

    store.items.add(ChatItem.user('hi'));
    ev('message.start');
    await Future<void>.delayed(Duration.zero);

    var notifies = 0;
    store.addListener(() => notifies++);

    for (var i = 0; i < 50; i++) {
      ev('message.delta', {'text': 'x'});
    }
    await Future<void>.delayed(Duration.zero);
    // The text is in the model immediately, but no repaint has been asked for.
    expect(store.items.last.text, 'x' * 50);
    expect(notifies, 0);

    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(notifies, 1);

    // A non-delta event flushes right away and cancels the pending timer.
    ev('message.delta', {'text': 'y'});
    ev('message.complete', {'text': '${'x' * 50}y'});
    await Future<void>.delayed(Duration.zero);
    expect(notifies, 2);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(notifies, 2, reason: 'the cancelled delta timer must not fire again');
  });
}
