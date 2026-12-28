import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Total bytes under [dir] (0 when it does not exist).
Future<int> dirBytes(Directory dir) async {
  if (!await dir.exists()) return 0;
  var total = 0;
  try {
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) {
        try {
          total += await e.length();
        } catch (_) {}
      }
    }
  } catch (_) {}
  return total;
}

/// Deletes the oldest files under [dir] until it is below [cap] bytes (down to
/// 80% of the cap, so the sweep does not run on every start). Returns the
/// number of bytes freed.
Future<int> sweepDir(Directory dir, {int cap = 300 * 1024 * 1024}) async {
  if (!await dir.exists()) return 0;
  final files = <(File, FileStat)>[];
  var total = 0;
  try {
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      try {
        final st = await e.stat();
        total += st.size;
        files.add((e, st));
      } catch (_) {}
    }
  } catch (_) {
    return 0;
  }
  if (total <= cap) return 0;
  files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
  var freed = 0;
  for (final (f, st) in files) {
    if (total <= cap * 0.8) break;
    try {
      await f.delete();
      total -= st.size;
      freed += st.size;
    } catch (_) {}
  }
  return freed;
}

/// Where downloaded videos, audio and files land.
Future<Directory> receivedDir() async =>
    Directory('${(await getApplicationDocumentsDirectory()).path}/received');

/// Keeps downloaded media under 300 MB.
Future<int> sweepReceived({int cap = 300 * 1024 * 1024}) async {
  try {
    return await sweepDir(await receivedDir(), cap: cap);
  } catch (_) {
    return 0;
  }
}

/// Where the newest transcript page of each session is kept so a chat still
/// opens when the gateway is unreachable (and opens instantly on a flaky link).
Future<Directory> transcriptCacheDir() async =>
    Directory('${(await getApplicationDocumentsDirectory()).path}/transcripts');

String _transcriptCacheName(String id) => '${id.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}.json';

/// Writes the newest page for [id] and keeps only the [keep] newest sessions.
Future<void> saveTranscriptCache(String id, Map<String, dynamic> payload, {int keep = 10}) async {
  try {
    final dir = await transcriptCacheDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    final f = File('${dir.path}/${_transcriptCacheName(id)}');
    await f.writeAsString(jsonEncode(payload));
    final files = <(File, DateTime)>[];
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File) continue;
      try {
        files.add((e, (await e.stat()).modified));
      } catch (_) {}
    }
    if (files.length <= keep) return;
    files.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (f, _) in files.take(files.length - keep)) {
      try {
        await f.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

/// The cached page for [id], or null when absent/unreadable.
Future<Map<String, dynamic>?> loadTranscriptCache(String id) async {
  try {
    final dir = await transcriptCacheDir();
    final f = File('${dir.path}/${_transcriptCacheName(id)}');
    if (!await f.exists()) return null;
    final j = jsonDecode(await f.readAsString());
    return j is Map ? Map<String, dynamic>.from(j) : null;
  } catch (_) {
    return null;
  }
}

/// Milliseconds since epoch of the last background update check (0 = never).
Future<int> lastUpdateCheckAt() async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final f = File('${dir.path}/update_check.txt');
    if (!await f.exists()) return 0;
    return int.tryParse((await f.readAsString()).trim()) ?? 0;
  } catch (_) {
    return 0;
  }
}

/// Remembers when the background update check last ran.
Future<void> saveUpdateCheckAt(int ms) async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    await File('${dir.path}/update_check.txt').writeAsString('$ms');
  } catch (_) {}
}

/// "1.2 MB", "340 KB" — for storage rows in Settings.
String bytesLabel(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
  if (n < 1024 * 1024 * 1024) return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
