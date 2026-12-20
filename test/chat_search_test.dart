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

  test('deep search also matches tool output and thinking', () {
    final items = [
      ChatItem.user('hello'),
      ChatItem.tool('deploy tool output'),
      ChatItem.thinking('deploy plan'),
      ChatItem.assistant('done'),
    ];
    expect(chatSearchHits(items, 'deploy'), isEmpty);
    final deep = chatSearchHits(items, 'deploy', deep: true);
    expect(deep.map((h) => h.kind).toList(), ['tool', 'thinking']);
  });

  test('row signature ignores text edits but reacts to kinds and timestamps', () {
    final a = ChatItem.user('one');
    final b = ChatItem.assistant('two');
    final s1 = chatRowsSignature([a, b]);
    a.text = 'one plus more streaming text';
    expect(chatRowsSignature([a, b]), s1);
    expect(chatRowsSignature([a, b, ChatItem.tool('t')]), isNot(s1));
    b.ts = 1700000000000;
    expect(chatRowsSignature([a, b]), isNot(s1));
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
