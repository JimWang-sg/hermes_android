import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/voice_call.dart';

void main() {
  test('speakableText strips markdown, code and links', () {
    const md = '# 标题\n\n这是**正文**，看 [文档](https://x.y/z) 和 `inline`。\n\n```dart\nvoid main() {}\n```\n\n- 第一点\n- 第二点';
    final out = speakableText(md);
    expect(out, contains('这是正文'));
    expect(out, contains('文档'));
    expect(out, isNot(contains('```')));
    expect(out, isNot(contains('https://')));
    expect(out, isNot(contains('**')));
    expect(out, isNot(contains('void main')));
    expect(out, contains('第一点'));
  });

  test('speakableText caps very long replies', () {
    final out = speakableText('啊' * 4000);
    expect(out.length, lessThanOrEqualTo(1501));
    expect(out.endsWith('…'), isTrue);
  });
}
