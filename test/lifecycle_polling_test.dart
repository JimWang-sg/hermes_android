import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/store.dart';

class _Api extends HermesApi {
  _Api() : super('http://localhost', '', '');
}

class _Gw extends Gateway {
  _Gw(_Api super.api);
  int active = 0;
  int bots = 0;

  @override
  Future<dynamic> call(String method, [Map<String, dynamic> params = const {}, Duration? timeout]) async {
    if (method == 'session.active_list') {
      active++;
      return {'sessions': []};
    }
    if (method == 'session.list') return {'sessions': []};
    if (method == 'commands.catalog') return {'categories': [], 'skills': {}};
    if (method == 'process.list' || method == 'subagent.list') return {'processes': [], 'subagents': []};
    if (method == 'bot.list') {
      bots++;
      return {'bots': []};
    }
    return {'status': 'submitted'};
  }
}

void main() {
  test('returning to foreground refreshes immediately; repeat calls are no-ops', () async {
    final gw = _Gw(_Api())..state = LinkState.connected;
    final s = HermesStore(gw);
    s.setForeground(false);
    expect(s.foreground, false);
    final before = gw.active;
    s.setForeground(false);
    expect(gw.active, before);
    s.setForeground(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gw.active, before + 1);
    expect(s.foreground, true);
  });
}
