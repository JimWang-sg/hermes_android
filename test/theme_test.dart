// Light/dark theme switch: palette tokens flip together, the markdown theme
// follows, and the table header gets an explicit readable style.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:hermes_mobile/design.dart';
import 'package:hermes_mobile/glass.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';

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

  test('homeKey does not depend on the theme, so a switch keeps HomePage state', () {
    final k = homeKey(0, 'c1', 'http://gw:8787', 'u');
    themeLight.value = true;
    expect(homeKey(0, 'c1', 'http://gw:8787', 'u'), k);
    expect(k.contains('true'), isFalse);
  });

  testWidgets('drawer 白天模式 toggle flips the theme without dropping the page', (tester) async {
    final gw = _IdleGw();
    final store = HermesStore(gw)..sid = 'session-a';
    addTearDown(() {
      store.dispose();
      gw.close();
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SessionsDrawer(store: store, onLogout: () {})),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('drawer-footer-toggle')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.ensureVisible(find.text('白天模式'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('白天模式'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(themeLight.value, isTrue);
    expect(find.text('白天模式'), findsOneWidget);
    // The page state (store, open session) is still the same object.
    expect(store.sid, 'session-a');
    await tester.tap(find.text('白天模式'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(themeLight.value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a ValueListenableBuilder subtree rebuilds in place on theme flip', (tester) async {
    final probeKey = GlobalKey<_ProbeState>();
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: themeLight,
        builder: (context, _, __) => _Probe(key: probeKey),
      ),
    ));
    final before = probeKey.currentState;
    themeLight.value = true;
    await tester.pump();
    expect(probeKey.currentState, same(before));
  });

  testWidgets('DAmbient repaints its backdrop when the palette flips', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: themeLight,
        builder: (_, __, ___) => DAmbient(child: const SizedBox()),
      ),
    ));
    CustomPainter ambient() =>
        tester.widgetList<CustomPaint>(find.byType(CustomPaint)).firstWhere((c) => c.painter != null).painter!;
    final p0 = ambient();
    themeLight.value = true;
    await tester.pump();
    final p1 = ambient();
    expect(identical(p0, p1), isFalse);
    expect(p1.shouldRepaint(p0), isTrue);
  });
}

class _Probe extends StatefulWidget {
  const _Probe({super.key});
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) => ColoredBox(color: D.bg);
}

class _IdleGw extends Gateway {
  _IdleGw() : super(HermesApi('http://localhost', 'u', 'p'));
  @override
  Future<void> connect() async {}
}
