// Gateway name: editable in the editor, saved with the gateway, and shown in
// the chat header instead of the raw host.
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/connections.dart';
import 'package:hermes_mobile/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => gatewayName.value = '');

  group('Connections.nameFor', () {
    test('an edited name wins over the existing one', () {
      expect(
        Connections.nameFor(wanted: '  办公室网关 ', prior: '192.168.0.181', url: 'http://192.168.0.181:9121'),
        '办公室网关',
      );
    });

    test('a blank edit keeps the saved name', () {
      expect(Connections.nameFor(wanted: '   ', prior: '办公室网关', url: 'http://x:9121'), '办公室网关');
      expect(Connections.nameFor(wanted: null, prior: '办公室网关', url: 'http://x:9121'), '办公室网关');
    });

    test('a new gateway with no name falls back to the host', () {
      expect(Connections.nameFor(wanted: '', prior: null, url: 'http://192.168.0.181:9121'), '192.168.0.181');
    });
  });

  group('refreshGatewayName', () {
    test('reads the active gateway name into the notifier', () async {
      Connections.instance = Connections(MemoryConnKv());
      await Connections.instance.upsert(Conn(
          id: 'c1', name: '家里网关', url: 'http://10.0.0.5:9131', user: 'u', pass: 'p'));
      await Connections.instance.setActive('c1');
      await refreshGatewayName();
      expect(gatewayName.value, '家里网关');
    });

    test('an unnamed gateway shows its host', () async {
      Connections.instance = Connections(MemoryConnKv());
      await Connections.instance.upsert(Conn(
          id: 'c2', name: '', url: 'http://10.0.0.9:9131', user: 'u', pass: 'p'));
      await Connections.instance.setActive('c2');
      await refreshGatewayName();
      expect(gatewayName.value, '10.0.0.9');
    });

    test('no saved gateway clears the name', () async {
      Connections.instance = Connections(MemoryConnKv());
      gatewayName.value = '旧名字';
      await refreshGatewayName();
      expect(gatewayName.value, '');
    });
  });

  group('header label', () {
    test('uses the gateway name when set, host otherwise', () {
      expect(gatewayLabel('办公室网关', '192.168.0.181:9121'), '办公室网关');
      expect(gatewayLabel('  ', '192.168.0.181:9121'), '192.168.0.181:9121');
      expect(gatewayLabel('', '192.168.0.181:9121'), '192.168.0.181:9121');
    });

    test('subtitle combines link state and the gateway label', () {
      expect(topBarSubtitle(LinkState.connected, gatewayLabel('办公室网关', 'h')), '在线 · 办公室网关');
    });
  });
}
