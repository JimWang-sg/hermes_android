import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('model pick uses session.mutate with the resume CAS tuple and confirms guarded targets', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)
      ..sid = 's1'
      ..execGen = 2;
    gw.handler = (method, params) async {
      if (method == 'session.resume') {
        return {
          'revision': 7,
          'execution_generation': 3,
          'info': {'model': 'old', 'provider': 'p0'},
        };
      }
      if (method == 'session.mutate') {
        if (params['payload']['confirm'] != 'TOK') {
          return {
            'status': 'confirmation_required',
            'confirm': 'TOK',
            'confirm_message': 'expensive',
            'target_model': 'new',
          };
        }
        return {'session_id': 's1', 'operation': 'model', 'revision': 8, 'model': 'new', 'provider': 'p1'};
      }
      if (method == 'session.status') return {'info': {'model': 'new', 'provider': 'p1'}};
      return {'ok': true};
    };
    String? asked;
    final ok = await store.setConfig('model', 'new --provider p1', confirm: (m) async {
      asked = m;
      return true;
    });
    expect(ok, true);
    expect(asked, 'expensive');
    expect(store.currentModel, 'new');
    expect(store.currentProvider, 'p1');
    final mutates = gw.calls.where((c) => c.method == 'session.mutate').toList();
    expect(mutates.length, 2);
    expect(mutates.first.params['expected_revision'], 7);
    expect(mutates.first.params['expected_generation'], 3);
    expect(mutates.first.params['operation'], 'model');
    expect(mutates.first.params['payload'], {'model': 'new', 'provider': 'p1'});
    expect(mutates.last.params['payload'], {'model': 'new', 'provider': 'p1', 'confirm': 'TOK'});
    expect(mutates.last.params['expected_revision'], 7);
    expect(mutates.first.params['request_id'], isA<String>());
    expect(mutates.first.params['request_id'], isNot(mutates.last.params['request_id']));
    expect(gw.calls.where((c) => c.method == 'config.set'), isEmpty);
    store.dispose();
    gw.close();
  });

  test('refusing the confirmation leaves the model alone', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 's1';
    gw.handler = (method, params) async {
      if (method == 'session.resume') return {'revision': 4, 'execution_generation': 1};
      if (method == 'session.mutate') {
        return {'status': 'confirmation_required', 'confirm': 'TOK', 'confirm_message': 'expensive'};
      }
      return {'ok': true};
    };
    final ok = await store.setConfig('model', 'new --provider p1', confirm: (m) async => false);
    expect(ok, false);
    expect(gw.calls.where((c) => c.method == 'session.mutate').length, 1);
    expect(store.currentModel, isNot('new'));
    store.dispose();
    gw.close();
  });

  test('a session without a resume snapshot is not mutated', () async {
    final gw = RecordingGateway();
    final store = HermesStore(gw)..sid = 's1';
    gw.handler = (method, params) async => method == 'session.resume' ? {'info': {}} : {'ok': true};
    final ok = await store.setConfig('model', 'new --provider p1');
    expect(ok, false);
    expect(gw.calls.where((c) => c.method == 'session.mutate'), isEmpty);
    store.dispose();
    gw.close();
  });
}
