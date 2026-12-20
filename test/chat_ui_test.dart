// Transcript layout (step folding, time separators), reply action row,
// header subtitle, artifacts list and time labels.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/api.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';

ChatItem _step(String name, {bool done = true, double? duration}) =>
    ChatItem.tool(name, detail: 'ctx', done: done)..duration = duration;

void main() {
  group('layoutChatRows', () {
    test('folds runs of two or more steps, keeps single steps inline', () {
      final a = ChatItem.user('hi');
      final t1 = _step('read_file', duration: 1.5);
      final t2 = _step('search', duration: 0.5);
      final t3 = _step('grep', duration: 2);
      final reply = ChatItem.assistant('done');
      final rows = layoutChatRows([a, t1, t2, t3, reply]);
      expect(rows.length, 3);
      expect((rows[0] as ItemRow).item, same(a));
      final g = rows[1] as StepGroupRow;
      expect(g.steps.length, 3);
      expect(g.allDone, isTrue);
      expect(g.seconds, 4.0);
      expect((rows[2] as ItemRow).item, same(reply));

      // A lone step stays a plain row (nothing to fold).
      final single = layoutChatRows([a, t1, reply]);
      expect(single.length, 3);
      expect(single[1], isA<ItemRow>());
    });

    test('a running step keeps the group live', () {
      final rows = layoutChatRows([_step('a'), _step('b', done: false)]);
      final g = rows.single as StepGroupRow;
      expect(g.allDone, isFalse);
    });

    test('steps with thinking in between fold together', () {
      final rows = layoutChatRows([
        ChatItem.thinking('hmm')..done = true,
        _step('a'),
        ChatItem.thinking('ok')..done = true,
      ]);
      expect(rows.single, isA<StepGroupRow>());
      expect((rows.single as StepGroupRow).steps.length, 3);
    });

    test('inserts a time row when the gap is at least 10 minutes', () {
      double t0 = 1700000000;
      final items = [
        ChatItem.user('a')..ts = t0,
        ChatItem.assistant('b')..ts = t0 + 5,
        ChatItem.user('c')..ts = t0 + 5 + 601,
        ChatItem.assistant('d')..ts = t0 + 5 + 601 + 120,
      ];
      final rows = layoutChatRows(items);
      // top separator for the first known timestamp, one more before 'c'
      final seps = rows.whereType<TimeRow>().toList();
      expect(seps.length, 2);
      expect(rows[0], isA<TimeRow>());
      // 'd' is only 2 minutes after 'c': no separator
      expect(rows.whereType<TimeRow>().length, 2);
    });

    test('items without a timestamp never get a separator', () {
      final rows = layoutChatRows([ChatItem.user('a'), ChatItem.assistant('b')]);
      expect(rows.whereType<TimeRow>(), isEmpty);
    });

    test('steps do not trigger time separators', () {
      double t0 = 1700000000;
      final rows = layoutChatRows([
        ChatItem.user('a')..ts = t0,
        _step('x'),
        _step('y'),
        ChatItem.assistant('b')..ts = t0 + 3600,
      ]);
      expect(rows.whereType<TimeRow>().length, 2); // before user and before reply
      expect(rows[2], isA<StepGroupRow>());
    });
  });

  group('time labels', () {
    final now = DateTime(2026, 12, 20, 9, 30);
    test('today is HH:mm', () => expect(chatTimeLabel(DateTime(2026, 12, 20, 8, 5), now), '08:05'));
    test('yesterday is prefixed', () => expect(chatTimeLabel(DateTime(2026, 12, 19, 23, 59), now), '昨天 23:59'));
    test('older shows the date', () => expect(chatTimeLabel(DateTime(2026, 12, 3, 14, 0), now), '12月3日 14:00'));
  });

  group('header subtitle', () {
    test('host strips scheme and keeps non-default port', () {
      expect(hostOf('https://gw.example.com/api'), 'gw.example.com');
      expect(hostOf('http://192.168.0.181:8787'), '192.168.0.181:8787');
      expect(hostOf(''), '');
    });
    test('labels follow the link state', () {
      expect(topBarSubtitle(LinkState.connected, 'h:1'), '在线 · h:1');
      expect(topBarSubtitle(LinkState.connecting, 'h'), '重连中 · h');
      expect(topBarSubtitle(LinkState.offline, ''), '未连接');
    });
  });

  group('collectArtifacts', () {
    test('collects attachments, reply images and apk links, deduped', () {
      final u = ChatItem.user('look')..files = ['/tmp/a.png', '/tmp/a.png', '/tmp/doc.pdf'];
      final a = ChatItem.assistant(
          '图 ![x](MEDIA:/tmp/b.jpg) 和 https://example.com/app.apk\n![y](MEDIA:/tmp/a.png)');
      final arts = collectArtifacts([u, a]);
      expect(arts.map((e) => e.path).toList(),
          ['/tmp/a.png', '/tmp/doc.pdf', '/tmp/b.jpg', 'https://example.com/app.apk']);
      expect(arts.map((e) => e.kind).toList(), ['image', 'file', 'image', 'link']);
      expect(arts.first.name, 'a.png');
      expect(arts.last.name, 'app.apk');
    });

    test('empty session has no artifacts', () {
      expect(collectArtifacts([ChatItem.user('hi'), ChatItem.assistant('hello')]), isEmpty);
    });
  });

  group('widgets', () {
    testWidgets('StepGroup shows a summary line and expands to its steps', (tester) async {
      final g = StepGroupRow([_step('read_file', duration: 1), _step('search', duration: 2)]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: StepGroup(group: g))),
      ));
      await tester.pumpAndSettle();
      expect(find.text('已处理 2 个操作'), findsOneWidget);
      expect(find.text('3秒'), findsOneWidget);
      expect(find.text('read_file'), findsNothing);

      await tester.tap(find.text('已处理 2 个操作'));
      await tester.pumpAndSettle();
      expect(find.text('read_file'), findsOneWidget);
      expect(find.text('search'), findsOneWidget);
    });

    testWidgets('StepGroup reports a live run', (tester) async {
      final g = StepGroupRow([_step('a'), _step('b', done: false)]);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: StepGroup(group: g))),
      ));
      await tester.pump();
      expect(find.text('正在处理 2 个操作'), findsOneWidget);
    });

    testWidgets('TimeSep renders the label', (tester) async {
      final now = DateTime.now();
      final ts = DateTime(now.year, now.month, now.day, 8, 37);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TimeSep(ts: ts))));
      expect(find.text('08:37'), findsOneWidget);
    });

    testWidgets('reply actions: regenerate callback and vote toggle', (tester) async {
      var regen = 0;
      final item = ChatItem.assistant('你好，这是回答。');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MessageTile(item: item, onRegenerate: () => regen++)),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byTooltip('复制'), findsOneWidget);
      expect(find.byTooltip('重新生成'), findsOneWidget);
      expect(find.byTooltip('赞'), findsOneWidget);
      expect(find.byTooltip('踩'), findsOneWidget);

      await tester.tap(find.byTooltip('重新生成'));
      await tester.pump();
      expect(regen, 1);

      await tester.tap(find.byTooltip('赞'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('已赞'), findsOneWidget);
      await tester.tap(find.byTooltip('已赞'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('赞'), findsOneWidget);
    });

    testWidgets('no regenerate action when the callback is absent', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: MessageTile(item: ChatItem.assistant('hi')))),
      ));
      await tester.pumpAndSettle();
      expect(find.byTooltip('重新生成'), findsNothing);
      expect(find.byTooltip('复制'), findsOneWidget);
    });
  });
}
