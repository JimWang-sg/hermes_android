import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/design.dart';

void main() {
  testWidgets('errors render in the top host instead of a snackbar', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const TopNoticeHost(),
          Builder(
            builder: (c) => TextButton(
              onPressed: () => DFeedback.show(c, '无法加载会话：未连接到服务器'),
              child: const Text('err'),
            ),
          ),
          Builder(
            builder: (c) => TextButton(
              onPressed: () => DFeedback.show(c, '已复制'),
              child: const Text('ok'),
            ),
          ),
        ]),
      ),
    ));
    await tester.tap(find.text('err'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('无法加载会话：未连接到服务器'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    DFeedback.dismissTop();
    await tester.pumpAndSettle();
    expect(find.text('无法加载会话：未连接到服务器'), findsNothing);
  });

  testWidgets('short confirmations still use the snackbar', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const TopNoticeHost(),
          Builder(
            builder: (c) => TextButton(
              onPressed: () => DFeedback.show(c, '已复制'),
              child: const Text('ok'),
            ),
          ),
        ]),
      ),
    ));
    await tester.tap(find.text('ok'));
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(DFeedback.top.value, isNull);
  });
}
