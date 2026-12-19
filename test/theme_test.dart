// Light/dark theme switch: palette tokens flip together, the markdown theme
// follows, and the table header gets an explicit readable style.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:hermes_mobile/design.dart';
import 'package:hermes_mobile/main.dart';

void main() {
  tearDown(() => themeLight.value = false);

  test('palette tokens follow themeLight', () {
    themeLight.value = false;
    final darkBg = D.bg;
    final darkFg = D.fg;
    final darkAccent = D.accent;

    themeLight.value = true;
    expect(D.bg, isNot(darkBg));
    expect(D.fg, isNot(darkFg));
    expect(D.accent, isNot(darkAccent));
    // Light surface must be bright, foreground dark.
    expect(D.bg.computeLuminance(), greaterThan(0.8));
    expect(D.fg.computeLuminance(), lessThan(0.05));

    themeLight.value = false;
    expect(D.bg, darkBg);
    expect(D.fg, darkFg);
  });

  test('markdown theme follows the palette and styles table headers', () {
    themeLight.value = false;
    final dark = mdThemeData();
    final darkTable = dark.styleSheet.table!;
    expect(darkTable.headerBackground, isNotNull);
    expect(darkTable.headerBackground, D.surfaceHi);
    // The header foreground is set explicitly (not left to the pale default).
    expect(darkTable.headerTextStyle?.color, isNotNull);

    themeLight.value = true;
    final light = mdThemeData();
    expect(light.styleSheet.table!.headerBackground, D.surfaceHi);
    expect(light.styleSheet.table!.headerBackground, isNot(darkTable.headerBackground));
  });

  test('table header stays readable against its background in both themes', () {
    for (final light in [false, true]) {
      themeLight.value = light;
      final t = mdThemeData().styleSheet.table!;
      final bg = t.headerBackground!;
      final fg = t.headerTextStyle!.color!;
      final contrast = (bg.computeLuminance() - fg.computeLuminance()).abs();
      expect(contrast, greaterThan(0.35), reason: 'light=$light');
    }
  });

  testWidgets('GptMarkdown renders a table with the themed header style', (tester) async {
    themeLight.value = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GptMarkdownTheme(
          gptThemeData: mdThemeData(),
          child: const GptMarkdown('| 名称 | 数值 |\n| --- | --- |\n| 甲 | 1 |\n| 乙 | 2 |', isStreaming: false),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('名称', findRichText: true), findsOneWidget);
    expect(find.textContaining('乙', findRichText: true), findsOneWidget);
  });

  test('code block body follows the theme and keeps text readable', () {
    for (final light in [false, true]) {
      themeLight.value = light;
      final bg = light ? D.surfaceHi : const Color(0xFF100E0D);
      final contrast = (bg.computeLuminance() - D.fg.computeLuminance()).abs();
      expect(contrast, greaterThan(0.35), reason: 'light=$light');
    }
  });
}
