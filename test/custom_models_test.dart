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
    gw.handler = (method, params) async {
      if (method == 'model.options') {
        return {
          'model': 'deepseek-v4-pro',
          'provider': 'goai',
          'providers': [
            {
              'slug': 'goai',
              'name': 'goai',
              'authenticated': true,
              'models': ['deepseek-v4-pro', 'glm-5.2'],
            },
            {
              'slug': 'workbuddy',
              'name': 'workbuddy',
              'authenticated': true,
              'models': ['deepseek-v4-pro'],
            },
          ],
        };
      }
      return {};
    };
  });

  tearDown(() {
    store.dispose();
    gw.close();
  });

  test('server models load and custom models merge below them', () async {
    await store.loadModels();
    // Let the constructor's async custom-model load settle.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(store.models.map((m) => '${m.provider}/${m.model}'), [
      'goai/deepseek-v4-pro',
      'goai/glm-5.2',
      'workbuddy/deepseek-v4-pro',
    ]);
    expect(store.models.every((m) => !m.isCustom), true);

    expect(await store.addCustomModel('workbuddy', 'glm-5.3'), true);
    expect(store.models.last.provider, 'workbuddy');
    expect(store.models.last.model, 'glm-5.3');
    expect(store.models.last.isCustom, true);
  });

  test('duplicate and server-listed models are refused', () async {
    await store.loadModels();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await store.addCustomModel('workbuddy', 'glm-5.3'), true);
    // Same entry twice.
    expect(await store.addCustomModel('workbuddy', 'glm-5.3'), false);
    expect(store.models.where((m) => m.model == 'glm-5.3').length, 1);
    // Already listed by the server.
    expect(await store.addCustomModel('goai', 'deepseek-v4-pro'), false);
    // Empty input.
    expect(await store.addCustomModel('', 'x'), false);
    expect(await store.addCustomModel('workbuddy', '  '), false);
  });

  test('removing a custom model drops it from the picker list', () async {
    await store.loadModels();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await store.addCustomModel('workbuddy', 'glm-5.3');
    expect(store.models.any((m) => m.model == 'glm-5.3'), true);
    await store.removeCustomModel('workbuddy', 'glm-5.3');
    expect(store.models.any((m) => m.model == 'glm-5.3'), false);
    // The server-listed workbuddy/deepseek-v4-pro is untouched.
    expect(store.models.any((m) => m.provider == 'workbuddy' && m.model == 'deepseek-v4-pro'), true);
  });
}
