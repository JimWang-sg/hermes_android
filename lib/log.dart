import 'package:flutter/foundation.dart';

/// Bounded in-memory diagnostic log. Silent failures used to make drawer and
/// link bugs untraceable; every swallowed error now lands here and the About
/// page exposes a copyable view of it.
class AppLog {
  AppLog._();
  static final AppLog i = AppLog._();

  static const int maxEntries = 200;
  final List<String> _entries = [];
  final ValueNotifier<int> revision = ValueNotifier(0);

  void write(String tag, Object? error) {
    final now = DateTime.now().toIso8601String().substring(11, 19);
    _entries.insert(0, '$now  $tag  $error');
    if (_entries.length > maxEntries) _entries.length = maxEntries;
    revision.value++;
    debugPrint('[AppLog] $tag: $error');
  }

  List<String> snapshot() => List.unmodifiable(_entries);

  void clear() {
    _entries.clear();
    revision.value++;
  }
}
