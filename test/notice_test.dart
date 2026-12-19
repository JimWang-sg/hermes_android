// System notices (background process finished etc.) must read as neutral
// info, not as errors; only a failure notice gets the red alert treatment.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;

void main() {
  testWidgets('finished notice is neutral, failed notice is an alert', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: MessageTile(item: ChatItem.notice('Background Process Finished: echo hi'))),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(tb.InfoCircle), findsOneWidget);
    expect(find.byType(tb.AlertCircle), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: MessageTile(item: ChatItem.notice('Background Process Failed: exit code 1'))),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(tb.AlertCircle), findsOneWidget);
  });
}
