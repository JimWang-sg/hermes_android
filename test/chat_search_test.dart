import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';

void main() {
  test('hits only user, assistant and notice text, case-insensitive', () {
    final items = [
      ChatItem.user('Deploy the GATEWAY now'),
      ChatItem.assistant('I will deploy it'),
      ChatItem.tool('deploy tool output'),
      ChatItem.thinking('deploy plan'),
      ChatItem.notice('deploy finished'),
    ];
    final hits = chatSearchHits(items, 'deploy');
    expect(hits.map((h) => h.kind).toList(), ['user', 'assistant', 'notice']);
    expect(chatSearchHits(items, '  '), isEmpty);
    expect(chatSearchHits(items, 'zzz'), isEmpty);
  });

  test('snippet centres on the match and marks truncation', () {
    final s = chatSnippet('${'x' * 40}TARGET${'y' * 80}', 'target', before: 5, after: 10);
    expect(s.contains('TARGET'), isTrue);
    expect(s.startsWith('…'), isTrue);
    expect(s.endsWith('…'), isTrue);
    expect(chatSnippet('hello\nworld', 'world'), 'hello world');
    expect(chatSnippet('abc', ''), '');
  });
}
