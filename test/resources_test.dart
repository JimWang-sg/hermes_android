import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/store.dart';

import 'attachment_delivery_test.dart' show RecordingGateway;

void main() {
  group('resource path helpers', () {
    test('resParent walks up and stops at the root', () {
      expect(resParent('/home/ubuntu/outbox'), '/home/ubuntu');
      expect(resParent('/home/ubuntu/'), '/home');
      expect(resParent('/home'), '/');
      expect(resParent('/'), '/');
      expect(resParent(''), '/');
    });

    test('resJoin never doubles the slash', () {
      expect(resJoin('/home/ubuntu', 'Downloads'), '/home/ubuntu/Downloads');
      expect(resJoin('/home/ubuntu/', 'Downloads'), '/home/ubuntu/Downloads');
      expect(resJoin('/', 'etc'), '/etc');
      expect(resJoin('', 'etc'), '/etc');
    });

    test('resCrumbs lists every segment from the root', () {
      final c = resCrumbs('/home/ubuntu/outbox');
      expect(c.map((e) => e.$1).toList(), ['/', 'home', 'ubuntu', 'outbox']);
      expect(c.last.$2, '/home/ubuntu/outbox');
      expect(c[2].$2, '/home/ubuntu');
    });
  });

  group('file kinds', () {
    test('resKindOf classifies by extension', () {
      expect(resKindOf('a.png'), ResKind.image);
      expect(resKindOf('/x/y/photo.JPEG'), ResKind.image);
      expect(resKindOf('notes.md'), ResKind.text);
      expect(resKindOf('run.sh'), ResKind.text);
      expect(resKindOf('clip.mp4'), ResKind.video);
      expect(resKindOf('voice.ogg'), ResKind.audio);
      expect(resKindOf('app.apk'), ResKind.other);
      expect(resKindOf('Makefile'), ResKind.other);
      expect(resKindOf('.env'), ResKind.other);
    });

    test('size and time labels', () {
      expect(resSizeLabel(512), '512 B');
      expect(resSizeLabel(2048), '2.0 KB');
      expect(resSizeLabel(3 * 1024 * 1024), '3.0 MB');
      final t = DateTime(2026, 12, 20, 10, 44);
      expect(resTimeLabel(t.millisecondsSinceEpoch), '2026-12-20 10:44');
    });
  });

  group('directory filter and recent list', () {
    final rows = <Map<String, dynamic>>[
      {'name': 'report.pdf', 'path': '/w/report.pdf'},
      {'name': 'Notes.md', 'path': '/w/Notes.md'},
      {'name': 'shots', 'path': '/w/shots', 'isDirectory': true},
    ];

    test('resFilter matches a case-insensitive substring, blank keeps all', () {
      expect(resFilter(rows, '').length, 3);
      expect(resFilter(rows, 'REPORT').single['name'], 'report.pdf');
      expect(resFilter(rows, 'notes').single['name'], 'Notes.md');
      expect(resFilter(rows, 'zzz'), isEmpty);
    });

    test('resPushRecent moves the directory to the front and caps the list', () {
      final r = resPushRecent(['/a', '/b', '/c'], '/b');
      expect(r, ['/b', '/a', '/c']);
      expect(resPushRecent(r, '/b'), r);
      expect(resPushRecent(r, ''), r);
      var many = <String>[];
      for (var i = 0; i < 12; i++) {
        many = resPushRecent(many, '/d$i');
      }
      expect(many.length, 8);
      expect(many.first, '/d11');
    });
  });

  group('store.referenceFile', () {
    test('adds an @file reference without uploading', () async {
      final gw = RecordingGateway();
      final store = HermesStore(gw)..sid = 'session-a';
      addTearDown(store.dispose);

      expect(store.referenceFile('/home/ubuntu/outbox/report.pdf'), isTrue);
      final a = store.attachments.single;
      expect(a.name, 'report.pdf');
      expect(a.isImage, isFalse);
      expect(a.path, '/home/ubuntu/outbox/report.pdf');
      expect(a.ref, '@file:/home/ubuntu/outbox/report.pdf');
      expect(a.uploading, isFalse);
      expect(gw.calls.where((c) => c.method == 'file.attach'), isEmpty);

      // Same path again is a no-op.
      expect(store.referenceFile('/home/ubuntu/outbox/report.pdf'), isFalse);
      expect(store.attachments.length, 1);
    });

    test('images get @image and quoted paths keep spaces intact', () async {
      final gw = RecordingGateway();
      final store = HermesStore(gw)..sid = 'session-a';
      addTearDown(store.dispose);

      expect(store.referenceFile('/tmp/my shot.png'), isTrue);
      final a = store.attachments.single;
      expect(a.isImage, isTrue);
      expect(a.ref, '@image:`/tmp/my shot.png`');
    });

    test('no session means no reference', () {
      final gw = RecordingGateway();
      final store = HermesStore(gw);
      addTearDown(store.dispose);
      expect(store.referenceFile('/tmp/a.txt'), isFalse);
      expect(store.attachments, isEmpty);
    });
  });
}
