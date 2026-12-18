import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/connections.dart';

void main() {
  test('private hosts may use plain http', () {
    for (final h in ['localhost', '127.0.0.1', '10.0.0.5', '172.16.3.4', '172.31.255.1',
      '192.168.0.181', '100.64.1.2', '100.127.0.1', '169.254.1.1', 'box.local', 'phone.tail.ts.net', '::1', 'fd00::1']) {
      expect(Connections.isPrivateHost(h), true, reason: h);
    }
  });

  test('public hosts are refused over plain http', () {
    for (final h in ['example.com', '8.8.8.8', '172.32.0.1', '192.169.0.1', '100.128.0.1', '11.0.0.1']) {
      expect(Connections.isPrivateHost(h), false, reason: h);
    }
    expect(Connections.cleartextProblem('http://example.com:9131'), isNotNull);
    expect(Connections.cleartextProblem('http://192.168.0.181:9131'), isNull);
    expect(Connections.cleartextProblem('https://example.com'), isNull);
  });
}
