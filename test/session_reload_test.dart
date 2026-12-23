import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a chat opened while offline reloads its transcript when the link returns', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw);
    addTearDown(store.dispose);
    addTearDown(gw.dispose);

    gw.handler = (m, p) async {
      if (gw.state != LinkState.connected) throw RpcError(-1, '未连接到服务器');
      if (m == 'session.resume') {
        return {
          'session_id': 'live-1',
          'running': false,
          'messages': [
            {'role': 'user', 'text': '你好'},
            {'role': 'assistant', 'text': '在的'},
          ],
        };
      }
      if (m == 'session.list' || m == 'session.active_list') return {'sessions': []};
      return {'ok': true};
    };

    gw.state = LinkState.offline;
    await store.openSession(SessionRow('local-abc', '会话', 'gui', 0, 0));
    expect(store.items, isEmpty, reason: 'offline open leaves the chat blank');
    expect(store.storedId, 'local-abc');
    final before = gw.calls.where((c) => c.method == 'session.resume').length;

    // The link comes back: _onLink re-opens the blank chat.
    gw.state = LinkState.connected;
    gw.notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(gw.calls.where((c) => c.method == 'session.resume').length, greaterThan(before));
    expect(store.items.where((i) => i.kind == 'user').map((i) => i.text), contains('你好'));
    expect(store.items.where((i) => i.kind == 'assistant').map((i) => i.text), contains('在的'));
    expect(store.opening, isFalse);
  });

  test('a chat that already has a transcript is not re-opened on link-up', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw);
    addTearDown(store.dispose);
    addTearDown(gw.dispose);

    gw.state = LinkState.connected;
    gw.handler = (m, p) async {
      if (m == 'session.resume') {
        return {
          'session_id': 'live-1',
          'running': false,
          'messages': [
            {'role': 'user', 'text': '你好'},
            {'role': 'assistant', 'text': '在的'},
          ],
        };
      }
      if (m == 'session.list' || m == 'session.active_list') return {'sessions': []};
      return {'ok': true};
    };

    await store.openSession(SessionRow('local-abc', '会话', 'gui', 0, 0));
    expect(store.items, isNotEmpty);
    final resumes = gw.calls.where((c) => c.method == 'session.resume').length;

    gw.notifyListeners(); // link-up tick
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gw.calls.where((c) => c.method == 'session.resume').length, resumes);
  });
}
