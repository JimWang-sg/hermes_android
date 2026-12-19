// Math rendering: dollar-sign display/inline formulas and \(…\) must be
// typeset by the LaTeX engine, not shown as raw TeX source.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

void main() {
  testWidgets('display and inline math render instead of raw source', (tester) async {
    const md = r'''狭义相对论里，一个复合系统的静质量由总内能决定：

$$M = \frac{E_0}{c^2} = \frac{m_0c^2 + U_{\text{内能}}}{c^2}$$

行内 $E=mc^2$ 和 \(a^2+b^2\)，价格 $5 与 $10 保持普通文字。''';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GptMarkdown(md, useDollarSignsForLatex: true, isStreaming: false),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('frac', findRichText: true), findsNothing);
    expect(find.textContaining(r'$$', findRichText: true), findsNothing);
    expect(find.textContaining('价格', findRichText: true), findsOneWidget);
  });
}
