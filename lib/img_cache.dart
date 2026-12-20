import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'storage.dart';

import 'log.dart';

/// Disk + memory cache for chat images, keyed by their source (server path or
/// URL). Re-opening a session paints the pictures from disk instead of pulling
/// every one of them from the gateway again, so the transcript does not flash
/// placeholders on each load.
class ImgCache {
  ImgCache();

  /// Swap in tests (or point at a scratch directory).
  static ImgCache instance = ImgCache();

  static const _memCap = 24 * 1024 * 1024;
  static const _diskCap = 200 * 1024 * 1024;

  /// Tests point this at a scratch directory instead of the app documents dir.
  Directory? dirOverride;

  final _mem = LinkedHashMap<String, Uint8List>();
  int _memBytes = 0;
  Directory? _dir;
  bool _swept = false;

  static String keyOf(String source) =>
      sha1.convert(source.codeUnits).toString();

  Future<Directory?> _dirReady() async {
    if (_dir != null) return _dir;
    try {
      final d = dirOverride ?? Directory('${(await getApplicationDocumentsDirectory()).path}/img_cache');
      await d.create(recursive: true);
      _dir = d;
      return d;
    } catch (e) {
      AppLog.i.write('img_cache.dir', e);
      return null;
    }
  }

  File _file(Directory d, String key) => File('${d.path}/$key.img');

  /// Memory hit first, then disk. `null` when the image was never cached.
  Future<Uint8List?> get(String source) async {
    final key = keyOf(source);
    final hit = _mem.remove(key);
    if (hit != null) {
      _mem[key] = hit; // refresh LRU position
      return hit;
    }
    final d = await _dirReady();
    if (d == null) return null;
    try {
      final f = _file(d, key);
      if (!await f.exists()) return null;
      final b = await f.readAsBytes();
      if (b.isEmpty) return null;
      _remember(key, b);
      // Touch so the LRU sweep keeps recently used images.
      unawaited(f.setLastModified(DateTime.now()).catchError((_) {}));
      return b;
    } catch (e) {
      AppLog.i.write('img_cache.read', e);
      return null;
    }
  }

  /// Stores bytes for [source]; failures are swallowed (cache is best effort).
  Future<void> put(String source, List<int> bytes) async {
    if (bytes.isEmpty) return;
    final key = keyOf(source);
    final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    _remember(key, b);
    final d = await _dirReady();
    if (d == null) return;
    try {
      await _file(d, key).writeAsBytes(b, flush: false);
      if (!_swept) {
        _swept = true;
        unawaited(_sweep(d));
      }
    } catch (e) {
      AppLog.i.write('img_cache.write', e);
    }
  }

  void _remember(String key, Uint8List b) {
    final old = _mem.remove(key);
    if (old != null) _memBytes -= old.length;
    _mem[key] = b;
    _memBytes += b.length;
    while (_memBytes > _memCap && _mem.isNotEmpty) {
      final first = _mem.keys.first;
      _memBytes -= _mem.remove(first)!.length;
    }
  }

  /// Bytes currently stored on disk.
  Future<int> diskBytes() async {
    final d = await _dirReady();
    if (d == null) return 0;
    return dirBytes(d);
  }

  /// Drops the oldest files once the cache grows past [_diskCap].
  Future<void> _sweep(Directory d) async {
    try {
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is! File || !e.path.endsWith('.img')) continue;
        final st = await e.stat();
        total += st.size;
        files.add((e, st));
      }
      if (total <= _diskCap) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (f, st) in files) {
        if (total <= _diskCap * 0.8) break;
        try {
          await f.delete();
          total -= st.size;
        } catch (_) {}
      }
    } catch (e) {
      AppLog.i.write('img_cache.sweep', e);
    }
  }

  /// Clears both layers (used by tests and the settings "clear cache" path).
  Future<void> clear() async {
    _mem.clear();
    _memBytes = 0;
    final d = await _dirReady();
    if (d == null) return;
    try {
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
    _dir = null;
    _swept = false;
  }
}
