import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Bounded diagnostic log. Silent failures used to make drawer and link bugs
/// untraceable; every swallowed error lands here, the About page exposes a
/// copyable view, and the newest lines are also appended to a small file so
/// they survive a restart (a crash or a killed process otherwise leaves
/// nothing behind).
class AppLog {
  AppLog._();
  static final AppLog i = AppLog._();

  static const int maxEntries = 200;
  static const int _maxFileLines = 400;
  final List<String> _entries = [];
  final ValueNotifier<int> revision = ValueNotifier(0);

  File? _file;
  int _writes = 0;
  bool _loaded = false;

  /// Reads back what earlier runs wrote (newest first). Call once at startup.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _logFile();
      if (f == null || !await f.exists()) return;
      final lines = await f.readAsLines();
      if (lines.isEmpty) return;
      final tail = lines.length > maxEntries ? lines.sublist(lines.length - maxEntries) : lines;
      _entries
        ..clear()
        ..addAll(tail.reversed);
      revision.value++;
    } catch (_) {}
  }

  void write(String tag, Object? error) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    final line = '$now  $tag  $error';
    _entries.insert(0, line);
    if (_entries.length > maxEntries) _entries.length = maxEntries;
    revision.value++;
    debugPrint('[AppLog] $tag: $error');
    unawaited(_append(line));
  }

  List<String> snapshot() => List.unmodifiable(_entries);

  void clear() {
    _entries.clear();
    revision.value++;
    unawaited(_truncate());
  }

  Future<File?> _logFile() async {
    if (_file != null) return _file;
    try {
      final dir = await getApplicationSupportDirectory();
      return _file = File('${dir.path}/applog.txt');
    } catch (_) {
      return null;
    }
  }

  Future<void> _append(String line) async {
    try {
      final f = await _logFile();
      if (f == null) return;
      await f.writeAsString('$line\n', mode: FileMode.append);
      if (++_writes % 50 == 0) {
        final lines = await f.readAsLines();
        if (lines.length > _maxFileLines) {
          await f.writeAsString('${lines.sublist(lines.length - maxEntries).join('\n')}\n');
        }
      }
    } catch (_) {}
  }

  Future<void> _truncate() async {
    try {
      final f = await _logFile();
      if (f != null && await f.exists()) await f.writeAsString('');
    } catch (_) {}
  }
}
