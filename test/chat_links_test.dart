// Chat links + selectable copy: tapping a URL opens the browser, long-press
// selects text instead of copying the whole message.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:hermes_mobile/design.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// Records launches instead of opening a browser.
class _MockLauncher extends UrlLauncherPlatform {
  final launched = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

void main() {
  group('linkSpans', () {
    const style = TextStyle(fontSize: 15);

    test('bare URL becomes a tappable span, trailing 。 stays plain', () {
      final spans = linkSpans('详见 https://example.com/setup。再见', style);
      expect(spans.length, 3);
      expect((spans[0] as TextSpan).text, '详见 ');
      final link = spans[1] as TextSpan;
      expect(link.text, 'https://example.com/setup');
      expect(link.recognizer, isNotNull);
      expect((spans[2] as TextSpan).text, '。再见');
    });

    test('trailing ASCII punctuation is excluded from the link', () {
      final spans = linkSpans('see https://example.com/a.', style);
      expect(spans.length, 3);
      expect((spans[1] as TextSpan).text, 'https://example.com/a');
      expect((spans[2] as TextSpan).text, '.');
    });

    test('no URL returns a single plain span', () {
      final spans = linkSpans('没有链接', style);
      expect(spans.length, 1);
      expect((spans.first as TextSpan).text, '没有链接');
    });
  });

  group('MEDIA: attachments (splitMedia)', () {
    test('markdown image form keeps the path clean, no trailing )', () {
      const text =
          '我先直接重新附上二维码图片：\n\n![WorkBuddy 登录二维码](MEDIA:/home/ubuntu/hermes-shim/outbox/workbuddy_login_qr.png)\n\n如果聊天窗口仍看不到图片，需要在手机上打开文件接收或图片附件显示功能；二维码本身已生成并保存在本机。';
      final (body, media) = splitMedia(text);
      expect(media, ['/home/ubuntu/hermes-shim/outbox/workbuddy_login_qr.png']);
      expect(body.contains('MEDIA:'), isFalse);
      expect(body.contains('!['), isFalse);
      expect(body.contains('我先直接重新附上二维码图片'), isTrue);
      expect(body.contains('如果聊天窗口仍看不到图片'), isTrue);
    });

    test('bare form on its own line still works', () {
      final (body, media) = splitMedia('看图\nMEDIA:/tmp/a.png\n好了');
      expect(media, ['/tmp/a.png']);
      expect(body, '看图\n好了');
    });

    test('bare form with a stray trailing ) drops it', () {
      final (body, media) = splitMedia('图片见 (MEDIA:/tmp/a.png)');
      expect(media, ['/tmp/a.png']);
    });

    test('no MEDIA token returns the text unchanged', () {
      final (body, media) = splitMedia('普通回复，没有附件');
      expect(media, isEmpty);
      expect(body, '普通回复，没有附件');
    });
  });

  group('user bubble (SelectableText.rich)', () {
    testWidgets('tap on a link launches it', (t) async {
      final mock = _MockLauncher();
      final previous = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = mock;
      addTearDown(() => UrlLauncherPlatform.instance = previous);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
        padding: const EdgeInsets.all(24),
        child: SelectableText.rich(
          TextSpan(children: linkSpans('https://example.com/setup', const TextStyle(fontSize: 15))),
        ),
      ))));
      await t.pumpAndSettle();
      // The text starts at the padding edge; tap on the URL itself (the
      // widget spans the full width, so its center would miss the text).
      await t.tapAt(const Offset(100, 34));
      await t.pump();
      expect(mock.launched, ['https://example.com/setup']);
    });

    testWidgets('long-press selects text and offers Copy', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
        padding: const EdgeInsets.all(24),
        child: SelectableText.rich(
          TextSpan(children: linkSpans('hello world, pick me', const TextStyle(fontSize: 15))),
        ),
      ))));
      await t.pumpAndSettle();
      await t.longPress(find.byType(SelectableText));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(find.text('Copy'), findsWidgets);
    });
  });

  group('assistant message (SelectionArea + GptMarkdown)', () {
    testWidgets('tap on a markdown link fires onLinkTap', (t) async {
      final tapped = <String>[];
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
        padding: const EdgeInsets.all(24),
        child: SelectionArea(
          child: GptMarkdown('[docs](https://example.com/setup)',
              onLinkTap: (url, _) => tapped.add(url)),
        ),
      ))));
      await t.pumpAndSettle();
      RenderParagraph? para;
      for (final e in find.byWidgetPredicate((_) => true).evaluate()) {
        final ro = e.renderObject;
        if (ro is RenderParagraph) {
          para = ro;
          break;
        }
      }
      expect(para, isNotNull);
      await t.tapAt(para!.localToGlobal(para.size.center(Offset.zero)));
      await t.pump();
      expect(tapped, ['https://example.com/setup']);
    });

    testWidgets('long-press selects text and offers Copy', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Padding(
        padding: const EdgeInsets.all(24),
        child: SelectionArea(
          child: GptMarkdown('hello world, pick me', onLinkTap: (url, _) {}),
        ),
      ))));
      await t.pumpAndSettle();
      await t.longPressAt(const Offset(40, 34));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(find.text('Copy'), findsWidgets);
    });
  });
}
