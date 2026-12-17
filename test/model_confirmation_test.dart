import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/store.dart';
import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final decision in ['accept', 'cancel', 'session-changed']) {
    test('model confirmation $decision binds approval to original session', () async {
      final gw = RecordingGateway();
      final store = HermesStore(gw)..sid = 'session-a';
      final consent = Completer<bool>();
      String? warning;
      gw.handler = (method, params) async {
        if (method == 'session.resume') return {'revision': 5, 'execution_generation': 1};
        if (method == 'session.mutate') {
          final payload = (params['payload'] as Map).cast<String, dynamic>();
          if (payload['confirm'] != 'TOK') {
            return {
              'status': 'confirmation_required',
              'confirm': 'TOK',
              'confirm_message': 'Large context warning',
            };
          }
          return {'status': 'ok', 'model': 'new-model', 'provider': 'example', 'revision': 6};
        }
        return {};
      };
      try {
        final result = store.setConfig('model', 'new-model --provider example', confirm: (message) {
          warning = message;
          return consent.future;
        });
        await Future<void>.delayed(Duration.zero);
        expect(warning, 'Large context warning');
        expect(gw.calls.where((c) => c.method == 'session.mutate').length, 1);
        if (decision == 'session-changed') store.sid = 'session-b';
        consent.complete(decision != 'cancel');
        expect(await result, decision == 'accept');
        final calls = gw.calls.where((c) => c.method == 'session.mutate').toList();
        expect(calls.length, decision == 'accept' ? 2 : 1);
        if (decision == 'accept') {
          final payload = (calls.last.params['payload'] as Map).cast<String, dynamic>();
          expect(payload['confirm'], 'TOK');
          expect(calls.last.params['session_id'], 'session-a');
          expect(store.currentModel, 'new-model');
        }
        expect(gw.calls.where((c) => c.method == 'config.set'), isEmpty);
      } finally { store.dispose(); gw.close(); }
    });
  }
  test('model confirmation must never be silently accepted', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 'session-a';
    gw.handler = (method, params) async {
      if (method == 'session.resume') return {'revision': 5, 'execution_generation': 1};
      if (method == 'session.mutate') {
        return {'status': 'confirmation_required', 'confirm': 'TOK', 'confirm_message': 'Large context switch warning'};
      }
      return {};
    };
    try {
      expect(await store.setConfig('model', 'expensive'), false);
      final calls = gw.calls.where((c) => c.method == 'session.mutate').toList();
      expect(calls.length, 1);
      expect(((calls.single.params['payload'] as Map).containsKey('confirm')), false);
    } finally { store.dispose(); gw.close(); }
  });
}
