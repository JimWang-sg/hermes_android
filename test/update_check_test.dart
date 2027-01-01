import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/updater.dart';
import 'package:hermes_mobile/version.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('background update check runs once a day and flags a newer build', () async {
    var calls = 0;
    final now = DateTime(2026, 12, 29, 9);
    UpdateCheck.latest.value = null;

    // Checked a moment ago: no request.
    await UpdateCheck.maybeCheck(
      clock: () => now,
      lastAt: now.millisecondsSinceEpoch - 1000,
      saveAt: (_) async {},
      check: () async {
        calls++;
        return {'version': '9.9.9', 'versionCode': kAppBuild + 1};
      },
    );
    expect(calls, 0);

    // Two days later: one request, newer release remembered for the badge.
    await UpdateCheck.maybeCheck(
      clock: () => now,
      lastAt: now.millisecondsSinceEpoch - const Duration(days: 2).inMilliseconds,
      saveAt: (_) async {},
      check: () async {
        calls++;
        return {'version': '9.9.9', 'versionCode': kAppBuild + 1};
      },
    );
    expect(calls, 1);
    expect(UpdateCheck.latest.value, '9.9.9');

    // Same build as installed: no badge.
    UpdateCheck.latest.value = null;
    await UpdateCheck.maybeCheck(
      clock: () => now,
      lastAt: 0,
      saveAt: (_) async {},
      check: () async => {'version': kAppVersion, 'versionCode': kAppBuild},
    );
    expect(UpdateCheck.latest.value, isNull);
  });

  test('a foreground resume can check again sooner than the daily launch gap', () async {
    var calls = 0;
    final now = DateTime(2026, 12, 29, 15);
    final hourAgo = now.millisecondsSinceEpoch - const Duration(hours: 1).inMilliseconds;
    Future<Map<String, dynamic>> fetch() async {
      calls++;
      return {'version': '9.9.9', 'versionCode': kAppBuild + 1};
    }

    // Launch gap (1 day): an hour-old check suppresses the request.
    await UpdateCheck.maybeCheck(clock: () => now, lastAt: hourAgo, saveAt: (_) async {}, check: fetch);
    expect(calls, 0);

    // Resume gap (30 min): the same hour-old check is stale enough.
    await UpdateCheck.maybeCheck(
        clock: () => now,
        lastAt: hourAgo,
        saveAt: (_) async {},
        check: fetch,
        minGap: const Duration(minutes: 30));
    expect(calls, 1);
    UpdateCheck.latest.value = null;
  });
}
